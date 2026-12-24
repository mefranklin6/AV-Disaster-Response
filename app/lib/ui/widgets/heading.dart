// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:material_ui/material_ui.dart';

/// A page or section title exposed to assistive technology as a heading
/// (WCAG 1.3.1, 2.4.6).
///
/// Use level 1 once per page, for the page title, and level 2 for sections.
/// The heading is its own semantics node named exactly by its visible text,
/// so a card around it cannot merge it into other text.
///
/// With a [focusNode], that same node is also focusable and reports when
/// it has focus, so a screen reader follows focus to the heading and reads
/// it as a heading (WCAG 2.4.3).
class Heading extends StatelessWidget {
  /// Creates a heading showing [text].
  const Heading(this.text, {super.key, this.level = 1, this.focusNode});

  /// The visible text, which is also the accessible name.
  final String text;

  /// 1 for the page title, 2 for sections, 3 for subsections.
  final int level;

  /// Optional focus node, so a screen can move focus to its heading (for
  /// example after closing a detail pane). Tab and Shift+Tab always skip
  /// the heading, whatever the node's own setting, because it is not a
  /// control.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final style = switch (level) {
      1 => theme.headlineSmall,
      2 => theme.titleLarge,
      _ => theme.titleMedium,
    };
    Widget child = Text(text, style: style);
    if (focusNode case final node?) {
      // Inside the header node, so Focus's own semantics (focusable,
      // focused and the focus action) merge into it rather than forming
      // an unnamed node around the heading.
      child = Focus(focusNode: node, skipTraversal: true, child: child);
    }
    return Semantics(
      container: true,
      header: true,
      headingLevel: level.clamp(1, 6),
      child: child,
    );
  }
}
