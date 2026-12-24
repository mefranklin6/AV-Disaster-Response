import 'package:material_ui/material_ui.dart';

import '../../shell/shell_models.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import 'status_text.dart';

/// Says that the board is frozen ("Pause updates") or that polling is
/// stopped, with the matching resume button.
class PausedNotice extends StatelessWidget {
  /// Creates the notice.
  const PausedNotice({
    super.key,
    required this.displayPaused,
    required this.monitoringPaused,
    required this.shownAt,
    required this.pendingUpdate,
    required this.onResumeUpdates,
    required this.onResumeMonitoring,
  });

  /// Whether the commander paused updates on screen.
  final bool displayPaused;

  /// Whether polling is stopped.
  final bool monitoringPaused;

  /// When the shown data was last updated, as text, or null.
  final String? shownAt;

  /// Whether newer data waits behind the pause.
  final bool pendingUpdate;

  /// Shows the newest data again.
  final VoidCallback onResumeUpdates;

  /// Restarts polling.
  final VoidCallback onResumeMonitoring;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shownAt = this.shownAt;
    final sentences = [
      if (displayPaused)
        'Updates are paused. The board shows data'
            '${shownAt == null ? '' : ' from $shownAt'}.'
            '${pendingUpdate ? ' Newer data is waiting.' : ''}',
      if (monitoringPaused) 'Monitoring is paused. Sources are not checked.',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: toneBorder(cs, Tone.attention), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip.spec(freshnessSpec(FreshnessState.paused)),
              Text(sentences.join(' ')),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (displayPaused)
                OutlinedButton.icon(
                  onPressed: onResumeUpdates,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Resume updates'),
                ),
              if (monitoringPaused)
                OutlinedButton.icon(
                  onPressed: onResumeMonitoring,
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Resume monitoring'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Review queue": how many duplicates and room matches wait, with a
/// button that opens the queue on Rooms & devices.
class ReviewQueueSection extends StatelessWidget {
  /// Creates the section.
  const ReviewQueueSection({
    super.key,
    required this.duplicates,
    required this.matches,
    this.onOpen,
  });

  /// Possible duplicate devices waiting.
  final int duplicates;

  /// Room match problems waiting.
  final int matches;

  /// Opens the Review queue tab of Rooms & devices. Null hides the
  /// button.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Review queue',
      children: [
        Text(reviewSentence(duplicates: duplicates, matches: matches)),
        if (onOpen != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.meeting_room_outlined),
              label: const Text('Open review queue'),
            ),
          ),
        ],
      ],
    );
  }
}
