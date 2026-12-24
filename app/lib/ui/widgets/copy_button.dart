import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'announcer.dart';

/// Writes text to the clipboard.
typedef ClipboardWriter = Future<void> Function(String text);

Future<void> _systemClipboard(String text) =>
    Clipboard.setData(ClipboardData(text: text));

/// Copies [text] to the clipboard, for run sheets and message drafts.
///
/// After copying, the button reads "Copied" with a check mark for a few
/// seconds and the confirmation is announced to screen readers at once
/// (WCAG 4.1.3). If the clipboard cannot be written, it says so.
class CopyToClipboardButton extends StatefulWidget {
  /// Creates the button.
  const CopyToClipboardButton({
    super.key,
    required this.text,
    this.label = 'Copy',
    this.copiedMessage = 'Copied to clipboard',
    this.writer = _systemClipboard,
    this.resetAfter = const Duration(seconds: 3),
  });

  /// The text to copy. It is read when the button is pressed.
  final String text;

  /// The button label, naming what is copied ("Copy run sheet").
  final String label;

  /// The confirmation that is announced.
  final String copiedMessage;

  /// Writes to the clipboard. Replaced in tests.
  final ClipboardWriter writer;

  /// How long the button shows "Copied".
  final Duration resetAfter;

  @override
  State<CopyToClipboardButton> createState() => _CopyToClipboardButtonState();
}

enum _CopyResult { none, copied, failed }

class _CopyToClipboardButtonState extends State<CopyToClipboardButton> {
  _CopyResult _result = _CopyResult.none;
  Timer? _reset;

  Future<void> _copy() async {
    _reset?.cancel();
    var result = _CopyResult.copied;
    try {
      await widget.writer(widget.text);
    } on Object {
      result = _CopyResult.failed;
    }
    if (!mounted) return;
    setState(() => _result = result);
    Announcer.announceNow(
      context,
      result == _CopyResult.copied
          ? widget.copiedMessage
          : 'Could not copy to the clipboard',
    );
    _reset = Timer(widget.resetAfter, () {
      if (mounted) setState(() => _result = _CopyResult.none);
    });
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (_result) {
      _CopyResult.none => (Icons.content_copy, widget.label),
      _CopyResult.copied => (Icons.check, 'Copied'),
      _CopyResult.failed => (Icons.error_outline, 'Copy failed'),
    };
    return OutlinedButton.icon(
      onPressed: _copy,
      icon: Icon(icon),
      label: Text(text),
    );
  }
}
