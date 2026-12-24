import 'package:adr_core/adr_core.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/incident_command_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/heading.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'incident_logic.dart';
import 'incident_widgets.dart';
import 'room_dialogs.dart';

/// The plan board: one column per technician with their stops and rooms,
/// room actions, "Why this order", the rooms not assigned, and a prompt
/// when the plan is out of date.
///
/// The board is text, so it is its own text equivalent. Each column is one
/// semantics container and one focus group, so screen readers and the Tab
/// key go technician by technician.
class PlanBoardSection extends StatefulWidget {
  /// Creates the board.
  const PlanBoardSection({
    super.key,
    required this.paused,
    this.techniciansEdited = false,
  });

  /// Whether live updates are paused. Then the out-of-date prompt follows
  /// only the commander's own changes.
  final bool paused;

  /// Whether a technician's start place changed since the plan was made.
  final bool techniciansEdited;

  @override
  State<PlanBoardSection> createState() => _PlanBoardSectionState();
}

class _PlanBoardSectionState extends State<PlanBoardSection>
    with SectionActions {
  bool _wasStale = false;

  Future<void> _update(
    IncidentCommandState state,
    String roomId,
    RoomWorkState next, {
    String? technicianId,
    String? note,
  }) => act(
    () =>
        state.updateRoom(roomId, next, technicianId: technicianId, note: note),
  );

  Future<void> _blocked(
    IncidentCommandState state,
    String roomId,
    String label,
    String? technicianId,
  ) async {
    final note = await showBlockedDialog(
      context,
      label,
      initialNote: state.current?.roomWork[roomId]?.note,
    );
    if (note == null || !mounted) return;
    await _update(
      state,
      roomId,
      RoomWorkState.blocked,
      technicianId: technicianId,
      note: note.isEmpty ? null : note,
    );
  }

  Future<void> _reassign(
    IncidentCommandState state,
    String roomId,
    String label,
    String? currentTechnicianId, {
    String title = 'Reassign',
  }) async {
    final techs = [
      for (final t in orderedTechnicians(
        state.current?.technicians ?? const <Technician>[],
      ))
        if (t.available) t,
    ];
    final picked = await showReassignDialog(
      context,
      roomLabel: label,
      technicians: techs,
      currentTechnicianId: currentTechnicianId,
      title: title,
    );
    if (picked == null || !mounted) return;
    await _update(state, roomId, RoomWorkState.assigned, technicianId: picked);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final config = context.watch<AppConfigState?>()?.config ?? AppConfig();
    final status = context.watch<StatusState?>();
    final incident = state.current!;
    final plan = state.plans?.current;
    final names = PlaceNames(config);
    final time = TimeText.of(context);

    if (plan == null) {
      _wasStale = false;
      return const IncidentCard(
        title: 'Plan board',
        children: [
          Text(
            'No plan yet. Set the technicians on duty, then choose Plan. '
            'The board then lists each technician\'s stops in order.',
          ),
        ],
      );
    }

    final reasons = planStaleReasons(
      incident: incident,
      plan: plan,
      jobs: widget.paused ? null : state.jobs(),
      techniciansEdited: widget.techniciansEdited,
    );
    final stale = reasons.isNotEmpty;
    if (stale && !_wasStale) {
      Announcer.maybeOf(context)?.announce('Plan is out of date.');
    }
    _wasStale = stale;

    final roomCount = plan.routes.fold(0, (n, r) => n + r.rooms.length);
    final buildingCount = {
      for (final r in plan.routes)
        for (final s in r.stops) s.buildingId,
    }.length;
    final labels = {for (final t in incident.technicians) t.id: t.label};

    return IncidentCard(
      title: 'Plan board',
      children: [
        if (stale) ...[
          _StalePrompt(
            reasons: reasons,
            onReplan: () {
              if (!state.busy) act(state.replan);
            },
          ),
          const SizedBox(height: 12),
        ],
        Text(
          'Planned at ${time.clock(plan.createdAt)}: '
          '${PlainText.count(plan.routes.length, 'technician')}, '
          '${PlainText.count(roomCount, 'room')} in '
          '${PlainText.count(buildingCount, 'building')}.',
        ),
        for (final line in plan.explanations) Text(line),
        const SizedBox(height: 12),
        if (plan.routes.isEmpty)
          const Text('No technician is on this plan.')
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final base = 320 * textScaleOf(context);
              final n = ((width + 12) / (base + 12)).floor().clamp(1, 4);
              final columnWidth = (width - 12 * (n - 1)) / n;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final (i, route) in orderedRoutes(plan.routes).indexed)
                    SizedBox(
                      width: columnWidth,
                      child: Semantics(
                        container: true,
                        explicitChildNodes: true,
                        sortKey: OrdinalSortKey(i.toDouble()),
                        child: FocusTraversalGroup(
                          child: _RouteColumn(
                            route: route,
                            plannedAt: plan.createdAt,
                            incident: incident,
                            names: names,
                            status: status,
                            labels: labels,
                            onUpdate: (roomId, next, technicianId) => _update(
                              state,
                              roomId,
                              next,
                              technicianId: technicianId,
                            ),
                            onBlocked: (roomId, label, technicianId) =>
                                _blocked(state, roomId, label, technicianId),
                            onReassign: (roomId, label, current) =>
                                _reassign(state, roomId, label, current),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        if (plan.unassigned.isNotEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            container: true,
            explicitChildNodes: true,
            sortKey: OrdinalSortKey(plan.routes.length.toDouble()),
            child: FocusTraversalGroup(
              child: _Unassigned(
                jobs: plan.unassigned,
                incident: incident,
                names: names,
                labels: labels,
                onAssign: (roomId, label) =>
                    _reassign(state, roomId, label, null, title: 'Assign'),
              ),
            ),
          ),
        ],
        if (actionError case final error?) InlineError(error),
      ],
    );
  }
}

class _StalePrompt extends StatelessWidget {
  const _StalePrompt({required this.reasons, required this.onReplan});

  final List<String> reasons;
  final VoidCallback onReplan;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, Tone.attention);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: toneBorder(cs, Tone.attention), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Icon(Icons.update, color: fg)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Plan is out of date - Replan',
                  style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final r in reasons) Text(r, style: TextStyle(color: fg)),
          Text(
            'The board and run sheets show the old plan until you replan.',
            style: TextStyle(color: fg),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: onReplan,
            icon: const Icon(Icons.route_outlined),
            label: const Text('Replan'),
          ),
        ],
      ),
    );
  }
}

typedef _RoomUpdate = void Function(
  String roomId,
  RoomWorkState next,
  String? technicianId,
);
typedef _RoomBlocked = void Function(
  String roomId,
  String label,
  String? technicianId,
);
typedef _RoomLabelAction = void Function(String roomId, String label);
typedef _RoomReassign = void Function(
  String roomId,
  String label,
  String? currentTechnicianId,
);

class _RouteColumn extends StatelessWidget {
  const _RouteColumn({
    required this.route,
    required this.plannedAt,
    required this.incident,
    required this.names,
    required this.status,
    required this.labels,
    required this.onUpdate,
    required this.onBlocked,
    required this.onReassign,
  });

  final TechnicianRoute route;
  final DateTime plannedAt;
  final Incident incident;
  final PlaceNames names;
  final StatusState? status;
  final Map<String, String> labels;
  final _RoomUpdate onUpdate;
  final _RoomBlocked onBlocked;
  final _RoomReassign onReassign;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final rooms = route.rooms.length;
    final finish = plannedAt.add(
      Duration(seconds: (route.finishMinutes * 60).round()),
    );
    final label = labels[route.technicianId] ?? route.label;
    return OutlinedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(label, level: 3),
          Text(
            route.stops.isEmpty
                ? 'No rooms assigned.'
                : '${PlainText.count(route.stops.length, 'stop')}, '
                      '${PlainText.count(rooms, 'room')}, done about '
                      '${time.clock(finish)}. Walking '
                      '${PlainText.minutes(route.travelMinutes)}.',
          ),
          for (final (i, stop) in route.stops.indexed) ...[
            const SizedBox(height: 8),
            _StopTile(
              key: ValueKey('${stop.buildingId}#$i'),
              index: i,
              stop: stop,
              technicianId: route.technicianId,
              incident: incident,
              names: names,
              status: status,
              labels: labels,
              onUpdate: onUpdate,
              onBlocked: onBlocked,
              onReassign: onReassign,
            ),
          ],
        ],
      ),
    );
  }
}

class _StopTile extends StatefulWidget {
  const _StopTile({
    super.key,
    required this.index,
    required this.stop,
    required this.technicianId,
    required this.incident,
    required this.names,
    required this.status,
    required this.labels,
    required this.onUpdate,
    required this.onBlocked,
    required this.onReassign,
  });

  final int index;
  final PlanStop stop;
  final String technicianId;
  final Incident incident;
  final PlaceNames names;
  final StatusState? status;
  final Map<String, String> labels;
  final _RoomUpdate onUpdate;
  final _RoomBlocked onBlocked;
  final _RoomReassign onReassign;

  @override
  State<_StopTile> createState() => _StopTileState();
}

class _StopTileState extends State<_StopTile> {
  bool _whyOpen = false;

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final time = TimeText.of(context);
    final cs = Theme.of(context).colorScheme;
    final building = widget.names.building(stop.buildingId);
    final how = stop.kept
        ? 'work in progress here'
        : stop.travelMinutes >= 0.5
        ? '${PlainText.minutes(stop.travelMinutes)} walk'
        : 'no walk';
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.index + 1}. $building',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text('ETA ${time.clock(stop.arrival)}, $how.'),
          for (final room in stop.rooms) ...[
            const SizedBox(height: 8),
            _RoomTile(
              room: room,
              technicianId: widget.technicianId,
              incident: widget.incident,
              names: widget.names,
              status: widget.status,
              labels: widget.labels,
              onUpdate: widget.onUpdate,
              onBlocked: widget.onBlocked,
              onReassign: widget.onReassign,
            ),
          ],
          if (stop.reasons.isNotEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              // One node: the button with its expanded state.
              child: MergeSemantics(
                child: Semantics(
                  expanded: _whyOpen,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _whyOpen = !_whyOpen),
                    icon: Icon(
                      _whyOpen ? Icons.expand_less : Icons.expand_more,
                    ),
                    label: Text(
                      'Why this order',
                      semanticsLabel:
                          'Why this order, stop ${widget.index + 1}',
                    ),
                  ),
                ),
              ),
            ),
            if (_whyOpen)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (final r in stop.reasons) Text('- $r')],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _RoomTile extends StatelessWidget {
  const _RoomTile({
    required this.room,
    required this.technicianId,
    required this.incident,
    required this.names,
    required this.status,
    required this.labels,
    required this.onUpdate,
    required this.onBlocked,
    required this.onReassign,
  });

  final PlannedRoom room;
  final String technicianId;
  final Incident incident;
  final PlaceNames names;
  final StatusState? status;
  final Map<String, String> labels;
  final _RoomUpdate onUpdate;
  final _RoomBlocked onBlocked;
  final _RoomReassign onReassign;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final work = incident.roomWork[room.roomId];
    final workState = work?.state ?? RoomWorkState.assigned;
    final label = names.room(room.roomId, fallbackNumber: room.roomNumber);
    final offline = status == null
        ? null
        : roomOfflineText(status!, room.roomId);
    final movedTo = work?.technicianId;
    final reassigned = movedTo != null && movedTo != technicianId;
    final details = [
      'ETA ${time.clock(room.eta)}',
      if (room.addedWhileThere) 'added while there',
      ?offline,
    ];

    // The technician doing the work: whoever the room was given to, or
    // this route's technician. Recording it moves the technician to the
    // building, so a replan starts from there.
    final doer = movedTo ?? technicianId;

    // Every action is always shown, so the buttons do not move under the
    // pointer and the one just used keeps keyboard focus. The one for the
    // room's current state shows a check mark and reads as selected.
    Widget action(
      String text,
      IconData icon,
      RoomWorkState? marks,
      VoidCallback onPressed,
    ) {
      final current = marks != null && marks == workState;
      return MergeSemantics(
        child: Semantics(
          selected: marks == null ? null : current,
          child: OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(current ? Icons.check : icon),
            label: Text(text, semanticsLabel: '$text, $label'),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            StatusChip.priority(room.priority),
            StatusChip.roomWork(workState),
          ],
        ),
        Text('${details.join('. ')}.'),
        if (work?.note case final note? when note.isNotEmpty)
          Text('Note: $note'),
        if (reassigned)
          Text(
            'Reassigned to ${labels[movedTo] ?? 'another technician'}. '
            'Replan to update the routes.',
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            action(
              'In progress',
              Icons.construction,
              RoomWorkState.inProgress,
              () {
                if (workState != RoomWorkState.inProgress) {
                  onUpdate(room.roomId, RoomWorkState.inProgress, doer);
                }
              },
            ),
            action('Done', Icons.task_alt, RoomWorkState.done, () {
              if (workState != RoomWorkState.done) {
                onUpdate(room.roomId, RoomWorkState.done, doer);
              }
            }),
            // Again on a blocked room, it edits the note.
            action(
              'Blocked',
              Icons.block,
              RoomWorkState.blocked,
              () => onBlocked(room.roomId, label, doer),
            ),
            action(
              'Reassign',
              Icons.swap_horiz,
              null,
              () => onReassign(room.roomId, label, doer),
            ),
          ],
        ),
      ],
    );
  }
}

class _Unassigned extends StatelessWidget {
  const _Unassigned({
    required this.jobs,
    required this.incident,
    required this.names,
    required this.labels,
    required this.onAssign,
  });

  final List<UnassignedJob> jobs;
  final Incident incident;
  final PlaceNames names;
  final Map<String, String> labels;
  final _RoomLabelAction onAssign;

  @override
  Widget build(BuildContext context) {
    final sorted = [...jobs]
      ..sort((a, b) {
        final byPriority = a.priority.compareTo(b.priority);
        if (byPriority != 0) return byPriority;
        return a.roomId.compareTo(b.roomId);
      });
    return OutlinedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Heading('Not assigned', level: 3),
          for (final job in sorted) ...[
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final label = names.room(
                  job.roomId,
                  fallbackNumber: job.roomNumber,
                );
                final work = incident.roomWork[job.roomId];
                final assignedTo = work?.state == RoomWorkState.assigned
                    ? work?.technicianId
                    : null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        StatusChip.priority(job.priority),
                      ],
                    ),
                    Text(job.reasonText),
                    if (assignedTo != null)
                      Text(
                        'Assigned to ${labels[assignedTo] ?? 'a technician'}. '
                        'Replan to add it to a route.',
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: () => onAssign(job.roomId, label),
                        icon: const Icon(Icons.person_add_alt),
                        label: Text('Assign', semanticsLabel: 'Assign, $label'),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
