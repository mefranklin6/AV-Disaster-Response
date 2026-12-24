import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/announcer.dart';

/// Opens an https link in the default browser. Returns whether it worked.
typedef LinkOpener = Future<bool> Function(Uri uri);

/// Opens the map credit link.
///
/// The app has no URL-launcher plugin, so on Windows this hands the
/// address to the shell's URL handler as a single argument (no command
/// line is parsed). Only https addresses are opened. Tests replace
/// [opener].
abstract final class MapLinks {
  /// The opener in use.
  static LinkOpener opener = _openWithShell;

  static Future<bool> _openWithShell(Uri uri) async {
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return false;
    }
    if (!Platform.isWindows) return false;
    try {
      final result = await Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        uri.toString(),
      ]);
      return result.exitCode == 0;
    } on Object {
      return false;
    }
  }

  /// Opens [url]; when that fails, copies it to the clipboard and says so.
  static Future<void> open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    final opened = uri != null && await opener(uri);
    if (opened || !context.mounted) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    const message =
        'The browser could not be opened. The link was copied to the '
        'clipboard.';
    Announcer.announceNow(context, message);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text(message)));
  }
}
