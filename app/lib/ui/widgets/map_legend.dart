import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import 'heading.dart';
import 'status_chip.dart';

/// One entry of a [MapLegend]: the marker's icon and colour, paired with
/// the word it stands for.
@immutable
class LegendEntry {
  /// Creates an entry.
  const LegendEntry({
    required this.icon,
    required this.label,
    required this.tone,
    this.description,
  });

  /// Creates an entry from a [StatusSpec], so the legend uses the same
  /// icon, word and colour as the status chips.
  LegendEntry.spec(StatusSpec spec, {this.description})
    : icon = spec.icon,
      label = spec.label,
      tone = spec.tone;

  /// The marker icon.
  final IconData icon;

  /// The word for the marker.
  final String label;

  /// The marker colour family.
  final Tone tone;

  /// Optional extra text, such as "Every device in the building is down".
  final String? description;
}

/// Explains the map markers: each colour is paired with an icon and a word
/// (WCAG 1.4.1). The legend is real text, so screen readers can read it,
/// but the map's full text equivalent is the building list next to it.
class MapLegend extends StatelessWidget {
  /// Creates a legend.
  const MapLegend({super.key, required this.entries, this.title = 'Legend'});

  /// The legend for device states, in the order a commander scans them.
  factory MapLegend.deviceStates({Key? key, String title = 'Legend'}) =>
      MapLegend(
        key: key,
        title: title,
        entries: [
          for (final s in const [
            DeviceState.offline,
            DeviceState.degraded,
            DeviceState.conflict,
            DeviceState.unknown,
            DeviceState.online,
          ])
            LegendEntry.spec(deviceStateSpec(s)),
        ],
      );

  /// The heading above the entries.
  final String title;

  /// The entries, top to bottom.
  final List<LegendEntry> entries;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Heading(title, level: 3),
        const SizedBox(height: 8),
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Swatch(entry: e),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (e.description case final d?)
                          Text(d, style: TextStyle(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The marker as drawn on the map: a filled circle with a border in the
/// foreground colour and the icon inside.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.entry});

  final LegendEntry entry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, entry.tone);
    return ExcludeSemantics(
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: toneBorder(cs, entry.tone), width: 2),
        ),
        child: Icon(entry.icon, size: 16, color: fg),
      ),
    );
  }
}

/// A map marker matching a [LegendEntry]: the legend's swatch with a count
/// and a label, never colour alone. Map screens can use it directly.
class MapMarkerBadge extends StatelessWidget {
  /// Creates a marker badge, such as "SCI, 12 offline".
  const MapMarkerBadge({
    super.key,
    required this.entry,
    required this.label,
    this.count,
  });

  /// The state the marker shows.
  final LegendEntry entry;

  /// The building label, such as its acronym.
  final String label;

  /// An optional count, such as the number of offline devices.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, entry.tone);
    final text = count == null ? label : '$label $count';
    return Semantics(
      container: true,
      label: count == null
          ? '$label, ${entry.label}'
          : '$label, $count ${entry.label}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: toneBorder(cs, entry.tone), width: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(entry.icon, size: 14, color: fg),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
