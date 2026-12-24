import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../widgets/status_chip.dart';

/// A building's marker on the map: the icon of its state, its short name
/// and a count line such as "12 offline". Never colour alone.
///
/// The map drawing is hidden from screen readers (the building list is the
/// text equivalent), so the marker is a mouse convenience.
class BuildingMarker extends StatelessWidget {
  /// Creates a marker.
  const BuildingMarker({
    super.key,
    required this.spec,
    required this.title,
    this.detail,
    this.selected = false,
    this.onTap,
  });

  /// The state shown: icon and colours.
  final StatusSpec spec;

  /// The short name, such as "SCI".
  final String title;

  /// The second line, such as "12 offline".
  final String? detail;

  /// Whether the building is selected (thicker border and a ring).
  final bool selected;

  /// Called when the marker is clicked.
  final VoidCallback? onTap;

  /// The title style.
  static const TextStyle titleStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  /// The detail style.
  static const TextStyle detailStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  /// The size the marker needs for [title] and [detail] at [scaler].
  static Size measure(
    String title,
    String? detail,
    TextScaler scaler, {
    bool selected = false,
  }) {
    double widthOf(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size.width;
    }

    final textWidth = math.max(
      widthOf(title, titleStyle),
      detail == null ? 0.0 : widthOf(detail, detailStyle),
    );
    final lines = detail == null ? 1 : 2;
    final lineHeight = scaler.scale(13) * 1.2;
    final border = selected ? 4.0 : 2.0;
    // Padding 6, icon 18, gap 4, text, padding 6, borders, ring.
    final width = 6 + 18 + 4 + textWidth + 6 + border * 2 + 8;
    final height = math.max(18.0, lineHeight * lines) + 8 + border * 2 + 8;
    // A little slack for font metrics; the marker also scales down to fit.
    return Size(width.ceilToDouble() + 6, height.ceilToDouble() + 4);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, spec.tone);
    final border = selected ? 4.0 : 2.0;
    Widget box = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: toneBorder(cs, spec.tone), width: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(spec.icon, size: 18, color: fg),
          const SizedBox(width: 4),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                softWrap: false,
                style: titleStyle.copyWith(color: fg),
              ),
              if (detail case final d?)
                Text(
                  d,
                  maxLines: 1,
                  softWrap: false,
                  style: detailStyle.copyWith(color: fg),
                ),
            ],
          ),
        ],
      ),
    );
    if (selected) {
      box = Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cs.primary, width: 2),
        ),
        child: box,
      );
    }
    final fitted = FittedBox(fit: BoxFit.scaleDown, child: box);
    // A label-only marker (such as the AV shop) lets clicks through, so it
    // never hides a building marker it overlaps at large text sizes.
    if (onTap == null) return Center(child: IgnorePointer(child: fitted));
    return Center(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: onTap, child: fitted),
      ),
    );
  }
}
