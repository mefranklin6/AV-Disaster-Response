import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../services/desktop/desktop_integration.dart';

/// The desktop options on the settings screen: close and minimize to the
/// tray, launch at login and desktop notifications.
///
/// Close to tray is on by default so monitoring keeps running when the
/// window closes; launch at login is off until the commander turns it on.
/// Launch at login lives in Windows itself and is read from there; the
/// other options are saved in the local store.
class DesktopState extends ChangeNotifier {
  /// Creates the state.
  DesktopState({required this._desktop, required this._store});

  final DesktopIntegration _desktop;
  final LocalStore _store;

  static const String _prefsKey = 'desktop';

  bool _closeToTray = true;
  bool _minimizeToTray = false;
  bool _notifications = true;
  bool _launchAtLogin = false;
  String? _lastError;
  bool _disposed = false;

  /// Reads the saved options and the launch-at-login setting.
  Future<void> load() async {
    final saved = await _store.loadPreferences(_prefsKey);
    _closeToTray = saved?['closeToTray'] as bool? ?? true;
    _minimizeToTray = saved?['minimizeToTray'] as bool? ?? false;
    _notifications = saved?['notifications'] as bool? ?? true;
    try {
      _launchAtLogin = await _desktop.isLaunchAtLoginEnabled();
    } on Object {
      _launchAtLogin = false;
    }
    _notify();
  }

  /// Whether closing the window hides it to the tray.
  bool get closeToTray => _closeToTray;

  /// Whether minimizing the window hides it to the tray.
  bool get minimizeToTray => _minimizeToTray;

  /// Whether desktop notifications are shown.
  bool get notificationsEnabled => _notifications;

  /// Whether the app starts when the commander signs in to Windows.
  bool get launchAtLogin => _launchAtLogin;

  /// What went wrong in the last failed change, in plain language.
  String? get lastError => _lastError;

  /// Sets [closeToTray].
  Future<void> setCloseToTray(bool value) async {
    _closeToTray = value;
    await _desktop.setCloseToTray(value);
    await _save();
  }

  /// Sets [minimizeToTray].
  Future<void> setMinimizeToTray(bool value) async {
    _minimizeToTray = value;
    await _desktop.setMinimizeToTray(value);
    await _save();
  }

  /// Sets [notificationsEnabled].
  Future<void> setNotificationsEnabled(bool value) async {
    _notifications = value;
    await _save();
  }

  /// Turns launch at login on or off in Windows.
  Future<void> setLaunchAtLogin(bool value) async {
    try {
      await _desktop.setLaunchAtLogin(value);
      _launchAtLogin = await _desktop.isLaunchAtLoginEnabled();
      _lastError = null;
    } on Object {
      _lastError = 'Windows did not accept the launch at sign-in setting.';
    }
    _notify();
  }

  /// Shows [notice] when notifications are on. A notification Windows
  /// refuses is dropped: it must never stop monitoring.
  Future<void> notify(DesktopNotice notice) async {
    if (!_notifications) return;
    try {
      await _desktop.notify(notice);
    } on Object {
      // Nothing to show the commander here; the board has the same facts.
    }
  }

  Future<void> _save() async {
    _notify();
    await _store.savePreferences(_prefsKey, {
      'closeToTray': _closeToTray,
      'minimizeToTray': _minimizeToTray,
      'notifications': _notifications,
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
