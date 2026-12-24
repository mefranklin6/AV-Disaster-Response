import 'package:material_ui/material_ui.dart';

import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../wizard_common.dart';

/// Step 1: what the app does, its read-only and privacy promises, and the
/// choice between demo mode and setting up a real campus.
class WelcomeStep extends StatelessWidget {
  /// Creates the step.
  const WelcomeStep({
    super.key,
    required this.onSetUp,
    this.onTryDemo,
    this.demoMode = false,
  });

  /// Moves on to the campus step.
  final VoidCallback onSetUp;

  /// Restarts the app in demo mode, or null when this build cannot.
  final VoidCallback? onTryDemo;

  /// Whether the app is already in demo mode.
  final bool demoMode;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'AV Disaster Response helps one incident commander run the response '
          'to a campus AV outage. It performs the following:',
        ),
        smallGap,
        const _Numbered([
          'Reads the systems you already have (Extron GVE, '
              'AV-System-Metrics, NetDisco, ping, Astra Schedule or a '
              'schedule file) and merges them into one device list.',
          'Places devices in rooms and buildings on a campus map.',
          'Spots outages and ranks rooms by what is in session.',
          'Splits the work across your technicians by priority and '
              'walking distance.',
          'Drafts the messages you send through Teams or email.',
        ]),
        gap,
        const Heading('Our promises', level: 3),
        smallGap,
        const WizardNote(
          icon: Icons.visibility_outlined,
          title: 'Read-only',
          text:
              'The app only reads from your systems. It never changes '
              'devices, rooms, schedules or settings on them.',
        ),
        smallGap,
        const WizardNote(
          icon: Icons.lock_outline,
          title: 'Private',
          text:
              'Passwords, tokens and keys stay in Windows secure storage, '
              'encrypted for your Windows account, and never appear in '
              'exports. Schedules keep only the '
              'room, times, event type and headcount, never names. The app '
              'sends no telemetry and checks for no updates.',
        ),
        gap,
        const Heading('How do you want to start?', level: 3),
        smallGap,
        if (demoMode)
          const WizardNote(
            icon: Icons.science_outlined,
            tone: Tone.info,
            title: 'Demo mode is on',
            text:
                'You are looking at a fictional campus from the mock servers '
                'on this PC. Nothing is saved.',
          )
        else ...[
          const Text(
            'Demo mode shows a fictional campus from mock servers on this PC '
            'only. Nothing is saved. Apart from map tiles, nothing is sent '
            'to other computers. The mock servers must be running on this '
            'PC.',
          ),
          smallGap,
        ],
        ButtonRow(
          children: [
            FilledButton.icon(
              onPressed: onSetUp,
              icon: const Icon(Icons.school_outlined),
              label: const Text('Set up my campus'),
            ),
            if (!demoMode && onTryDemo != null)
              OutlinedButton.icon(
                onPressed: onTryDemo,
                icon: const Icon(Icons.science_outlined),
                label: const Text('Try demo mode'),
              ),
          ],
        ),
        if (!demoMode && onTryDemo == null) ...[
          smallGap,
          const Text(
            'To try demo mode, start the app in demo mode from the '
            'developer tools.',
          ),
        ],
      ],
    );
  }
}

class _Numbered extends StatelessWidget {
  const _Numbered(this.items);

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${i + 1}. '),
                Expanded(child: Text(items[i])),
              ],
            ),
          ),
      ],
    );
  }
}
