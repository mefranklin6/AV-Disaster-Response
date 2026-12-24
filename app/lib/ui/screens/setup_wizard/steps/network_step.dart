import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../state/setup_state.dart';
import '../../../widgets/status_chip.dart';
import '../../../widgets/time_text.dart';
import '../wizard_common.dart';

/// Step 6 (optional): what a network baseline is for, the sign-off
/// warning, and a link to the Network screen.
class NetworkStep extends StatelessWidget {
  /// Creates the step.
  const NetworkStep({super.key, required this.onOpenNetwork});

  /// Opens the Network screen.
  final VoidCallback onOpenNetwork;

  @override
  Widget build(BuildContext context) {
    final config = context.watch<SetupState>().config;
    final baselines = config.baselines.length;
    final subnets = config.subnets.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'This step is optional. A network baseline is a saved list of the '
          'devices that answer on your AV subnets. The app compares later '
          'scans with it, and a ping source can watch the devices in it, '
          'including devices no other source knows.',
        ),
        gap,
        const WizardNote(
          icon: Icons.warning_amber,
          tone: Tone.attention,
          title: 'Get sign-off first',
          text:
              'A subnet sweep can look like an attack to an intrusion '
              'detection system. Get sign-off from your network and security '
              'teams before you sweep, and sweep only the subnets they '
              'approve.',
        ),
        gap,
        Text(
          '${plural(subnets, 'subnet')} and '
          '${plural(baselines, 'baseline')} saved.',
        ),
        smallGap,
        ButtonRow(
          children: [
            OutlinedButton.icon(
              onPressed: onOpenNetwork,
              icon: const Icon(Icons.lan_outlined),
              label: const Text('Open the Network screen'),
            ),
          ],
        ),
        smallGap,
        const Text(
          'Opening the Network screen closes setup. You can reopen setup '
          'from Settings.',
        ),
      ],
    );
  }
}
