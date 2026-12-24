import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../widgets/section_card.dart';

/// A plain error message shown next to the control that caused it, as an
/// icon and words (WCAG 3.3.1). It is a live region, so screen readers
/// read it when it appears.
class InlineError extends StatelessWidget {
  /// Creates the message.
  const InlineError(this.message, {super.key});

  /// What went wrong.
  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(Icons.error_outline, color: cs.error)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message, style: TextStyle(color: cs.error)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs incident commands for a section and keeps the section's own error
/// message, so it shows next to the section's controls.
mixin SectionActions<T extends StatefulWidget> on State<T> {
  /// The section's last error, or `null`.
  String? actionError;

  /// Runs [action]. On failure the state's plain message (or a generic one)
  /// becomes [actionError]. Returns whether it worked.
  Future<bool> act(Future<Object?> Function() action) async {
    if (mounted) setState(() => actionError = null);
    try {
      await action();
      return true;
    } on Object {
      if (!mounted) return false;
      final state = context.read<IncidentCommandState>();
      setState(
        () => actionError =
            state.lastError ?? 'The action did not complete. Try again.',
      );
      return false;
    }
  }
}

/// The current text scale, at least 1.
double textScaleOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 4.0);

/// A width of [base] logical pixels grown with the text scale, but never
/// wider than [available].
double fieldWidth(BuildContext context, double available, double base) {
  final w = base * textScaleOf(context);
  return w > available ? available : w;
}

/// A thin outlined box that groups related content, such as one stop.
class OutlinedBox extends StatelessWidget {
  /// Creates a box.
  const OutlinedBox({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  /// The content.
  final Widget child;

  /// Space inside the border.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        border: Border.all(color: cs.outline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    );
  }
}

/// Gives the [IncidentCard] below it a focus node for its heading, so the
/// page can move keyboard focus to the section when the control the
/// commander used goes away (WCAG 2.4.3).
class SectionAnchor extends InheritedWidget {
  /// Puts [node] on the heading of the card in [child].
  const SectionAnchor({super.key, required this.node, required super.child});

  /// The heading's focus node.
  final FocusNode node;

  /// The anchor node for [context], or `null` outside a [SectionAnchor].
  static FocusNode? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SectionAnchor>()?.node;

  @override
  bool updateShouldNotify(SectionAnchor oldWidget) => oldWidget.node != node;
}

/// A titled card for one incident section: the shared [SectionCard], with
/// the [SectionAnchor] focus node above it on its level 2 heading.
class IncidentCard extends StatelessWidget {
  /// Creates a card titled [title].
  const IncidentCard({super.key, required this.title, required this.children});

  /// The section title, a level 2 heading.
  final String title;

  /// The section content, top to bottom.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: title,
    headingFocusNode: SectionAnchor.maybeOf(context),
    children: children,
  );
}
