import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/time_text.dart';
import 'incident_logic.dart';
import 'incident_widgets.dart';

/// Declaring an incident by hand: what it does, the kind, and the button.
class DeclareSection extends StatefulWidget {
  /// Creates the section.
  const DeclareSection({super.key});

  @override
  State<DeclareSection> createState() => _DeclareSectionState();
}

class _DeclareSectionState extends State<DeclareSection> with SectionActions {
  IncidentKind _kind = IncidentKind.unspecified;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final status = context.watch<StatusState?>();
    final offline = status == null
        ? null
        : [
            for (final d in status.activeDevices)
              if (status.stateOf(d.id) == DeviceState.offline) d,
          ];
    final offlineRooms = offline == null
        ? 0
        : {for (final d in offline) ?d.roomId}.length;
    return IncidentCard(
      title: 'Declare an incident',
      children: [
        const Text(
          'No incident is open. Declare one when many rooms need a visit '
          'at once. The incident covers every device that is offline when '
          'you declare it, and opens the technicians, plan board, run '
          'sheets, message drafts and timeline.',
        ),
        if (offline != null) ...[
          const SizedBox(height: 8),
          FactRow(
            label: 'Offline now',
            value:
                '${PlainText.count(offline.length, 'device')} in '
                '${PlainText.count(offlineRooms, 'room')}',
          ),
        ],
        const SizedBox(height: 12),
        _KindChooser(value: _kind, onChanged: (k) => setState(() => _kind = k)),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            // Not disabled while busy: a disabled button would drop
            // keyboard focus. A second press is ignored instead.
            onPressed: () {
              if (!state.busy) act(() => state.declare(kind: _kind));
            },
            icon: const Icon(Icons.campaign_outlined),
            label: const Text('Declare incident'),
          ),
        ),
        if (actionError case final error?) InlineError(error),
      ],
    );
  }
}

/// A labelled group of radio buttons for the incident kind.
class _KindChooser extends StatelessWidget {
  const _KindChooser({required this.value, required this.onChanged});

  final IncidentKind value;
  final ValueChanged<IncidentKind> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: 'Kind of incident',
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Kind of incident',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          RadioGroup<IncidentKind>(
            groupValue: value,
            onChanged: (k) {
              if (k != null) onChanged(k);
            },
            child: Wrap(
              spacing: 8,
              children: [
                for (final kind in kindChoices)
                  IntrinsicWidth(
                    child: RadioListTile<IncidentKind>(
                      value: kind,
                      title: Text(kindLabel(kind)),
                      contentPadding: const EdgeInsetsDirectional.only(end: 12),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A detection result offering an incident, with its facts and
/// "Confirm as incident".
///
/// While live updates are paused the suggestion on screen is held; a newer
/// one waits until the commander resumes.
class SuggestionSection extends StatefulWidget {
  /// Creates the section.
  const SuggestionSection({super.key, required this.paused});

  /// Whether live updates are paused.
  final bool paused;

  @override
  State<SuggestionSection> createState() => _SuggestionSectionState();
}

class _SuggestionSectionState extends State<SuggestionSection>
    with SectionActions {
  DetectionResult? _held;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final live = state.suggestion;
    if (!widget.paused) _held = live;
    final shown = _held;
    final waiting = widget.paused && !identical(live, shown) && live != null;
    if (shown == null) {
      if (!waiting) return const SizedBox.shrink();
      return const Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: Text('A detection update is waiting. Resume updates to see it.'),
      );
    }
    final time = TimeText.of(context);
    final status = context.watch<StatusState?>();
    final rooms = status == null
        ? null
        : {
            for (final id in shown.affectedDeviceIds)
              ?status.deviceById(id)?.roomId,
          }.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: IncidentCard(
        title: 'Suggested incident',
        children: [
          Text(
            'Detection found the pattern below at '
            '${time.clock(shown.evaluatedAt)}. Nothing opens until you '
            'confirm it.',
          ),
          const SizedBox(height: 8),
          for (final rule in shown.firingRules)
            FactRow(
              label: DetectionRuleIds.label(rule.ruleId),
              value: rule.text,
            ),
          FactRow(
            label: 'Affected devices',
            value: rooms == null
                ? PlainText.count(shown.affectedDeviceIds.length, 'device')
                : '${PlainText.count(shown.affectedDeviceIds.length, 'device')}'
                      ' in ${PlainText.count(rooms, 'room')}',
          ),
          FactRow(
            label: 'Offline now',
            value: PlainText.count(shown.offlineDeviceIds.length, 'device'),
          ),
          if (shown.suggestedKind != IncidentKind.unspecified)
            FactRow(
              label: 'Suggested kind',
              value: kindLabel(shown.suggestedKind),
            ),
          for (final hint in shown.hints)
            FactRow(label: 'Pattern', value: hint.text),
          if (waiting) ...[
            const SizedBox(height: 8),
            const Text(
              'A newer detection update is waiting. Resume updates to see it.',
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () {
                  if (!state.busy) act(state.confirmSuggestion);
                },
                icon: const Icon(Icons.check),
                label: const Text('Confirm as incident'),
              ),
              OutlinedButton(
                onPressed: state.dismissSuggestion,
                child: const Text('Dismiss suggestion'),
              ),
            ],
          ),
          if (actionError case final error?) InlineError(error),
        ],
      ),
    );
  }
}
