import 'package:adr_core/adr_core.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'incident_logic.dart';
import 'incident_widgets.dart';

/// The open incident's state, allowed transitions, opening time, room
/// counts and recovery facts.
///
/// Recovery facts and the suggested next state come from live monitoring.
/// The suggestion is held steady ([SteadySuggestion]); while live updates
/// are [paused] the facts on screen stay as they were.
class IncidentHeader extends StatefulWidget {
  /// Creates the header.
  const IncidentHeader({super.key, required this.paused, this.holdFor});

  /// Whether live updates are paused.
  final bool paused;

  /// How long a new recovery suggestion must stay before it is shown.
  final Duration? holdFor;

  @override
  State<IncidentHeader> createState() => _IncidentHeaderState();
}

class _IncidentHeaderState extends State<IncidentHeader> with SectionActions {
  late final SteadySuggestion _steady = SteadySuggestion(
    hold: widget.holdFor ?? const Duration(minutes: 1),
  );
  RecoveryReport? _report;
  IncidentState? _suggested;
  IncidentState? _stateSeen;
  Set<String>? _frozenAffected;

  void _follow(IncidentCommandState state, Incident incident) {
    if (_stateSeen != incident.state) {
      _stateSeen = incident.state;
      _steady.reset();
      _report = null;
    }
    if (widget.paused) {
      _frozenAffected ??= incident.affectedDeviceIds;
      return;
    }
    _frozenAffected = null;
    final report = state.recovery;
    if (report == null || identical(report, _report)) return;
    final before = _report;
    _report = report;
    final suggested = report.suggestedState;
    _suggested = _steady.update(
      suggested != null && incident.state.canMoveTo(suggested)
          ? suggested
          : null,
      report.evaluatedAt,
    );
    if (before != null && before.text != report.text) {
      final ticking = TickerMode.valuesOf(context).enabled;
      if (ticking) Announcer.maybeOf(context)?.announce(report.text);
    }
  }

  Future<void> _move(
    IncidentCommandState state,
    IncidentState from,
    IncidentState to,
    RoomCounts counts,
  ) async {
    // One command at a time: a second press while the first runs is
    // ignored rather than sent twice.
    if (state.busy) return;
    if (to == IncidentState.closed) {
      final ok = await showConfirmDialog(
        context,
        title: 'Close the incident?',
        message:
            '${PlainText.count(counts.remaining, 'room')} still '
            '${counts.remaining == 1 ? 'needs' : 'need'} a visit. Closing '
            'stops incident polling and moves the incident to History. It '
            'cannot be reopened.',
        confirmLabel: 'Close incident',
        destructive: true,
      );
      if (!ok || !mounted || state.current?.state != from) return;
    }
    await act(() => state.moveTo(to));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final status = context.watch<StatusState?>();
    final incident = state.current!;
    _follow(state, incident);
    final time = TimeText.of(context);
    final counts = RoomCounts.of(
      incident,
      affectedDeviceIds: _frozenAffected ?? incident.affectedDeviceIds,
      roomOfDevice: (id) => status?.deviceById(id)?.roomId,
      jobs: state.jobs(),
    );
    final report = _report;
    final suggested = _suggested;
    return IncidentCard(
      title: 'Incident status',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('State:'),
            StatusChip.incident(incident.state),
            Text('Kind: ${kindLabel(incident.kind)}'),
          ],
        ),
        const SizedBox(height: 8),
        FactRow(
          label: 'Opened',
          // With the date, so an incident that runs past midnight reads
          // right.
          value:
              '${DateFormat.MMMd().format(incident.openedAt.toLocal())}, '
              '${time.clock(incident.openedAt)}',
        ),
        FactRow(
          label: 'Affected rooms',
          value: PlainText.count(counts.affected, 'room'),
        ),
        FactRow(label: 'Done', value: PlainText.count(counts.done, 'room')),
        FactRow(
          label: 'Blocked',
          value: PlainText.count(counts.blocked, 'room'),
        ),
        FactRow(
          label: 'Still to visit',
          value: PlainText.count(counts.remaining, 'room'),
        ),
        if (report != null) FactRow(label: 'Recovery', value: report.text),
        if (suggested != null && suggested != incident.state)
          FactRow(
            label: 'Suggested next step',
            value: '${transitionLabel(incident.state, suggested)}.',
          ),
        if (widget.paused)
          const FactRow(
            label: 'Live updates',
            value:
                'Paused. Recovery facts and counts stay as they were until '
                'you resume. Incident commands still work.',
          ),
        const SizedBox(height: 12),
        _KindPicker(
          value: incident.kind,
          onChanged: (k) => act(() => state.setKind(k)),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final next in allowedTransitions(incident.state))
              next == IncidentState.closed
                  ? OutlinedButton.icon(
                      onPressed: () =>
                          _move(state, incident.state, next, counts),
                      icon: const Icon(Icons.flag_outlined),
                      label: Text(transitionLabel(incident.state, next)),
                    )
                  : FilledButton.tonalIcon(
                      onPressed: () =>
                          _move(state, incident.state, next, counts),
                      icon: Icon(incidentStateSpec(next).icon),
                      label: Text(transitionLabel(incident.state, next)),
                    ),
          ],
        ),
        if (actionError case final error?) InlineError(error),
      ],
    );
  }
}

class _KindPicker extends StatefulWidget {
  const _KindPicker({required this.value, required this.onChanged});

  final IncidentKind value;

  /// Saves the choice; returns whether it worked.
  final Future<bool> Function(IncidentKind kind) onChanged;

  @override
  State<_KindPicker> createState() => _KindPickerState();
}

class _KindPickerState extends State<_KindPicker> {
  // No changing key: a new field would drop keyboard focus after a choice.
  // The field follows [_KindPicker.value] through its initial value.
  final GlobalKey<FormFieldState<IncidentKind>> _field = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: fieldWidth(context, constraints.maxWidth, 280),
        child: DropdownButtonFormField<IncidentKind>(
          key: _field,
          initialValue: widget.value,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Kind of incident'),
          items: [
            for (final kind in kindChoices)
              DropdownMenuItem(value: kind, child: Text(kindLabel(kind))),
          ],
          onChanged: (k) async {
            if (k == null || k == widget.value) return;
            final ok = await widget.onChanged(k);
            // Show the saved kind again when saving failed.
            if (!ok && mounted) _field.currentState?.reset();
          },
        ),
      ),
    );
  }
}
