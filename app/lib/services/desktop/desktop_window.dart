// window_manager's 0.5.x-compatible bridge is deprecated but deliberate
// here; see NativeDesktopWindow.
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/legacy.dart' as wm;

/// The app's main window, as the tray integration drives it.
///
/// A small seam so the close-to-tray and minimize-to-tray rules in
/// [TrayWindowBinding] can be tested without a native window.
abstract interface class DesktopWindow {
  /// Starts reporting the window's close button and minimizing.
  ///
  /// [onCloseRequested] is called for every close request, whether or not
  /// [setPreventClose] kept the window open. [onMinimized] is called when
  /// the window is minimized.
  Future<void> attach({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimized,
  });

  /// Stops reporting and lets the close button close the window again.
  Future<void> detach();

  /// Whether the close button leaves the window open (and only reports).
  Future<void> setPreventClose(bool value);

  /// Restores the window if it is minimized, shows it and focuses it.
  Future<void> show();

  /// Hides the window. The app keeps running.
  Future<void> hide();

  /// Closes the window past [setPreventClose], which ends the app.
  Future<void> destroy();
}

/// The [DesktopWindow] of this process, through window_manager's
/// 0.5.x-compatible bridge (`package:window_manager/legacy.dart`).
///
/// Not nativeapi's `WindowManager.getCurrent()`: on Windows that is
/// `GetActiveWindow()`, which answers null while the window is hidden
/// (start-up, the tray) or another app is in front, so close and minimize
/// would never be wired. The bridge falls back to this process's only
/// Flutter host window, keeps it once found, and wires listeners and
/// prevent-close set before the window was found as soon as it is.
final class NativeDesktopWindow
    with wm.WindowListener
    implements DesktopWindow {
  /// Creates the window binding.
  NativeDesktopWindow();

  wm.WindowManager get _manager => wm.windowManager;

  VoidCallback? _onClose;
  VoidCallback? _onMinimized;
  bool _attached = false;
  bool _preventClose = false;

  @override
  Future<void> attach({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimized,
  }) async {
    _onClose = onCloseRequested;
    _onMinimized = onMinimized;
    if (_attached) return;
    _attached = true;
    _manager.addListener(this);
    // Looks the window up now, so its events are wired before the first
    // close or minimize even if nothing else addresses it first.
    await _manager.ensureInitialized();
  }

  @override
  Future<void> detach() async {
    _onClose = null;
    _onMinimized = null;
    if (_attached) {
      _attached = false;
      _manager.removeListener(this);
    }
    // Only undo what this binding set: another binding may own it now.
    if (_preventClose) {
      _preventClose = false;
      await _manager.setPreventClose(false);
    }
  }

  @override
  Future<void> setPreventClose(bool value) async {
    if (value == _preventClose) return;
    _preventClose = value;
    await _manager.setPreventClose(value);
  }

  @override
  Future<void> show() async {
    // show() restores a minimized window and waits for the window when
    // none has been found yet.
    await _manager.show();
    await _manager.focus();
  }

  @override
  Future<void> hide() => _manager.hide();

  @override
  Future<void> destroy() => _manager.destroy();

  @override
  void onWindowClose() => _onClose?.call();

  @override
  void onWindowMinimize() => _onMinimized?.call();
}

/// The close-to-tray and minimize-to-tray rules for one window.
///
/// It performs the following:
/// 1. The close button hides the window when close to tray is on and the
///    tray icon is shown. Without a tray icon the window always closes, so
///    the app can never be left running with no way back to it.
/// 2. Minimizing hides the window when minimize to tray is on and the
///    tray icon is shown.
/// 3. [quit] closes the window past both rules.
final class TrayWindowBinding {
  /// Creates the rules for [window].
  TrayWindowBinding(this.window);

  /// The window.
  final DesktopWindow window;

  bool _closeToTray = true;
  bool _minimizeToTray = false;
  bool _trayShown = false;
  bool _quitting = false;
  bool _attached = false;

  /// Whether the close button hides the window.
  bool get closeToTray => _closeToTray;

  /// Whether minimizing hides the window.
  bool get minimizeToTray => _minimizeToTray;

  /// Whether the tray icon is shown.
  bool get trayShown => _trayShown;

  /// Whether the close button currently keeps the window open.
  bool get preventsClose =>
      _attached && _closeToTray && _trayShown && !_quitting;

  /// Starts watching the window with these settings.
  ///
  /// If the window cannot be watched, this throws and leaves the close
  /// button closing the window as usual.
  Future<void> attach({
    required bool closeToTray,
    required bool minimizeToTray,
    required bool trayShown,
  }) async {
    _closeToTray = closeToTray;
    _minimizeToTray = minimizeToTray;
    _trayShown = trayShown;
    _attached = true;
    try {
      await window.attach(
        onCloseRequested: _onCloseRequested,
        onMinimized: _onMinimized,
      );
      await window.setPreventClose(preventsClose);
    } on Object {
      _attached = false;
      try {
        await window.detach();
      } on Object {
        // Already failing; the first error is the one reported.
      }
      rethrow;
    }
  }

  /// Changes the settings.
  Future<void> update({
    bool? closeToTray,
    bool? minimizeToTray,
    bool? trayShown,
  }) async {
    _closeToTray = closeToTray ?? _closeToTray;
    _minimizeToTray = minimizeToTray ?? _minimizeToTray;
    _trayShown = trayShown ?? _trayShown;
    if (_attached) await window.setPreventClose(preventsClose);
  }

  void _onCloseRequested() {
    // The window stayed open only when the close was prevented.
    if (preventsClose) unawaited(window.hide());
  }

  void _onMinimized() {
    if (_minimizeToTray && _trayShown && !_quitting) {
      unawaited(window.hide());
    }
  }

  /// Brings the window to the front.
  Future<void> show() => window.show();

  /// Stops watching the window.
  Future<void> detach() async {
    if (!_attached) return;
    _attached = false;
    await window.detach();
  }

  /// Closes the window past close to tray, which ends the app.
  Future<void> quit() async {
    _quitting = true;
    await detach();
    await window.destroy();
  }
}
