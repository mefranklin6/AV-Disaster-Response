import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../widgets/copy_button.dart';
import 'incident_logic.dart';
import 'incident_widgets.dart';

/// Per-technician "Copy run sheet" buttons and "Copy all run sheets", as
/// plain text for Teams. Run sheets hold technician labels, building and
/// room names and device facts only.
class RunSheetsSection extends StatelessWidget {
  /// Creates the section. [writer] replaces the system clipboard in tests.
  const RunSheetsSection({super.key, this.writer});

  /// Writes copied text; the system clipboard by default.
  final ClipboardWriter? writer;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final plan = state.plans?.current;
    if (plan == null) {
      return const IncidentCard(
        title: 'Run sheets',
        children: [Text('Run sheets are ready once there is a plan.')],
      );
    }
    final sheets = state.runSheets;
    final all = state.planText();
    final labels = {
      for (final t in state.current?.technicians ?? const <Technician>[])
        t.id: t.label,
    };
    Widget copy(String text, String label) => writer == null
        ? CopyToClipboardButton(text: text, label: label)
        : CopyToClipboardButton(text: text, label: label, writer: writer!);
    return IncidentCard(
      title: 'Run sheets',
      children: [
        const Text(
          'Plain text for Teams or email: buildings, rooms in order, what is '
          'offline and class times. Copy again after you replan.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final route in orderedRoutes(plan.routes))
              if (sheets[route.technicianId] case final sheet?)
                copy(
                  sheet,
                  'Copy run sheet for '
                  '${labels[route.technicianId] ?? route.label}',
                ),
            ?(all == null ? null : copy(all, 'Copy all run sheets')),
          ],
        ),
      ],
    );
  }
}
