import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/heading.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'status_text.dart';

/// Shown when detection suggests an incident: the facts the rules saw and
/// the patterns found, worded as facts, with "Review and declare incident"
/// and "Dismiss for now".
class SuggestionPanel extends StatelessWidget {
  /// Creates the panel.
  const SuggestionPanel({
    super.key,
    required this.suggestion,
    required this.now,
    required this.onDeclare,
    required this.onDismiss,
    this.busy = false,
    this.error,
  });

  /// What detection found.
  final DetectionResult suggestion;

  /// The current time, for "at 10:05".
  final DateTime now;

  /// Opens the incident from the suggestion.
  final VoidCallback onDeclare;

  /// Hides the suggestion until a rule fires again.
  final VoidCallback onDismiss;

  /// Whether an incident action is running.
  final bool busy;

  /// What went wrong in the last action, shown under the buttons.
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final time = TimeText.of(context);
    final facts = [for (final r in suggestion.firingRules) r.text];
    final hints = [
      for (final h in suggestion.hints)
        if (!facts.contains(h.text)) h.text,
    ];
    final counted = suggestion.affectedDeviceIds.length;
    final error = this.error;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: toneBorder(cs, Tone.attention), width: 2),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Heading('Possible incident', level: 2),
              const StatusChip(
                label: 'Needs review',
                icon: Icons.report_outlined,
                tone: Tone.attention,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Detection found this at '
            '${momentText(suggestion.evaluatedAt, now, time)}'
            '${counted > 0 ? ' and counted ${plural(counted, 'offline device')}' : ''}. '
            'Nothing is opened until you declare it.',
          ),
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Heading('What was seen', level: 3),
            const SizedBox(height: 4),
            for (final f in facts) _Bullet(f),
          ],
          if (hints.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Heading('Patterns', level: 3),
            const SizedBox(height: 4),
            for (final h in hints) _Bullet(h),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: busy ? null : onDeclare,
                icon: const Icon(Icons.emergency_outlined),
                label: const Text('Review and declare incident'),
              ),
              OutlinedButton(
                onPressed: busy ? null : onDismiss,
                child: const Text('Dismiss for now'),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error, style: TextStyle(color: cs.error)),
          ],
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(child: Text('•  ')),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
