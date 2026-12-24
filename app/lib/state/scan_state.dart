import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:flutter/foundation.dart';

import '../services/config_service.dart';
import '../services/monitor_service.dart';
import '../services/netdisco_enricher.dart';
import '../services/scan_service.dart';

/// Finds the [RemoteMacLookup] for a sweep that starts now, or null when
/// none is set up.
typedef RemoteMacLookupFinder = RemoteMacLookup? Function();

/// The network screen: subnet sweeps with progress, baselines and their
/// differences, the MAC vendor list, and the network-team sign-off.
///
/// Sweeps run only when the commander starts one. Nothing is downloaded
/// unless [downloadAllOui] is called.
///
/// A sweep asks the configured and enabled NetDisco source (through
/// [_monitor]) for the MAC addresses that ARP could not find. The sweep
/// settings and the comparison rows ignored per baseline are kept in the
/// local store.
class ScanState extends ChangeNotifier {
  /// Creates the state over [scan]. [remoteMacs] finds the MAC lookup for
  /// each sweep; the default is the monitor's NetDisco source, if any.
  ScanState({
    required this._scan,
    required this._config,
    this._monitor,
    this._remoteMacs,
  }) {
    _subs
      ..add(_scan.statuses.listen((_) => _notify()))
      ..add(_config.changes.listen((_) => _notify()));
  }

  final ScanService _scan;
  final ConfigService _config;
  final MonitorService? _monitor;
  final RemoteMacLookupFinder? _remoteMacs;
  final List<StreamSubscription<Object?>> _subs = [];
  SweepSettings? _sweepSettings;
  Future<SweepSettings>? _sweepSettingsLoad;

  /// The settings the store holds, when known: null before loading, after
  /// a failed save, and when the store could not be read.
  SweepSettings? _storedSweepSettings;

  /// Sweep settings saves not finished yet.
  int _sweepSettingsWrites = 0;
  Map<String, Set<String>>? _ignored;
  Future<void>? _ignoredLoad;

  /// The last change to the ignored rows; the next one waits for it, so
  /// each works from the rows the one before left.
  Future<void> _ignoredWrites = Future.value();
  String? _lastError;
  String? _ouiError;
  bool _downloading = false;
  bool _importing = false;
  bool _disposed = false;

  /// The sweep's progress and last outcome.
  ScanStatus get status => _scan.status;

  /// Whether a sweep is running.
  bool get running => _scan.status.running;

  /// The hosts found by the last finished sweep.
  List<ScanResult> get lastResults => _scan.lastResults;

  /// The configured subnets.
  List<SubnetSpec> get subnets => _config.current.subnets;

  /// The current version of every baseline.
  List<NetworkBaseline> get baselines => _config.current.baselines;

  /// What went wrong in the last failed sweep action, in plain language.
  String? get lastError => _lastError;

  /// What went wrong with the MAC vendor list, in plain language: a saved
  /// list that could not be read, a failed download or a file that could
  /// not be loaded. Cleared by the next vendor list action that works.
  String? get ouiError => _ouiError;

  /// Whether a vendor list download is running.
  bool get downloadingOui => _downloading;

  /// Whether a vendor list file is being loaded ([importOuiFile]).
  bool get importingOui => _importing;

  /// Whether a vendor list download or file load is running. Only one runs
  /// at a time, since both replace the same files.
  bool get ouiBusy => _downloading || _importing;

  /// The loaded MAC vendor list.
  OuiDatabase get oui => _scan.oui;

  /// The size of a sweep of [subnets], for the confirmation step. Throws
  /// [SweepRefusedException] for invalid or too-large subnets.
  SweepPlan planSweep(List<SubnetSpec> subnets) => _scan.planSweep(subnets);

  /// The MAC lookup a sweep starting now uses: NetDisco when it is set
  /// up, enabled and has not refused the sign-in; otherwise null.
  RemoteMacLookup? remoteMacLookup() {
    final find = _remoteMacs;
    if (find != null) return find();
    final monitor = _monitor;
    return monitor == null
        ? null
        : NetdiscoMacLookup.of(monitor, _config.current);
  }

  /// Starts a sweep. Returns false and sets [lastError] when it is refused.
  ///
  /// MAC addresses ARP cannot find are asked of [remoteMacLookup].
  bool startSweep({
    List<SubnetSpec>? subnets,
    SweepOptions options = const SweepOptions(),
  }) {
    try {
      _scan.startSweep(
        subnets: subnets,
        options: options,
        remoteMacs: remoteMacLookup(),
      );
      _lastError = null;
      return true;
    } on SweepRefusedException catch (e) {
      _lastError = e.message;
      return false;
    } on StateError {
      _lastError = 'A sweep is already running.';
      return false;
    } finally {
      _notify();
    }
  }

  /// Stops the running sweep.
  void cancelSweep() => _scan.cancelSweep();

  /// Creates a baseline from the last sweep.
  Future<NetworkBaseline> createBaseline({
    required String id,
    String? label,
    List<SubnetSpec>? subnets,
  }) => _scan.createBaseline(id: id, label: label, subnets: subnets);

  /// Compares the last sweep with baseline [id].
  BaselineDiff diff(String id) => _scan.diff(id);

  /// Merges accepted changes of the last sweep into baseline [id].
  Future<NetworkBaseline> merge(
    String id, {
    Set<String> acceptNew = const {},
    Set<String> acceptChangesFor = const {},
  }) =>
      _scan.merge(id, acceptNew: acceptNew, acceptChangesFor: acceptChangesFor);

  /// Stops tracking the hosts at [ips].
  Future<NetworkBaseline> retire(String id, Iterable<String> ips) =>
      _scan.retire(id, ips);

  /// Tracks the hosts at [ips] again.
  Future<NetworkBaseline> unretire(String id, Iterable<String> ips) =>
      _scan.unretire(id, ips);

  /// Marks the hosts of baseline [id] that the device sources already
  /// report, so they are not counted twice.
  Future<NetworkBaseline> markCoverage(String id) =>
      _scan.markCoverage(id, _monitor?.identities ?? const []);

  /// Every saved version of baseline [id], oldest first.
  Future<List<NetworkBaseline>> versions(String id) => _scan.versions(id);

  /// Deletes baseline [id], its versions and its ignored rows.
  Future<void> deleteBaseline(String id) async {
    await _scan.deleteBaseline(id);
    if (_ignored?.remove(id) != null) _notify();
  }

  // -------------------------------------------------------- sweep settings

  /// The sweep settings, once [loadSweepSettings] has finished; null
  /// before.
  SweepSettings? get sweepSettings => _sweepSettings;

  /// Loads the saved sweep settings, once; later calls return the same
  /// values. A store that cannot be read gives the defaults.
  Future<SweepSettings> loadSweepSettings() => _sweepSettingsLoad ??= () async {
    SweepSettings loaded;
    try {
      loaded = await _scan.loadSweepSettings();
      if (_sweepSettingsWrites == 0) _storedSweepSettings ??= loaded;
    } on Object {
      loaded = const SweepSettings();
    }
    // A save made while loading wins.
    return _sweepSettings ??= loaded;
  }();

  /// Keeps [settings] and saves them. Throws [ArgumentError] for values
  /// out of range, and what the store throws when it cannot save.
  ///
  /// Nothing is written when the store already holds [settings]; after a
  /// failed save the same values are written again.
  Future<void> saveSweepSettings(SweepSettings settings) async {
    if (!settings.isValid) {
      throw ArgumentError.value(settings, 'settings', 'out of range');
    }
    _sweepSettings = settings;
    if (_sweepSettingsWrites == 0 && settings == _storedSweepSettings) return;
    _sweepSettingsWrites++;
    try {
      await _scan.saveSweepSettings(settings);
      // Writes finish in the order they were made.
      _storedSweepSettings = settings;
    } on Object {
      _storedSweepSettings = null;
      rethrow;
    } finally {
      _sweepSettingsWrites--;
    }
  }

  // ----------------------------------------------------------- ignored rows

  /// Whether the ignored rows have been loaded ([loadIgnoredRows]).
  bool get ignoredRowsLoaded => _ignored != null;

  /// The comparison rows ignored for baseline [baselineId]. Empty until
  /// [loadIgnoredRows] finishes. The same set is returned until the rows
  /// change, so widgets can select it.
  Set<String> ignoredRows(String baselineId) =>
      _ignored?[baselineId] ?? const <String>{};

  /// Loads the ignored rows, once. A store that cannot be read leaves
  /// none ignored.
  Future<void> loadIgnoredRows() => _ignoredLoad ??= () async {
    Map<String, Set<String>> loaded;
    try {
      loaded = await _scan.loadIgnoredRows();
    } on Object {
      loaded = {};
    }
    _ignored ??= {
      for (final MapEntry(:key, :value) in loaded.entries)
        key: Set.unmodifiable(value),
    };
    _notify();
  }();

  /// Ignores the row [key] of baseline [baselineId] until it is shown
  /// again with [unignoreRows], and saves the choice.
  Future<void> ignoreRow(String baselineId, String key) =>
      _changeIgnored(baselineId, (rows) => {...rows, key});

  /// Stops ignoring [keys] of baseline [baselineId] and saves the choice.
  Future<void> unignoreRows(String baselineId, Iterable<String> keys) {
    final drop = keys.toSet();
    return _changeIgnored(
      baselineId,
      (rows) => {
        for (final k in rows)
          if (!drop.contains(k)) k,
      },
    );
  }

  /// Applies [change] to the ignored rows of [baselineId] once the saved
  /// rows are loaded and earlier changes are done, then saves the result.
  /// The rows kept in memory change only when the save works.
  Future<void> _changeIgnored(
    String baselineId,
    Set<String> Function(Set<String> rows) change,
  ) {
    final write = _ignoredWrites.then((_) async {
      await loadIgnoredRows();
      var keys = change(ignoredRows(baselineId));
      if (keys.length > ScanService.maxIgnoredRows) {
        // As the store keeps them: the newest.
        keys = keys.skip(keys.length - ScanService.maxIgnoredRows).toSet();
      }
      await _scan.saveIgnoredRows(baselineId, keys);
      final all = _ignored ??= {};
      if (keys.isEmpty) {
        all.remove(baselineId);
      } else {
        all[baselineId] = Set.unmodifiable(keys);
      }
      _notify();
    });
    _ignoredWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  /// The message for a saved vendor list that cannot be read.
  static const String unreadableOui =
      'A saved MAC vendor list could not be read. Download it again.';

  /// The message when no vendor list file could be downloaded.
  static const String downloadFailed =
      'The MAC vendor list could not be downloaded.';

  /// The vendor list files the last download found unchanged on the
  /// server, so they were not downloaded again.
  List<String> get ouiUnchanged => _scan.lastOuiUnchanged;

  /// The message when a vendor list action is refused because another one
  /// is running.
  static const String busyOui =
      'The vendor list is already being updated. Try again when it '
      'finishes.';

  /// Loads the vendor lists saved earlier.
  Future<void> loadOui() async {
    try {
      await _scan.loadOui();
      _ouiError = null;
    } on Object {
      // A damaged or unreadable file leaves vendors blank; the screen
      // offers a fresh download.
      _ouiError = unreadableOui;
    }
    _notify();
  }

  /// Downloads every IEEE vendor list file when the commander asks, and
  /// returns the file names that failed (empty when all were saved).
  ///
  /// When some fail, [ouiError] says which; a file that fails keeps its
  /// earlier copy. Returns an empty list without downloading, and leaves
  /// [ouiError] as it was, when a download or file load is already
  /// running ([ouiBusy]).
  Future<List<String>> downloadAllOui() async {
    if (ouiBusy) return const [];
    _downloading = true;
    _ouiError = null;
    _notify();
    final names = OuiDownloader.registries.keys.toList();
    try {
      final failed = await _scan.downloadAllOui();
      _ouiError = failed.isEmpty
          ? null
          : failed.length == names.length
          ? downloadFailed
          : 'Downloaded ${names.length - failed.length} of ${names.length} '
                'vendor list files. Not downloaded: ${failed.join(', ')}.';
      return failed;
    } on FormatException {
      _ouiError = unreadableOui;
      return const [];
    } on Object {
      _ouiError = downloadFailed;
      return names;
    } finally {
      _downloading = false;
      _notify();
    }
  }

  /// Loads the IEEE vendor list file at [path] in place of the matching
  /// registry file, and returns what was loaded. Returns null and sets
  /// [ouiError] to the reason when the file is refused, or when a download
  /// or another file load is running ([ouiBusy]).
  Future<OuiImport?> importOuiFile(String path) async {
    if (ouiBusy) {
      _ouiError = busyOui;
      _notify();
      return null;
    }
    _importing = true;
    _ouiError = null;
    _notify();
    try {
      return await _scan.importOuiFile(path);
    } on FormatException catch (e) {
      _ouiError = e.message;
      return null;
    } on Object {
      _ouiError = 'The file could not be loaded.';
      return null;
    } finally {
      _importing = false;
      _notify();
    }
  }

  /// When the vendor list was last saved and how (downloaded or loaded
  /// from a file), or null when none is saved.
  Future<OuiSaved?> ouiSavedAt() => _scan.ouiSavedAt();

  /// When the commander confirmed network-team sign-off for sweeps, or
  /// null.
  Future<DateTime?> loadScanSignOff() => _scan.loadScanSignOff();

  /// Saves the sign-off time, or clears it when [at] is null.
  Future<void> saveScanSignOff(DateTime? at) => _scan.saveScanSignOff(at);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}
