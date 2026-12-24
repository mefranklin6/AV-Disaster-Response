import 'package:material_ui/material_ui.dart';

import 'heading.dart';

/// The scrolling body of a screen: a level 1 heading with the screen's
/// name, optional actions, then the content.
///
/// Every screen starts with exactly one level 1 heading, so screen reader
/// users can jump straight to the content (WCAG 2.4.1, 2.4.6).
class ScreenBody extends StatelessWidget {
  /// Creates a screen body.
  const ScreenBody({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.headingFocusNode,
    this.maxWidth = 1200,
    this.lazy = true,
  });

  /// The screen's name, shown as its level 1 heading.
  final String title;

  /// Controls shown under the heading, such as "Declare incident".
  final List<Widget> actions;

  /// The content, top to bottom.
  final List<Widget> children;

  /// Lets the shell move focus to the heading.
  final FocusNode? headingFocusNode;

  /// The widest the content grows, for readable line lengths.
  final double maxWidth;

  /// Whether to build only the children on screen (a lazy [ListView]),
  /// the default.
  ///
  /// Pass false when a child keeps itself alive (for example with
  /// [AutomaticKeepAliveClientMixin]) or holds controls that must stay laid
  /// out while scrolled away. A lazy list can then hand Tab a control that
  /// was never laid out. With false, every child is built and laid out in
  /// a [SingleChildScrollView]; keep that for pages of a few sections, not
  /// long lists.
  final bool lazy;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.all(24);
    final content = [
      Heading(title, focusNode: headingFocusNode),
      if (actions.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 8, children: actions),
      ],
      const SizedBox(height: 16),
      ...children,
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: lazy
            ? ListView(padding: padding, children: content)
            : SingleChildScrollView(
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: content,
                ),
              ),
      ),
    );
  }
}
