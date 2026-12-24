import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Shows that something did not work, with an optional retry button.
///
/// The message is shown in a live region, so screen readers hear it when
/// it appears (WCAG 4.1.3). The message and the title always pass through
/// [Redaction.redactText], so a token or password that slipped into either
/// is masked before it is shown.
class ErrorPanel extends StatelessWidget {
  /// Creates a panel showing [message].
  ErrorPanel({
    super.key,
    required String message,
    String? title,
    this.onRetry,
    this.retryLabel = 'Try again',
  }) : message = Redaction.redactText(message),
       title = title == null ? null : Redaction.redactText(title);

  /// Creates a panel for [error]. A [SourceException] shows its own
  /// message, which is already safe; anything else shows a generic message,
  /// because its text may contain details that must not be shown.
  factory ErrorPanel.forError(
    Object error, {
    Key? key,
    String? title,
    VoidCallback? onRetry,
    String retryLabel = 'Try again',
  }) => ErrorPanel(
    key: key,
    message: safeErrorMessage(error),
    title: title,
    onRetry: onRetry,
    retryLabel: retryLabel,
  );

  /// The text shown for [error]: the message of a [SourceException], or a
  /// generic sentence for anything else.
  static String safeErrorMessage(Object error) => switch (error) {
    SourceException(:final message) => message,
    _ => 'The action did not complete. Details are in the app log.',
  };

  /// The message, redacted.
  final String message;

  /// An optional short title, such as "Could not load the inventory",
  /// redacted.
  final String? title;

  /// Called by the retry button. No button when null.
  final VoidCallback? onRetry;

  /// The retry button's label.
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.errorContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.onErrorContainer),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.error_outline, color: cs.onErrorContainer),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title case final title?)
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: cs.onErrorContainer,
                          ),
                        ),
                      Text(
                        message,
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style:
                    OutlinedButton.styleFrom(
                      foregroundColor: cs.onErrorContainer,
                    ).copyWith(
                      // Keep the theme's 3 px focus outline (WCAG 2.4.7).
                      side: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.focused)
                            ? BorderSide(
                                color: AppTheme.focusRing(cs),
                                width: 3,
                              )
                            : BorderSide(color: cs.onErrorContainer),
                      ),
                    ),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(retryLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
