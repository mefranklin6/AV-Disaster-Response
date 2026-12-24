import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/legacy.dart' as wm;

import 'destinations.dart';

/// Sets the Windows title bar text, such as "Status - AV Disaster
/// Response" (WCAG 2.4.2).
///
/// Flutter's [Title] widget names the page for assistive technology but
/// does not change the Windows caption, so the app sets both. The base
/// class only remembers the caption, for tests and headless runs;
/// [WindowCaption.native] writes it to the window through window_manager.
class WindowCaption {
  /// Creates a caption that is only remembered.
  WindowCaption();

  /// Creates a caption that is written to the app's window.
  factory WindowCaption.native() = _NativeWindowCaption;

  String? _caption;

  /// The caption set last, or null.
  String? get caption => _caption;

  /// Sets the caption. Setting the same text again does nothing.
  void set(String caption) {
    if (caption == _caption) return;
    _caption = caption;
    apply(caption);
  }

  /// Writes [caption] to the window. Does nothing here.
  @protected
  void apply(String caption) {}
}

class _NativeWindowCaption extends WindowCaption {
  @override
  void apply(String caption) {
    // The 0.5.x-compatible bridge, not nativeapi's
    // `WindowManager.getCurrent()`: on Windows that is `GetActiveWindow()`,
    // which answers null while the app's window is hidden (start-up, the
    // tray) or another app is in front, so the caption would be lost. The
    // bridge falls back to this process's only Flutter host window and
    // keeps it once found.
    // ignore: deprecated_member_use
    unawaited(wm.windowManager.setTitle(caption).catchError((Object _) {}));
  }
}

/// Names the page: the [Title] for assistive technology and, while the
/// page's route is on top, the Windows caption from the nearest
/// [WindowCaption] provider.
class PageTitle extends StatelessWidget {
  /// Creates the title for [page], such as "Status".
  const PageTitle({super.key, required this.page, required this.child});

  /// The page name, without the app name.
  final String page;

  /// The page.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final title = pageTitle(page);
    // Depends on the route, so a page under a dialog or the setup wizard
    // takes the caption back when it is on top again.
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    final caption = Provider.of<WindowCaption?>(context, listen: false);
    if (onTop && caption != null && caption.caption != title) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) caption.set(title);
      });
    }
    return Title(
      title: title,
      color: Theme.of(context).colorScheme.primary,
      child: child,
    );
  }
}
