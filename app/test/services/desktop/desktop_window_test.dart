import 'dart:io';

import 'package:av_disaster_response/services/desktop/desktop_window.dart';
import 'package:av_disaster_response/services/desktop/windows_desktop_integration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A window that records what was asked of it, and lets the test press
/// the close button or minimize.
final class FakeDesktopWindow implements DesktopWindow {
  VoidCallback? _onClose;
  VoidCallback? _onMinimized;

  /// Whether the close button keeps the window open.
  bool preventClose = false;

  /// Whether the window is shown.
  bool visible = true;

  /// Whether the window is closed for good.
  bool destroyed = false;

  /// Whether close and minimize are reported.
  bool get attached => _onClose != null;

  /// Calls made, in order.
  final List<String> calls = [];

  /// Presses the title bar's close button.
  void pressClose() {
    _onClose?.call();
    if (!preventClose) destroyed = true;
  }

  /// Minimizes the window.
  void minimize() => _onMinimized?.call();

  @override
  Future<void> attach({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimized,
  }) async {
    calls.add('attach');
    _onClose = onCloseRequested;
    _onMinimized = onMinimized;
  }

  @override
  Future<void> detach() async {
    calls.add('detach');
    _onClose = null;
    _onMinimized = null;
    preventClose = false;
  }

  @override
  Future<void> setPreventClose(bool value) async => preventClose = value;

  @override
  Future<void> show() async {
    calls.add('show');
    visible = true;
  }

  @override
  Future<void> hide() async {
    calls.add('hide');
    visible = false;
  }

  @override
  Future<void> destroy() async {
    calls.add('destroy');
    destroyed = true;
  }
}

/// A window that cannot be watched, as when the native window is not
/// found.
final class UnwatchableWindow extends FakeDesktopWindow {
  @override
  Future<void> attach({
    required VoidCallback onCloseRequested,
    required VoidCallback onMinimized,
  }) async {
    calls.add('attach');
    throw StateError('no window');
  }
}

void main() {
  group('TrayWindowBinding', () {
    late FakeDesktopWindow window;
    late TrayWindowBinding binding;

    setUp(() {
      window = FakeDesktopWindow();
      binding = TrayWindowBinding(window);
    });

    test('close to tray hides the window instead of closing it', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: false,
        trayShown: true,
      );
      expect(window.preventClose, isTrue);
      window.pressClose();
      await pumpEventQueue();
      expect(window.destroyed, isFalse);
      expect(window.visible, isFalse);
    });

    test('without a tray icon the close button closes the app', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: true,
        trayShown: false,
      );
      expect(window.preventClose, isFalse);
      window.minimize();
      await pumpEventQueue();
      expect(window.visible, isTrue, reason: 'no tray to come back from');
      window.pressClose();
      await pumpEventQueue();
      expect(window.destroyed, isTrue);
    });

    test('turning close to tray off lets the window close', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: false,
        trayShown: true,
      );
      await binding.update(closeToTray: false);
      expect(window.preventClose, isFalse);
      window.pressClose();
      await pumpEventQueue();
      expect(window.calls, isNot(contains('hide')));
      expect(window.destroyed, isTrue);
    });

    test('minimize to tray hides the window only when it is on', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: false,
        trayShown: true,
      );
      window.minimize();
      await pumpEventQueue();
      expect(window.visible, isTrue);
      await binding.update(minimizeToTray: true);
      window.minimize();
      await pumpEventQueue();
      expect(window.visible, isFalse);
      await binding.show();
      expect(window.visible, isTrue);
    });

    test('settings changed before attach are kept', () async {
      await binding.update(closeToTray: false);
      expect(window.calls, isEmpty, reason: 'nothing bound yet');
      await binding.attach(
        closeToTray: false,
        minimizeToTray: false,
        trayShown: true,
      );
      expect(window.preventClose, isFalse);
    });

    test('quit closes the window past close to tray', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: false,
        trayShown: true,
      );
      await binding.quit();
      expect(window.calls, ['attach', 'detach', 'destroy']);
      expect(window.preventClose, isFalse);
      expect(window.destroyed, isTrue);
      expect(binding.preventsClose, isFalse);
    });

    test('a window that cannot be watched closes as usual', () async {
      final window = UnwatchableWindow();
      final binding = TrayWindowBinding(window);
      await expectLater(
        binding.attach(
          closeToTray: true,
          minimizeToTray: true,
          trayShown: true,
        ),
        throwsStateError,
      );
      expect(binding.preventsClose, isFalse);
      expect(window.preventClose, isFalse);
      expect(window.calls, ['attach', 'detach']);
      // Settings changed later do not try to keep the window open.
      await binding.update(closeToTray: true);
      expect(window.preventClose, isFalse);
    });

    test('detach stops reporting and allows closing again', () async {
      await binding.attach(
        closeToTray: true,
        minimizeToTray: true,
        trayShown: true,
      );
      await binding.detach();
      expect(window.attached, isFalse);
      expect(window.preventClose, isFalse);
      // A second detach does nothing.
      await binding.detach();
      expect(window.calls.where((c) => c == 'detach'), hasLength(1));
    });
  });

  group('WindowsDesktopIntegration window wiring', () {
    // The tray icon file is missing, so no tray icon is created and the
    // test never touches the real notification area.
    final noIcon =
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'adr-desktop-test-no-icon.ico';

    test('binds the window at init, shows it, and closes it on quit', () async {
      final window = FakeDesktopWindow();
      final desktop = WindowsDesktopIntegration(
        iconPath: noIcon,
        window: window,
      );
      await desktop.init(closeToTray: true, minimizeToTray: true);
      expect(window.attached, isTrue);
      expect(desktop.trayShown, isFalse);
      // Without a tray icon the window must not vanish on close.
      expect(desktop.closeHidesWindow, isFalse);
      expect(window.preventClose, isFalse);

      await desktop.showWindow();
      expect(window.calls, contains('show'));

      await desktop.quit();
      expect(window.attached, isFalse);
      expect(window.destroyed, isTrue);
    }, skip: Platform.isWindows ? false : 'Windows only');

    test('a window that cannot be watched does not stop start-up', () async {
      final window = UnwatchableWindow();
      final desktop = WindowsDesktopIntegration(
        iconPath: noIcon,
        window: window,
      );
      await desktop.init();
      expect(desktop.closeHidesWindow, isFalse);
      expect(window.preventClose, isFalse);
      await desktop.dispose();
    }, skip: Platform.isWindows ? false : 'Windows only');

    test('dispose unbinds the window for the next session', () async {
      final window = FakeDesktopWindow();
      final desktop = WindowsDesktopIntegration(
        iconPath: noIcon,
        window: window,
      );
      await desktop.init();
      await desktop.dispose();
      expect(window.attached, isFalse);
      expect(window.destroyed, isFalse);
    }, skip: Platform.isWindows ? false : 'Windows only');
  });
}
