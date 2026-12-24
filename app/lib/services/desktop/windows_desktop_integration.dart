import 'dart:async';
import 'dart:io';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart' as tray;

import 'desktop_integration.dart';
import 'desktop_window.dart';

/// The Windows [DesktopIntegration], on tray_manager, window_manager,
/// launch_at_startup and local_notifier.
///
/// - Tray menu: Open, Pause monitoring / Resume monitoring, Declare
///   incident, Quit. A left click or double click on the icon opens the
///   window.
/// - Close to tray (default on): the window's close button hides the
///   window; Quit in the tray menu ends the app. Minimize to tray (default
///   off) hides the window when it is minimized. Both need the tray icon:
///   without it the window closes and minimizes as usual. The rules are in
///   [TrayWindowBinding]; the window is found through [NativeDesktopWindow]
///   even while it is hidden or another app is in front.
/// - Launch at login registers the executable for the signed-in user
///   through launch_at_startup's native `LaunchAtLogin`, and is off unless
///   the commander turns it on.
/// - Notifications use local_notifier (Windows toast notifications).
///
/// The tray icon is read from [iconPath], by default
/// `data/flutter_assets/assets/tray_icon.ico` next to the executable. If
/// the file is missing the tray icon is not shown and everything else
/// still works.
final class WindowsDesktopIntegration implements DesktopIntegration {
  /// Creates the integration. [appName] is shown in notifications and in
  /// the Windows startup list.
  ///
  /// [window] replaces the app's native window, for tests.
  WindowsDesktopIntegration({
    this.appName = 'AV Disaster Response',
    String? iconPath,
    DesktopWindow? window,
  }) : _window = TrayWindowBinding(window ?? NativeDesktopWindow()),
       iconPath =
           iconPath ??
           p.join(
             p.dirname(Platform.resolvedExecutable),
             'data',
             'flutter_assets',
             'assets',
             'tray_icon.ico',
           );

  /// The app's display name.
  final String appName;

  /// The tray icon file.
  final String iconPath;

  final StreamController<TrayCommand> _commands =
      StreamController<TrayCommand>.broadcast();
  tray.TrayIcon? _icon;
  tray.MenuItem? _pauseItem;
  final TrayWindowBinding _window;
  bool _notifierReady = false;
  LaunchAtLogin? _launch;

  @override
  Stream<TrayCommand> get commands => _commands.stream;

  @override
  Future<void> init({
    bool closeToTray = true,
    bool minimizeToTray = false,
  }) async {
    _launch = LaunchAtLogin.createWithIdAndDisplayName(appName, appName)
      ?..setProgram(Platform.resolvedExecutable, const []);
    try {
      await localNotifier.setup(appName: appName);
      _notifierReady = true;
    } on Object {
      _notifierReady = false;
    }
    try {
      _setUpTray();
    } on Object {
      // No tray: the window then closes and minimizes as usual.
      _icon = null;
    }
    try {
      await _window.attach(
        closeToTray: closeToTray,
        minimizeToTray: minimizeToTray,
        trayShown: _icon != null,
      );
    } on Object {
      // The window could not be watched: its close button and minimizing
      // then work as usual. The app must still open.
    }
  }

  /// Whether the tray icon is shown.
  bool get trayShown => _icon != null;

  /// Whether the window's close button currently hides the window.
  bool get closeHidesWindow => _window.preventsClose;

  void _setUpTray() {
    if (!File(iconPath).existsSync()) return;
    final icon = tray.TrayIcon.create();
    if (icon == null) return;
    icon.icon = tray.Image.fromFile(iconPath);
    icon.setTooltip(appName);

    tray.MenuItem item(String label, TrayCommand command) {
      final menuItem = tray.MenuItem.createWithLabelAndType(
        label,
        tray.MenuItemType.normal,
      )!;
      menuItem.addListener((event) {
        if (event is tray.MenuItemClickedEvent) _command(command);
      });
      return menuItem;
    }

    final menu = tray.Menu.create()!;
    menu.addItem(item('Open', TrayCommand.open));
    _pauseItem = item('Pause monitoring', TrayCommand.togglePause);
    menu.addItem(_pauseItem);
    menu.addItem(item('Declare incident', TrayCommand.declareIncident));
    menu.addSeparator();
    menu.addItem(item('Quit', TrayCommand.quit));
    icon.setContextMenu(menu);
    icon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
    icon.addListener((event) {
      if (event is tray.TrayIconClickedEvent ||
          event is tray.TrayIconDoubleClickedEvent) {
        _command(TrayCommand.open);
      }
    });
    icon.setVisible(true);
    _icon = icon;
  }

  void _command(TrayCommand command) {
    if (command == TrayCommand.open) unawaited(showWindow());
    if (!_commands.isClosed) _commands.add(command);
  }

  @override
  Future<void> setMonitoringPaused(bool paused) async {
    _pauseItem?.label = paused ? 'Resume monitoring' : 'Pause monitoring';
    _icon?.setTooltip(paused ? '$appName (monitoring paused)' : appName);
  }

  @override
  Future<void> setCloseToTray(bool value) => _window.update(closeToTray: value);

  @override
  Future<void> setMinimizeToTray(bool value) =>
      _window.update(minimizeToTray: value);

  @override
  Future<void> notify(DesktopNotice notice) async {
    if (!_notifierReady) return;
    await localNotifier.notify(
      LocalNotification(title: notice.title, body: notice.body),
    );
  }

  @override
  Future<bool> isLaunchAtLoginEnabled() async => _launch?.isEnabled ?? false;

  @override
  Future<void> setLaunchAtLogin(bool enabled) async {
    final launch = _launch;
    if (launch == null) {
      throw UnsupportedError('Launch at login is not available.');
    }
    final ok = enabled ? launch.enable() : launch.disable();
    if (!ok) {
      throw StateError(
        enabled
            ? 'Windows did not accept the startup entry.'
            : 'Windows did not remove the startup entry.',
      );
    }
  }

  @override
  Future<void> showWindow() => _window.show();

  @override
  Future<void> quit() async {
    await dispose();
    await _window.quit();
  }

  @override
  Future<void> dispose() async {
    _launch?.dispose();
    _launch = null;
    _icon?.setVisible(false);
    _icon?.dispose();
    _icon = null;
    // The next session's integration binds the window again.
    await _window.detach();
    if (!_commands.isClosed) await _commands.close();
  }
}
