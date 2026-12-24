// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:material_ui/material_ui.dart';

/// A centred message for an empty list, a screen with nothing to show yet,
/// or a feature that is not set up.
///
/// The icon is decorative; [title] and [text] carry the meaning.
class EmptyState extends StatelessWidget {
  /// Creates an empty state.
  const EmptyState({
    super.key,
    required this.icon,
    required this.text,
    this.title,
    this.action,
  });

  /// A decorative icon.
  final IconData icon;

  /// An optional short title, shown in bold above [text].
  final String? title;

  /// What is (or is not) here, stated as a fact.
  final String text;

  /// An optional button, such as "Add a source".
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(icon, size: 40, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (title case final title?) ...[
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurface),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    );
  }
}
