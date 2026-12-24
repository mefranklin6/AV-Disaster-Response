import 'package:material_ui/material_ui.dart';

/// Asks the commander to confirm an action, such as closing an incident or
/// deleting local data (WCAG 3.3.4).
///
/// Returns true only when the confirm button was pressed; Escape, the
/// cancel button and tapping outside return false. Focus starts on the
/// cancel button, so pressing Enter by accident does nothing harmful.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => ConfirmDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
    ),
  );
  return result ?? false;
}

/// The dialog shown by [showConfirmDialog].
class ConfirmDialog extends StatelessWidget {
  /// Creates the dialog.
  const ConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.cancelLabel = 'Cancel',
    this.destructive = false,
  });

  /// The question, such as "Close this incident?".
  final String title;

  /// What will happen, stated plainly.
  final String message;

  /// The confirm button's label, naming the action ("Close incident").
  final String confirmLabel;

  /// The cancel button's label.
  final String cancelLabel;

  /// Whether the action cannot be undone; the confirm button uses the error
  /// colours.
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Semantics(header: true, child: Text(title)),
      content: SingleChildScrollView(child: Text(message)),
      scrollable: false,
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: cs.error,
                  foregroundColor: cs.onError,
                )
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
