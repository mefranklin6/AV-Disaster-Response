import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../data/app_paths.dart' show LocalDataDeletion;
import '../../state/app_services.dart';
import '../../state/ui_prefs.dart';
import '../shell/destinations.dart';
import 'startup_failure.dart';
import 'startup_options.dart';

/// Opens the app's real data.
typedef ServicesOpener = Future<AppServices> Function();

/// Opens demo mode against the mock servers at a loopback address.
typedef DemoServicesOpener = Future<AppServices> Function(Uri baseUrl);

/// Deletes the local data when it cannot be opened.
typedef LocalDataEraser = Future<LocalDataDeletion> Function();

/// Where start-up is.
enum StartupPhase {
  /// Opening the local data or the mock servers.
  opening,

  /// The app is running: see [StartupController.session].
  ready,

  /// The app could not open: see [StartupController.failure].
  failed,
}

/// One running copy of the app state, with its display preferences and
/// navigation.
final class StartupSession {
  /// Creates a session.
  StartupSession({required this.services, required this.prefs})
    : navigation = ShellNavigation();

  /// The services and state objects.
  final AppServices services;

  /// Display and accessibility preferences.
  final UiPrefs prefs;

  /// Which page the shell shows.
  final ShellNavigation navigation;

  /// Whether this is demo mode.
  bool get demoMode => services.demoMode;
}

/// Opens the app, reopens it in or out of demo mode, and recovers from
/// local data that cannot be opened.
///
/// It performs the following:
/// 1. [start] opens the real data (`AppServices.open`) or, when asked,
///    demo mode, starts the services and loads the display preferences.
/// 2. A failure becomes a [StartupFailure] with plain words and next steps
///    for the start-up screen.
/// 3. [switchToDemo], [switchToReal] and [restart] close the running
///    session and open a new one. The setup wizard's "Try demo mode" and
///    the settings' "Delete all local data" use them; read the controller
///    with `context.read<StartupController?>()`.
/// 4. [deleteLocalDataAndStartOver] deletes the local data that could not
///    be opened and starts again, with the setup wizard.
///
/// Demo mode in the app always connects to mock servers that are already
/// running (`dart run mock_servers`, default `http://127.0.0.1:8700`). The
/// mock servers are a development dependency and never ship in the app;
/// tests start them in-process and pass their own [DemoServicesOpener].
/// When they do not answer, the start-up screen says how to start them.
class StartupController extends ChangeNotifier {
  /// Creates the controller. Call [start].
  StartupController({
    required this._openReal,
    required this._openDemo,
    this.deleteLocalData,
    StartupOptions? options,
  }) : _demo = options?.demo ?? false,
       demoUrl = options?.demoUrl ?? StartupOptions().demoUrl;

  final ServicesOpener _openReal;
  final DemoServicesOpener _openDemo;

  /// Deletes local data that cannot be opened; no delete button when null.
  final LocalDataEraser? deleteLocalData;

  /// Where demo mode looks for the mock servers.
  final Uri demoUrl;

  StartupPhase _phase = StartupPhase.opening;
  StartupSession? _session;
  StartupFailure? _failure;
  bool _demo;
  UiPrefs? _lastPrefs;
  Future<void> _queue = Future.value();
  bool _disposed = false;

  /// Where start-up is.
  StartupPhase get phase => _phase;

  /// The running session, when [phase] is ready.
  StartupSession? get session => _session;

  /// Why the app could not open, when [phase] is failed.
  StartupFailure? get failure => _failure;

  /// Whether the current or next session is demo mode.
  bool get demoMode => _demo;

  /// The display preferences last in use, for the start-up screens; null
  /// before the first session.
  UiPrefs? get lastPrefs => _lastPrefs;

  /// Opens the app.
  Future<void> start() => _serial(_open);

  /// Tries the same thing again after a failure.
  Future<void> retry() => _serial(_open);

  /// Closes the running session and opens it again, such as after
  /// "Delete all local data".
  Future<void> restart() => _serial(_open);

  /// Closes the running session and opens demo mode.
  Future<void> switchToDemo() => _serial(() async {
    _demo = true;
    await _open();
  });

  /// Closes demo mode and opens the real data.
  Future<void> switchToReal() => _serial(() async {
    _demo = false;
    await _open();
  });

  /// Deletes the local data that could not be opened (the database, its
  /// key and the saved source passwords), then opens the app afresh.
  Future<void> deleteLocalDataAndStartOver() => _serial(() async {
    final erase = deleteLocalData;
    if (erase == null) return;
    await _close();
    _set(StartupPhase.opening);
    LocalDataDeletion result;
    try {
      result = await erase();
    } on Object {
      result = LocalDataDeletion(
        deleted: const [],
        failed: const ['Local data'],
      );
    }
    if (!result.isComplete) {
      _set(
        StartupPhase.failed,
        failure: StartupFailure(
          StartupProblem.deleteIncomplete,
          notDeleted: result.failed,
        ),
      );
      return;
    }
    _demo = false;
    await _open();
  });

  Future<void> _serial(Future<void> Function() body) {
    final next = _queue.then((_) => _disposed ? null : body());
    _queue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _open() async {
    await _close();
    _set(StartupPhase.opening);
    final demo = _demo;
    AppServices? services;
    try {
      services = demo ? await _openDemo(demoUrl) : await _openReal();
      if (demo && services.isFirstRun) {
        // The campus could not be read: the mock servers are not running.
        throw const DemoServersUnavailableException();
      }
      await services.start();
      final prefs = demo
          ? await UiPrefs.load(InMemoryUiPrefsStore(_lastPrefs?.toJson()))
          : await UiPrefs.load(services.uiPrefsStore);
      if (_disposed) {
        await services.dispose();
        return;
      }
      _lastPrefs = prefs;
      _session = StartupSession(services: services, prefs: prefs);
      _set(StartupPhase.ready);
    } on Object catch (error, stack) {
      if (services != null) {
        try {
          await services.dispose();
        } on Object {
          // Already failing; the error below is the one to show.
        }
      }
      final failure = StartupFailure.from(error, demoUrl: demoUrl);
      if (failure.problem == StartupProblem.unexpected) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'start-up',
          ),
        );
      }
      _set(StartupPhase.failed, failure: failure);
    }
  }

  /// Takes the running session off screen, waits for the frame that
  /// removes it, then stops its services.
  Future<void> _close() async {
    final old = _session;
    if (old == null) return;
    _session = null;
    _set(StartupPhase.opening);
    await Future.any<void>([
      WidgetsBinding.instance.endOfFrame,
      // A hidden window may draw no frames.
      Future<void>.delayed(const Duration(milliseconds: 500)),
    ]);
    await old.prefs.flush();
    await old.services.dispose();
    old.navigation.dispose();
  }

  void _set(StartupPhase phase, {StartupFailure? failure}) {
    _phase = phase;
    _failure = failure;
    if (!_disposed) notifyListeners();
  }

  /// Stops the running session, for app shutdown.
  Future<void> shutdown() => _serial(_close);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
