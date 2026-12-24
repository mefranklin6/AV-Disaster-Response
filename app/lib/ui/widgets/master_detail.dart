import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A list with a detail pane, such as buildings and their affected rooms.
///
/// When the space is at least [breakpoint] wide, times the text size, the
/// two panes sit side by side. Narrower, only one pane shows at a time: the
/// master list, or the detail with a "Back to ..." button above it. Because
/// the breakpoint grows with the text size (900 px at 100%, 1,800 px at
/// 200%), large text gets the single-pane layout instead of two cramped
/// panes (WCAG 1.4.4, 1.4.10).
///
/// When the detail opens in single-pane mode, focus moves to the back
/// button; when it closes, the screen should return focus to the row that
/// opened it.
class MasterDetail extends StatelessWidget {
  /// Creates the layout.
  const MasterDetail({
    super.key,
    required this.master,
    required this.detail,
    required this.onCloseDetail,
    this.backLabel = 'Back to list',
    this.emptyDetail,
    this.breakpoint = 900,
    this.masterWidth = 0.4,
  });

  /// The list.
  final Widget master;

  /// The selected item's detail, or null when nothing is selected.
  final Widget? detail;

  /// Closes the detail; called by the back button in single-pane mode.
  final VoidCallback onCloseDetail;

  /// The back button's label in single-pane mode.
  final String backLabel;

  /// Shown in the detail pane when nothing is selected (two-pane mode).
  final Widget? emptyDetail;

  /// The narrowest width with two panes at 100% text.
  final double breakpoint;

  /// The master pane's share of the width in two-pane mode.
  final double masterWidth;

  /// Whether [width] shows both panes at [textScale] (1.0 is 100%).
  bool isTwoPane(double width, {double textScale = 1.0}) =>
      width >= breakpoint * math.max(1.0, textScale);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        if (isTwoPane(constraints.maxWidth, textScale: scale)) {
          final cs = Theme.of(context).colorScheme;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: constraints.maxWidth * masterWidth,
                child: master,
              ),
              VerticalDivider(width: 1, color: cs.outlineVariant),
              Expanded(child: detail ?? emptyDetail ?? const SizedBox.shrink()),
            ],
          );
        }
        final shown = detail;
        if (shown == null) return master;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: TextButton.icon(
                  autofocus: true,
                  onPressed: onCloseDetail,
                  icon: const Icon(Icons.arrow_back),
                  label: Text(backLabel),
                ),
              ),
            ),
            Expanded(child: shown),
          ],
        );
      },
    );
  }
}
