import 'package:material_ui/material_ui.dart';

/// One labelled fact, such as "Last seen: 10:04:31", read as one phrase by
/// screen readers.
///
/// On wide layouts the label and value sit side by side; when the space is
/// narrow, or the text is large, the value wraps under the label instead of
/// being cut off (WCAG 1.4.4, 1.4.10).
class FactRow extends StatelessWidget {
  /// Creates a fact row. Give either [value] or [child].
  const FactRow({
    super.key,
    required this.label,
    this.value,
    this.child,
    this.labelWidth = 160,
  }) : assert(value != null || child != null);

  /// What the fact is ("IP address").
  final String label;

  /// The fact as text.
  final String? value;

  /// The fact as a widget, such as a [StatusChip]. Used when [value] is
  /// null.
  final Widget? child;

  /// The label column width on wide layouts.
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labelText = Text(
      label,
      style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
    );
    final valueWidget = child ?? Text(value!);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final sideBySide = constraints.maxWidth >= labelWidth * scale * 2.2;
            if (!sideBySide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [labelText, valueWidget],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: labelWidth * scale, child: labelText),
                const SizedBox(width: 12),
                Expanded(child: valueWidget),
              ],
            );
          },
        ),
      ),
    );
  }
}
