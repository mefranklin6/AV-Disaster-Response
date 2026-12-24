import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/fact_row.dart';
import '../../widgets/heading.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'status_text.dart';

/// What one source card shows.
@immutable
class SourceCardData {
  /// Creates the data.
  const SourceCardData({
    required this.config,
    required this.health,
    required this.checking,
  });

  /// The source's configuration (label, kind, enabled).
  final SourceConfig config;

  /// Its latest health, as shown.
  final SourceHealth health;

  /// Whether a poll of it is running now.
  final bool checking;

  /// The status to show: Turned off for a disabled source.
  SourceStatus get status =>
      config.enabled ? health.status : SourceStatus.disabled;
}

/// "Sources": one card per configured source with its status in words,
/// when it last returned data, how old that data is and its safe message.
class SourceHealthSection extends StatelessWidget {
  /// Creates the section.
  const SourceHealthSection({
    super.key,
    required this.sources,
    required this.now,
    this.onCheckNow,
  });

  /// The cards, in configuration order.
  final List<SourceCardData> sources;

  /// The current time, for data age.
  final DateTime now;

  /// Polls one device source now. Null hides the "Check now" buttons.
  final ValueChanged<String>? onCheckNow;

  @override
  Widget build(BuildContext context) {
    final summary = sourcesSummary([
      for (final s in sources) (kind: s.config.kind, status: s.status),
    ]);
    return SectionCard(
      title: 'Sources',
      children: [
        Text(summary),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 12.0;
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final minWidth = 300 * scale;
            final width = constraints.maxWidth;
            final columns = ((width + gap) / (minWidth + gap)).floor().clamp(
              1,
              3,
            );
            final cardWidth = (width - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final s in sources)
                  SizedBox(
                    width: cardWidth,
                    child: _SourceCard(
                      data: s,
                      now: now,
                      onCheckNow:
                          onCheckNow != null &&
                              s.config.enabled &&
                              s.config.kind.providesDevices
                          ? () => onCheckNow!(s.config.id)
                          : null,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.data, required this.now, this.onCheckNow});

  final SourceCardData data;
  final DateTime now;
  final VoidCallback? onCheckNow;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final time = TimeText.of(context);
    final health = data.health;
    final status = data.status;
    final spec = sourceStatusSpec(status);
    final last = health.lastSuccess;
    final attempt = health.lastAttempt;
    final age = health.dataAge(now);
    final kind = data.config.kind;
    final message = health.message;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: toneBorder(cs, spec.tone), width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Heading(data.config.label, level: 3),
            const SizedBox(height: 4),
            Text(
              kind.isKnown ? kind.label : 'Not supported in this version',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusChip.spec(spec),
                if (isUntestedKind(kind))
                  const StatusChip(
                    label: untestedSourceText,
                    icon: Icons.science_outlined,
                    tone: Tone.info,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            FactRow(
              label: 'Last good data',
              value: last == null ? 'None yet' : momentText(last, now, time),
              labelWidth: 120,
            ),
            FactRow(
              label: 'Data age',
              value: age == null ? 'No data yet' : durationText(age),
              labelWidth: 120,
            ),
            if (attempt != null)
              FactRow(
                label: 'Last checked',
                value: momentText(attempt, now, time),
                labelWidth: 120,
              ),
            if (message != null && message.trim().isNotEmpty)
              FactRow(label: 'Message', value: message, labelWidth: 120),
            if (data.checking) ...[
              const SizedBox(height: 4),
              Text(
                'Checking now.',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ],
            // Always enabled, so focus is not lost while a check runs; a
            // second press joins the running poll.
            if (onCheckNow != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: onCheckNow,
                icon: const Icon(Icons.refresh),
                // The name starts with the visible label (WCAG 2.5.3).
                label: Text(
                  'Check now',
                  semanticsLabel: 'Check now, ${data.config.label}',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
