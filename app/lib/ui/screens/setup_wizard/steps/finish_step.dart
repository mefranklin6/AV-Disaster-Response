import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../state/desktop_state.dart';
import '../../../../state/setup_state.dart';
import '../../../widgets/fact_row.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../../../widgets/time_text.dart';
import '../wizard_common.dart';

/// Step 7: a summary of what is set up, and the desktop options.
///
/// "Start monitoring" is in the wizard's button bar.
class FinishStep extends StatelessWidget {
  /// Creates the step.
  const FinishStep({super.key});

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final desktop = context.watch<DesktopState>();
    final config = setup.config;
    final campus = config.campus;
    final shop = campus?.defaultShop;
    final deviceSources = [
      for (final s in config.sources)
        if (s.kind.providesDevices) s,
    ];
    final scheduleSources = [
      for (final s in config.sources)
        if (s.kind.providesSchedule) s,
    ];
    final cs = Theme.of(context).colorScheme;

    String sourceLine(SourceConfig s) {
      final result = setup.testResults[s.id];
      final test = result == null
          ? 'not tested in setup'
          : testResultSpec(result.status).label.toLowerCase();
      return '${s.label} (${s.kind.label}): ${s.enabled ? test : 'turned off'}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('What is set up', level: 3),
        smallGap,
        FactRow(label: 'Campus', value: campus?.name ?? 'Not set'),
        FactRow(
          label: 'Shop location',
          value: shop == null
              ? 'Not set'
              : '${shop.label} at ${formatPoint(shop.point)}',
        ),
        FactRow(label: 'Buildings', value: '${config.buildings.length}'),
        FactRow(label: 'Rooms', value: '${config.rooms.length}'),
        FactRow(
          label: 'Device sources',
          value: deviceSources.isEmpty
              ? 'None'
              : deviceSources.map(sourceLine).join('\n'),
        ),
        FactRow(
          label: 'Schedule sources',
          value: scheduleSources.isEmpty
              ? 'None. Without a schedule, room priorities read Unknown.'
              : scheduleSources.map(sourceLine).join('\n'),
        ),
        FactRow(
          label: 'Network baselines',
          value: '${config.baselines.length}',
        ),
        if (campus == null) ...[
          smallGap,
          const WizardNote(
            icon: Icons.error_outline,
            tone: Tone.alert,
            text:
                'The campus is not set. Go back to step 2 and enter the '
                'campus name and area before you start monitoring.',
          ),
        ],
        gap,
        const Heading('On this PC', level: 3),
        smallGap,
        SwitchListTile(
          value: desktop.launchAtLogin,
          onChanged: (v) => desktop.setLaunchAtLogin(v),
          title: const Text('Start with Windows'),
          subtitle: Text(
            desktop.launchAtLogin
                ? 'On: the app starts when you sign in to Windows.'
                : 'Off: start the app yourself.',
          ),
        ),
        SwitchListTile(
          value: desktop.closeToTray,
          onChanged: (v) => desktop.setCloseToTray(v),
          title: const Text('Keep running in the tray when closed'),
          subtitle: Text(
            desktop.closeToTray
                ? 'On: closing the window keeps monitoring in the tray.'
                : 'Off: closing the window stops monitoring.',
          ),
        ),
        if (desktop.lastError case final error?) ...[
          smallGap,
          Text(error, style: TextStyle(color: cs.error)),
        ],
        gap,
        Text(
          campus == null
              ? 'Monitoring can start once the campus is set.'
              : 'Choose "Start monitoring" to read the sources now. You can '
                    'change any of this later in Settings.',
        ),
        if (config.sources.isNotEmpty)
          Text(
            '${plural(config.sources.where((s) => s.enabled).length, 'source')} '
            'will be read.',
          ),
      ],
    );
  }
}
