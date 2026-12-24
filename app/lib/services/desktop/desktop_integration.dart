import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// What the commander picked in the tray menu.
enum TrayCommand {
  /// Show the main window.
  open,

  /// Pause or resume polling.
  togglePause,

  /// Open the declare-incident flow.
  declareIncident,

  /// Quit the app.
  quit,
}

/// One OS notification.
///
/// Wording states facts and never diagnoses. Notifications never carry
/// room schedule details or person names: they can show on a locked screen
/// or a projector.
@immutable
final class DesktopNotice {
  /// Creates a notice.
  const DesktopNotice({required this.title, required this.body});

  /// A detection rule fired. Only counts are given.
  factory DesktopNotice.incidentSuggested({
    required int offlineDevices,
    required int buildings,
  }) => DesktopNotice(
    title: 'Possible AV incident',
    body:
        '${_count(offlineDevices, 'device')} offline'
        '${buildings > 0 ? ' in ${_count(buildings, 'building')}' : ''}. '
        'Open AV Disaster Response to review.',
  );

  /// A data source stopped answering or rejected the sign-in.
  factory DesktopNotice.sourceFailing(
    String sourceLabel, {
    bool signInRejected = false,
  }) => signInRejected
      ? DesktopNotice(
          title: 'Data source sign-in rejected',
          body:
              '$sourceLabel rejected the sign-in. Its devices show as '
              'Unknown until it accepts it again.',
        )
      : DesktopNotice(
          title: 'Data source not answering',
          body:
              '$sourceLabel is not answering. Its devices show as Unknown '
              'until it answers again.',
        );

  /// A data source answered again.
  factory DesktopNotice.sourceRecovered(String sourceLabel) => DesktopNotice(
    title: 'Data source answering again',
    body: '$sourceLabel is answering again.',
  );

  /// The title.
  final String title;

  /// The body text.
  final String body;

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  @override
  String toString() => 'DesktopNotice($title)';
}

/// The desktop shell around the app: tray icon and menu, close and
/// minimize to tray, launch at login, and OS notifications.
///
/// Windows has the only implementation in v1
/// ([WindowsDesktopIntegration]); others are added behind this interface.
abstract interface class DesktopIntegration {
  /// Sets up the tray icon and window behaviour.
  Future<void> init({bool closeToTray = true, bool minimizeToTray = false});

  /// What the commander picks in the tray menu.
  Stream<TrayCommand> get commands;

  /// Updates the tray menu's Pause/Resume item and tooltip.
  Future<void> setMonitoringPaused(bool paused);

  /// Whether closing the window hides it in the tray instead of quitting.
  Future<void> setCloseToTray(bool value);

  /// Whether minimizing hides the window in the tray.
  Future<void> setMinimizeToTray(bool value);

  /// Shows a notification.
  Future<void> notify(DesktopNotice notice);

  /// Whether the app starts when the user signs in to Windows.
  Future<bool> isLaunchAtLoginEnabled();

  /// Turns launch at login on or off. Off unless the commander turns it on.
  Future<void> setLaunchAtLogin(bool enabled);

  /// Brings the main window to the front.
  Future<void> showWindow();

  /// Closes the window and ends the app, bypassing close-to-tray. Call it
  /// after the services are disposed.
  Future<void> quit();

  /// Removes the tray icon.
  Future<void> dispose();
}

/// A [DesktopIntegration] that does nothing but record, for tests, demos
/// on unsupported platforms, and widget tests.
class HeadlessDesktopIntegration implements DesktopIntegration {
  /// Creates the integration.
  HeadlessDesktopIntegration();

  final StreamController<TrayCommand> _commands =
      StreamController<TrayCommand>.broadcast();

  /// Every notice shown.
  final List<DesktopNotice> notices = [];

  /// The last value given to each setting.
  bool paused = false, closeToTray = true, minimizeToTray = false;

  /// Whether launch at login is on.
  bool launchAtLogin = false;

  /// Whether [quit] was called.
  bool quitCalled = false;

  /// Simulates a tray menu pick.
  void pick(TrayCommand command) => _commands.add(command);

  @override
  Future<void> init({
    bool closeToTray = true,
    bool minimizeToTray = false,
  }) async {
    this.closeToTray = closeToTray;
    this.minimizeToTray = minimizeToTray;
  }

  @override
  Stream<TrayCommand> get commands => _commands.stream;

  @override
  Future<void> setMonitoringPaused(bool paused) async => this.paused = paused;

  @override
  Future<void> setCloseToTray(bool value) async => closeToTray = value;

  @override
  Future<void> setMinimizeToTray(bool value) async => minimizeToTray = value;

  @override
  Future<void> notify(DesktopNotice notice) async => notices.add(notice);

  @override
  Future<bool> isLaunchAtLoginEnabled() async => launchAtLogin;

  @override
  Future<void> setLaunchAtLogin(bool enabled) async => launchAtLogin = enabled;

  @override
  Future<void> showWindow() async {}

  @override
  Future<void> quit() async => quitCalled = true;

  @override
  Future<void> dispose() => _commands.close();
}

/// Keeps a second copy of the app from running against the same local
/// data, with an exclusive lock on a file in the app support directory.
///
/// The OS releases the lock when the process ends, even after a crash, so
/// a stale lock file never blocks a restart.
final class SingleInstanceGuard {
  SingleInstanceGuard._(this._file);

  final RandomAccessFile _file;

  /// Takes the lock on [lockFile], or returns `null` when another instance
  /// holds it.
  static Future<SingleInstanceGuard?> acquire(File lockFile) async {
    await lockFile.parent.create(recursive: true);
    final handle = await lockFile.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive);
      return SingleInstanceGuard._(handle);
    } on FileSystemException {
      await handle.close();
      return null;
    }
  }

  /// Releases the lock.
  Future<void> release() async {
    try {
      await _file.unlock();
    } finally {
      await _file.close();
    }
  }
}
