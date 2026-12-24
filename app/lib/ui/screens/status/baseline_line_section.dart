import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../state/status_state.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'status_text.dart';

/// The word, icon and tone for every [BaselineState].
StatusSpec baselineStateSpec(BaselineState state) => switch (state) {
  BaselineState.noBaseline => const StatusSpec(
    'No baseline',
    Icons.lan_outlined,
    Tone.neutral,
  ),
  BaselineState.monitoringOff => const StatusSpec(
    'Monitoring off',
    Icons.toggle_off_outlined,
    Tone.neutral,
  ),
  BaselineState.notChecked => const StatusSpec(
    'Not checked yet',
    Icons.schedule,
    Tone.neutral,
  ),
  BaselineState.unknown => deviceStateSpec(DeviceState.unknown),
  BaselineState.answering => const StatusSpec(
    'All answering',
    Icons.check_circle_outline,
    Tone.good,
  ),
  BaselineState.notAnswering => const StatusSpec(
    'Not answering',
    Icons.cancel_outlined,
    Tone.alert,
  ),
};

/// "Network baseline": offline hosts compared with the saved network
/// baseline, from the ping sources that watch it, with a button that
/// opens the Network page.
///
/// With no baseline saved, or ping monitoring off, it says so in one line.
class BaselineLineSection extends StatelessWidget {
  /// Creates the section.
  const BaselineLineSection({
    super.key,
    required this.savedBaselines,
    required this.checks,
    required this.now,
    this.onOpenNetwork,
  });

  /// How many baselines are saved.
  final int savedBaselines;

  /// One entry per enabled ping source.
  final List<PingBaselineCheck> checks;

  /// The current time, for "since 10:02".
  final DateTime now;

  /// Opens the Network page. Null hides the button.
  final VoidCallback? onOpenNetwork;

  @override
  Widget build(BuildContext context) {
    final line = baselineLine(
      savedBaselines: savedBaselines,
      checks: checks,
      now: now,
      time: TimeText.of(context),
    );
    return SectionCard(
      title: 'Network baseline',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip.spec(baselineStateSpec(line.state)),
            Text(line.text),
          ],
        ),
        if (onOpenNetwork != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: onOpenNetwork,
              icon: const Icon(Icons.lan_outlined),
              label: const Text('Open Network page'),
            ),
          ),
        ],
      ],
    );
  }
}
