import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../data/app_paths.dart';
import '../data/app_paths.dart' as files show deleteAllLocalData;
import '../data/encrypted_store.dart';
import '../data/local_store.dart';
import '../data/memory_store.dart';
import '../data/store_errors.dart';
import '../secrets/secret_store.dart';
import '../secrets/secure_secret_store.dart';
import '../services/change_feed.dart';
import '../services/config_service.dart';
import '../services/desktop/desktop_integration.dart';
import '../services/desktop/windows_desktop_integration.dart';
import '../services/incident_service.dart';
import '../services/monitor_service.dart';
import '../services/netdisco_enricher.dart';
import '../services/scan_service.dart';
import '../services/schedule_service.dart';
import '../services/setup_service.dart';
import '../services/source_registry.dart';
// MapTiles reads AppServices (MapTiles.forServices); the import cycle is
// fine in Dart and lets this root own the tile kit's life cycle.
import '../ui/map/map_tiles.dart';
import '../ui/map/tile_settings.dart';
import 'app_config_state.dart';
import 'demo_mode.dart';
import 'desktop_state.dart';
import 'incident_command_state.dart';
import 'scan_state.dart';
import 'schedule_state.dart';
import 'setup_state.dart';
import 'status_state.dart';
import 'ui_prefs.dart';

/// Another copy of the app already holds the local data.
final class AppAlreadyRunningException implements Exception {
  /// Creates the exception.
  const AppAlreadyRunningException();

  @override
  String toString() =>
      'AV Disaster Response is already running. Use the tray icon to open '
      'it.';
}

/// The composition root: builds every service and state object, wires
/// them together and to the desktop, and provides them to the widgets.
///
/// It performs the following:
/// 1. [open] takes the single-instance lock, opens the encrypted database
///    with its key from Windows secure storage, and loads the
///    configuration. [openDemo] uses memory instead and the mock servers
///    on this computer (see [DemoMode]).
/// 2. [start] starts monitoring, the schedule, incidents, NetDisco
///    enrichment and the desktop tray, and prunes data past retention
///    (then every six hours).
/// 3. [providers] gives the screens the state objects and the map tile
///    kit ([mapTiles]).
/// 4. [dispose] stops everything, writes the tile cache index and closes
///    the database.
/// 5. [deleteAllLocalData] stops everything, deletes the local data and
///    sets [isShutDown]: the app must restart before it is used again.
///
/// Desktop wiring:
/// * Tray "Open" shows the window; "Pause monitoring" stops and restarts
///   polling; "Declare incident" opens an incident and shows the window;
///   "Quit" stops the services and closes the app.
/// * A source that keeps failing, a recovered source and a suggested
///   incident each raise a desktop notification with counts only.
final class AppServices {
  AppServices._({
    required this.store,
    required this.secrets,
    required this.config,
    required this.registry,
    required this.desktop,
    required Directory ouiDirectory,
    this.paths,
    this.demoMode = false,
    this._guard,
    Clock? clock,
  }) : _clock = clock ?? const Clock(),
       changes = ChangeFeed(clock: clock) {
    monitor = MonitorService(
      store: store,
      registry: registry,
      config: config,
      changes: changes,
      clock: clock,
    );
    schedule = ScheduleService(
      store: store,
      registry: registry,
      config: config,
      clock: clock,
    );
    incidents = IncidentService(
      store: store,
      config: config,
      monitor: monitor,
      schedule: schedule,
      changes: changes,
      clock: clock,
    );
    scan = ScanService(
      store: store,
      config: config,
      ouiDirectory: ouiDirectory,
      clock: clock,
      sweepRefusal: demoMode
          ? 'Demo mode does not sweep networks. It reads only the mock '
                'servers on this computer.'
          : null,
    );
    setup = SetupService(
      config: config,
      registry: registry,
      secrets: secrets,
      monitor: monitor,
      schedule: schedule,
    );
    enricher = NetdiscoEnricher(monitor: monitor, clock: clock);

    configState = AppConfigState(config: config, secrets: secrets);
    status = StatusState(
      monitor: monitor,
      config: config,
      store: store,
      incidents: incidents,
      schedule: schedule,
      changes: changes,
      clock: clock,
    );
    scheduleState = ScheduleState(schedule: schedule);
    incident = IncidentCommandState(incidents: incidents, store: store);
    scanState = ScanState(scan: scan, config: config, monitor: monitor);
    setupState = SetupState(setup: setup, config: config);
    desktopState = DesktopState(desktop: desktop, store: store);
  }

  /// Opens the app's real data: the encrypted database in the app support
  /// directory, keyed from Windows secure storage.
  ///
  /// Throws [AppAlreadyRunningException] when another copy is running, and
  /// a `LocalStoreException` when the database cannot be opened safely
  /// (see `EncryptedLocalStore.open`).
  static Future<AppServices> open({
    DesktopIntegration? desktop,
    SecretStore? secrets,
  }) async {
    final paths = await AppPaths.resolve();
    final guard = await SingleInstanceGuard.acquire(paths.instanceLock);
    if (guard == null) throw const AppAlreadyRunningException();
    try {
      final secretStore = secrets ?? SecureSecretStore();
      final store = await EncryptedLocalStore.open(
        file: paths.databaseFile,
        secrets: secretStore,
      );
      final config = ConfigService(store);
      try {
        await config.load();
      } on FormatException {
        // The saved configuration is from a newer app or damaged. Show the
        // error screen rather than crash or overwrite it.
        await store.close();
        throw const StoreVersionException(
          'The saved configuration could not be read. It may be from a '
          'newer version of the app. Update the app, or delete all local '
          'data to start over.',
        );
      }
      return AppServices._(
        store: store,
        secrets: secretStore,
        config: config,
        registry: SourceRegistry(
          secrets: secretStore,
          baselines: (id) => _findBaseline(config.current, id),
        ),
        desktop: desktop ?? WindowsDesktopIntegration(),
        ouiDirectory: paths.ouiDirectory,
        paths: paths,
        guard: guard,
      );
    } on Object {
      await guard.release();
      rethrow;
    }
  }

  /// Opens demo mode against the mock servers at [baseUrl] (loopback
  /// only). Everything stays in memory.
  static Future<AppServices> openDemo({
    Uri? baseUrl,
    DesktopIntegration? desktop,
    http.Client? inner,
    Directory? ouiDirectory,
    Clock? clock,
  }) async {
    final base = baseUrl ?? DemoMode.defaultBaseUrl;
    DemoMode.checkBaseUrl(base);
    final store = MemoryLocalStore();
    await store.saveConfig(await DemoMode.load(base, inner: inner));
    final secrets = MemorySecretStore(DemoMode.secrets());
    final config = ConfigService(store);
    await config.load();
    return AppServices._(
      store: store,
      secrets: secrets,
      config: config,
      registry: DemoMode.registry(secrets),
      desktop: desktop ?? HeadlessDesktopIntegration(),
      ouiDirectory: ouiDirectory ?? (await AppPaths.resolve()).ouiDirectory,
      demoMode: true,
      clock: clock,
    );
  }

  /// Builds the app over the given parts, for tests. [paths], when given,
  /// is where [deleteAllLocalData] deletes files and the map tiles cache.
  @visibleForTesting
  static Future<AppServices> forTesting({
    required LocalStore store,
    required SecretStore secrets,
    required SourceRegistry registry,
    required Directory ouiDirectory,
    DesktopIntegration? desktop,
    Clock? clock,
    AppPaths? paths,
  }) async {
    final config = ConfigService(store);
    await config.load();
    return AppServices._(
      store: store,
      secrets: secrets,
      config: config,
      registry: registry,
      desktop: desktop ?? HeadlessDesktopIntegration(),
      ouiDirectory: ouiDirectory,
      paths: paths,
      clock: clock,
    );
  }

  static NetworkBaseline? _findBaseline(AppConfig config, String? id) {
    if (id == null) return config.baselines.firstOrNull;
    for (final b in config.baselines) {
      if (b.id == id) return b;
    }
    return null;
  }

  // ------------------------------------------------------------- parts

  /// Where the app keeps its files; `null` in demo mode and tests.
  final AppPaths? paths;

  /// Whether this is demo mode: mock servers, nothing saved.
  final bool demoMode;

  /// The local data.
  final LocalStore store;

  /// Source passwords, keys and tokens.
  final SecretStore secrets;

  /// The configuration.
  final ConfigService config;

  /// Builds sources from their configuration.
  final SourceRegistry registry;

  /// Tray, notifications, launch at login.
  final DesktopIntegration desktop;

  /// Batched change sentences for announcements.
  final ChangeFeed changes;

  /// Polling, fusion and detection.
  late final MonitorService monitor;

  /// Bookings and room priorities.
  late final ScheduleService schedule;

  /// Incidents.
  late final IncidentService incidents;

  /// Sweeps and baselines.
  late final ScanService scan;

  /// Setup wizard operations.
  late final SetupService setup;

  /// NetDisco MAC lookups.
  late final NetdiscoEnricher enricher;

  /// Configuration for the settings screens.
  late final AppConfigState configState;

  /// The status board and the status bar.
  late final StatusState status;

  /// Bookings and priorities for the screens.
  late final ScheduleState scheduleState;

  /// The incident screen.
  late final IncidentCommandState incident;

  /// The network screen.
  late final ScanState scanState;

  /// The setup wizard.
  late final SetupState setupState;

  /// Desktop options.
  late final DesktopState desktopState;

  MapTiles? _mapTiles;
  bool _mapTilesClosed = false;

  /// The background map tile kit: settings in the local store and, outside
  /// demo mode and tests, tiles cached under the app support directory.
  ///
  /// Built on first use and given to the maps by [providers]. Stopping the
  /// services ([dispose], [deleteAllLocalData]) writes the cache index and
  /// closes its HTTP client.
  ///
  /// First asked for after the services stopped, it is an inert kit with
  /// tiles turned off: the store is closed and the saved tiles may have
  /// been deleted, so nothing may be fetched or written back to disk.
  MapTiles get mapTiles => _mapTiles ??= _stopped
      ? MapTiles.memory(initial: const MapTileSettings(enabled: false))
      : MapTiles.forServices(this);

  final ValueNotifier<bool> _shutDown = ValueNotifier(false);

  /// Whether the services were shut down for good while the app keeps
  /// running, after [deleteAllLocalData]. Nothing works until the app
  /// restarts (`StartupController.restart`) or quits.
  bool get isShutDown => _shutDown.value;

  /// Notifies when [isShutDown] changes, for the shell and settings.
  ValueListenable<bool> get shutDown => _shutDown;

  final SingleInstanceGuard? _guard;
  final Clock _clock;
  final List<StreamSubscription<Object?>> _subs = [];
  StreamSubscription<TrayCommand>? _traySub;
  Timer? _pruneTimer;
  bool _started = false;
  bool _stopped = false;
  bool _trayPaused = false;

  /// How often data past retention is deleted while the app runs.
  static const Duration pruneInterval = Duration(hours: 6);

  /// Whether the setup wizard should open first.
  bool get isFirstRun => !config.current.isConfigured;

  /// Where display preferences are saved (for `UiPrefs.load`).
  ///
  /// Once the services are stopped (the store is closed, or its data
  /// deleted) loads return nothing and saves are dropped.
  UiPrefsStore get uiPrefsStore => CallbackUiPrefsStore(
    onLoad: () async => _stopped ? null : store.loadPreferences('ui'),
    onSave: (values) async {
      if (!_stopped) await store.savePreferences('ui', values);
    },
  );

  /// Starts the services, the state objects and the desktop integration.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _prune();
    await monitor.start();
    await schedule.start();
    await incidents.start();
    enricher.start();
    await status.start();
    scheduleState.start();
    incident.start();

    await desktopState.load();
    await desktop.init(
      closeToTray: desktopState.closeToTray,
      minimizeToTray: desktopState.minimizeToTray,
    );
    _trayPaused = monitor.monitoringPaused;
    await desktop.setMonitoringPaused(_trayPaused);
    // Pausing from the status bar must relabel the tray menu too, and
    // "Pause updates" must freeze the schedule screens with the board.
    status.addListener(_onStatusChanged);
    // Kept until [dispose], not cancelled by [_stop]: after "Delete all
    // local data" the tray's Open and Quit must still work.
    _traySub = desktop.commands.listen((c) => unawaited(_onTray(c)));
    _subs
      ..add(monitor.alerts.listen(_onAlert))
      ..add(incidents.suggestions.listen(_onSuggestion));
    _pruneTimer = Timer.periodic(pruneInterval, (_) => unawaited(_prune()));
    // A damaged vendor list leaves vendors blank; the network screen says
    // so and offers a fresh download.
    unawaited(scanState.loadOui());
  }

  /// The providers for the widget tree: this object and every state.
  List<SingleChildWidget> providers() => [
    Provider<AppServices>.value(value: this),
    ChangeNotifierProvider<AppConfigState>.value(value: configState),
    ChangeNotifierProvider<StatusState>.value(value: status),
    ChangeNotifierProvider<ScheduleState>.value(value: scheduleState),
    ChangeNotifierProvider<IncidentCommandState>.value(value: incident),
    ChangeNotifierProvider<ScanState>.value(value: scanState),
    ChangeNotifierProvider<SetupState>.value(value: setupState),
    ChangeNotifierProvider<DesktopState>.value(value: desktopState),
    // Built on first read; disposed by this object, not by the provider.
    Provider<MapTiles>(create: (_) => mapTiles),
  ];

  Future<void> _onTray(TrayCommand command) async {
    if (_stopped) {
      // Only showing the window and quitting make sense once stopped.
      try {
        switch (command) {
          case TrayCommand.open:
            await desktop.showWindow();
          case TrayCommand.quit:
            await desktop.quit();
          case TrayCommand.togglePause || TrayCommand.declareIncident:
            break;
        }
      } on Object catch (e, s) {
        _report(e, s);
      }
      return;
    }
    try {
      switch (command) {
        case TrayCommand.open:
          await desktop.showWindow();
        case TrayCommand.togglePause:
          // The status listener relabels the tray ([_onStatusChanged]).
          if (monitor.monitoringPaused) {
            status.resumeMonitoring();
          } else {
            status.pauseMonitoring();
          }
        case TrayCommand.declareIncident:
          await desktop.showWindow();
          if (incidents.current?.isOpen ?? false) return;
          await incident.declare();
        case TrayCommand.quit:
          await _stop();
          await desktop.quit();
      }
    } on Object catch (e, s) {
      _report(e, s);
    }
  }

  void _onStatusChanged() {
    if (_stopped) return;
    // "Pause updates" freezes the room priorities on screen as well.
    scheduleState.updatesPaused = status.paused;
    final paused = monitor.monitoringPaused;
    if (paused == _trayPaused) return;
    _trayPaused = paused;
    unawaited(
      desktop.setMonitoringPaused(paused).catchError((Object e, StackTrace s) {
        _report(e, s);
      }),
    );
  }

  void _onAlert(SourceAlert alert) => unawaited(
    desktopState.notify(
      alert.failing
          ? DesktopNotice.sourceFailing(
              alert.label,
              signInRejected: alert.status == SourceStatus.authFailed,
            )
          : DesktopNotice.sourceRecovered(alert.label),
    ),
  );

  void _onSuggestion(DetectionResult result) {
    final offline = result.offlineDeviceIds;
    final buildings = <String>{
      for (final d in monitor.latest?.devices ?? const <Device>[])
        if (offline.contains(d.id) && d.buildingId != null) d.buildingId!,
    };
    unawaited(
      desktopState.notify(
        DesktopNotice.incidentSuggested(
          offlineDevices: offline.length,
          buildings: buildings.length,
        ),
      ),
    );
  }

  Future<void> _prune() async {
    if (_stopped) return;
    try {
      final report = await store.prune(
        config.current.settings.retention,
        _clock.now(),
      );
      // Pruned incidents must leave History without a restart.
      if (report.incidents > 0 && !_stopped) await incidents.reloadHistory();
    } on Object catch (e, s) {
      _report(e, s);
    }
  }

  /// Stops the app's services, then deletes every incident, observation,
  /// schedule entry, baseline and setting on this computer, saved map
  /// tiles, the database key and every saved source secret.
  ///
  /// Afterwards [isShutDown] is true, whether or not everything could be
  /// deleted: the app must restart (or quit) before it is used again. The
  /// single-instance lock is held until the files are gone, so a copy of
  /// the app started meanwhile cannot open them.
  Future<LocalDataDeletion> deleteAllLocalData() async {
    try {
      await _stop(releaseLock: false);
      final paths = this.paths;
      if (paths == null) {
        await secrets.deleteAllOwned();
        return LocalDataDeletion(deleted: const [], failed: const []);
      }
      return await files.deleteAllLocalData(paths: paths, secrets: secrets);
    } finally {
      await _releaseLock();
      _shutDown.value = true;
    }
  }

  Future<void> _releaseLock() async {
    try {
      await _guard?.release();
    } on Object catch (e, s) {
      _report(e, s);
    }
  }

  /// Stops every service and closes the store. Each step runs even when
  /// an earlier one fails (the failure is reported), so deleting all local
  /// data still removes the secrets and files, and tray Quit still quits.
  Future<void> _stop({bool releaseLock = true}) async {
    if (_stopped) return;
    _stopped = true;
    status.removeListener(_onStatusChanged);
    _pruneTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    await _guarded(enricher.dispose);
    await _guarded(incidents.dispose);
    await _guarded(schedule.dispose);
    await _guarded(monitor.dispose);
    await _guarded(scan.dispose);
    await _guarded(setup.dispose);
    await _guarded(changes.dispose);
    await _guarded(config.dispose);
    await _closeMapTiles();
    await _guarded(store.close);
    if (releaseLock) await _releaseLock();
  }

  /// Writes the tile cache index and closes the tile kit's HTTP client,
  /// once.
  Future<void> _closeMapTiles() async {
    final tiles = _mapTiles;
    if (tiles == null || _mapTilesClosed) return;
    _mapTilesClosed = true;
    await _guarded(tiles.dispose);
  }

  Future<void> _guarded(FutureOr<void> Function() step) async {
    try {
      await step();
    } on Object catch (e, s) {
      _report(e, s);
    }
  }

  /// Stops the services, releases the state objects and closes the
  /// database.
  Future<void> dispose() async {
    await _stop();
    // Not awaited, as in [_stop]: a cancelled broadcast subscription's
    // future can complete outside the caller's zone.
    unawaited(_traySub?.cancel());
    // A kit first asked for after the services stopped.
    await _closeMapTiles();
    configState.dispose();
    status.dispose();
    scheduleState.dispose();
    incident.dispose();
    scanState.dispose();
    setupState.dispose();
    desktopState.dispose();
    _shutDown.dispose();
    await desktop.dispose();
  }

  static void _report(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'app services',
        ),
      );
}
