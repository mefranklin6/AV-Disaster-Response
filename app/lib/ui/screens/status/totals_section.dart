import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'status_text.dart';

/// "Devices": counts by state against every tracked (not retired) device,
/// as plain sentences and as labelled count tiles.
class TotalsSection extends StatelessWidget {
  /// Creates the section.
  const TotalsSection({
    super.key,
    required this.counts,
    required this.down,
    required this.withoutBuilding,
    required this.now,
  });

  /// Counts over every tracked device.
  final StateCounts counts;

  /// Device sources whose last poll failed.
  final List<DownSource> down;

  /// Counts of devices with no building yet.
  final StateCounts withoutBuilding;

  /// The current time, for "since 10:02".
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final sentences = totalsSentences(
      counts: counts,
      down: down,
      now: now,
      time: TimeText.of(context),
    );
    final noBuilding = withoutBuilding.total;
    return SectionCard(
      title: 'Devices',
      children: [
        Text(sentences.join(' '), style: Theme.of(context).textTheme.bodyLarge),
        if (counts.total > 0) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final state in const [
                DeviceState.offline,
                DeviceState.unknown,
                DeviceState.conflict,
                DeviceState.degraded,
                DeviceState.online,
              ])
                _CountTile(
                  chip: StatusChip.device(state),
                  count: counts[state],
                  spoken:
                      '${deviceStateSpec(state).label}: '
                      '${plural(counts[state], 'device')}',
                ),
              _CountTile(
                chip: const StatusChip(
                  label: 'Tracked',
                  icon: Icons.inventory_2_outlined,
                  tone: Tone.neutral,
                ),
                count: counts.total,
                spoken: 'Tracked: ${plural(counts.total, 'device')}',
              ),
            ],
          ),
        ],
        if (noBuilding > 0) ...[
          const SizedBox(height: 12),
          Text(
            '${plural(noBuilding, 'tracked device')} '
            '${noBuilding == 1 ? 'has' : 'have'} no building yet'
            '${withoutBuilding.offline > 0 ? '; ${withoutBuilding.offline} of them ${withoutBuilding.offline == 1 ? 'is' : 'are'} offline' : ''}.',
          ),
        ],
      ],
    );
  }
}

/// One state with its count. Read as one phrase: "Offline: 41 devices".
class _CountTile extends StatelessWidget {
  const _CountTile({
    required this.chip,
    required this.count,
    required this.spoken,
  });

  final Widget chip;
  final int count;
  final String spoken;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$count', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            chip,
          ],
        ),
      ),
    );
  }
}
