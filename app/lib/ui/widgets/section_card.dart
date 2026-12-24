import 'package:material_ui/material_ui.dart';

import 'heading.dart';

/// A titled card that groups one section of a screen.
///
/// The title is a level 2 [Heading], so screen reader users can jump
/// between sections.
class SectionCard extends StatelessWidget {
  /// Creates a section card.
  const SectionCard({
    super.key,
    required this.title,
    required this.children,
    this.trailing,
    this.headingLevel = 2,
    this.headingFocusNode,
    this.padding = const EdgeInsets.all(16),
  });

  /// The section title.
  final String title;

  /// The section content, top to bottom.
  final List<Widget> children;

  /// An optional control next to the title, such as a "Copy" button. It
  /// wraps under the title when space is short.
  final Widget? trailing;

  /// The heading level of [title].
  final int headingLevel;

  /// Optional focus node for the title, so a screen can move focus to the
  /// section (for example when the control in use is removed). Tab skips
  /// the title; see [Heading.focusNode].
  final FocusNode? headingFocusNode;

  /// Space inside the card.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Heading(
                  title,
                  level: headingLevel,
                  focusNode: headingFocusNode,
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}
