import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/error_panel.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'history_format.dart';

/// One past or open incident: summary, actions, room outcomes, the final
/// plan and the timeline, each under a level 2 heading.
///
/// This view is for the commander and shows technician labels as they were
/// typed. The after-action export numbers them unless asked not to.
class IncidentDetail extends StatelessWidget {
  /// Creates the detail view.
  const IncidentDetail({
    super.key,
    required this.incident,
    required this.config,
    required this.now,
    required this.plan,
    required this.onBack,
    required this.backFocusNode,
    required this.onExport,
    this.onDelete,
    this.onOpenIncidentScreen,
    this.notice,
    this.error,
    this.roomOfDevice,
  });

  /// The incident shown.
  final Incident incident;

  /// The configuration, for room and building names.
  final AppConfig? config;

  /// The moment an open incident's duration runs to.
  final DateTime now;

  /// The incident's last dispatch plan, loading or `null` when none.
  final Future<Plan?> plan;

  /// Goes back to the table.
  final VoidCallback onBack;

  /// Focus for the back button, which takes focus when the detail opens.
  final FocusNode backFocusNode;

  /// Opens the export dialog.
  final VoidCallback onExport;

  /// Asks to delete the incident. Only offered for closed incidents.
  final VoidCallback? onDelete;

  /// Shows the Incident screen, for an incident that is still open.
  final VoidCallback? onOpenIncidentScreen;

  /// The result of the last action, such as "Report saved as ...".
  final String? notice;

  /// What went wrong in the last action, shown next to the buttons.
  final String? error;

  /// The room of an affected device, when still known.
  final String? Function(String deviceId)? roomOfDevice;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final opened = HistoryFormat.dateTime(incident.openedAt, time);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            focusNode: backFocusNode,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to all incidents'),
          ),
        ),
        const SizedBox(height: 8),
        _summary(context, time, opened),
        const SizedBox(height: 16),
        _rooms(context, time),
        const SizedBox(height: 16),
        _plan(context, time),
        const SizedBox(height: 16),
        _timeline(context, time),
      ],
    );
  }

  Widget _summary(BuildContext context, TimeText time, String opened) {
    final cs = Theme.of(context).colorScheme;
    final rooms = HistoryFormat.affectedRooms(
      incident,
      roomOfDevice: roomOfDevice,
    );
    final outcomes = [
      for (final state in RoomWorkState.values)
        if (HistoryFormat.roomsIn(incident, state) case final n when n > 0)
          '$n ${roomWorkSpec(state).label.toLowerCase()}',
    ];
    final closedAt = incident.closedAt;
    return SectionCard(
      title: 'Incident opened $opened',
      children: [
        FactRow(label: 'State', child: _chip(incident)),
        FactRow(label: 'Kind', value: HistoryFormat.kind(incident.kind)),
        FactRow(
          label: 'Opened by',
          value: HistoryFormat.openedBy(incident.trigger),
        ),
        FactRow(label: 'Opened', value: opened),
        FactRow(
          label: 'Closed',
          value: closedAt == null
              ? 'Not yet, still open'
              : HistoryFormat.dateTime(closedAt, time),
        ),
        FactRow(
          label: 'Duration',
          value: HistoryFormat.durationText(incident, now),
        ),
        FactRow(
          label: 'Devices affected',
          value: '${incident.affectedDeviceIds.length}',
        ),
        FactRow(
          label: 'Rooms affected',
          value: outcomes.isEmpty
              ? '${rooms.length}'
              : '${rooms.length} (${outcomes.join(', ')})',
        ),
        FactRow(label: 'Technicians', value: '${incident.technicians.length}'),
        if (incident.patternHints.isNotEmpty)
          FactRow(
            label: 'Patterns noted',
            value: incident.patternHints
                .map((h) => Redaction.redactText(h.text))
                .join('\n'),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: onExport,
              icon: const Icon(Icons.download),
              label: const Text('Export after-action report'),
            ),
            if (!incident.isOpen && onDelete != null)
              OutlinedButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete incident'),
              ),
            if (incident.isOpen && onOpenIncidentScreen != null)
              OutlinedButton.icon(
                onPressed: onOpenIncidentScreen,
                icon: const Icon(Icons.emergency_outlined),
                label: const Text('Go to the Incident screen'),
              ),
          ],
        ),
        if (incident.isOpen) ...[
          const SizedBox(height: 8),
          const Text(
            'This incident is still open. Close it on the Incident screen '
            'before deleting it.',
          ),
        ],
        if (notice case final notice?) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(Icons.check_circle_outline, color: cs.onSurface),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(notice)),
            ],
          ),
        ],
        if (error case final error?) ...[
          const SizedBox(height: 8),
          ErrorPanel(message: error),
        ],
      ],
    );
  }

  static Widget _chip(Incident incident) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: StatusChip.incident(incident.state),
  );

  Widget _rooms(BuildContext context, TimeText time) {
    final work = incident.roomWork.values.toList();
    if (work.isEmpty) {
      return const SectionCard(
        title: 'Room outcomes',
        children: [Text('No room work was recorded.')],
      );
    }
    int byRoom(RoomWork a, RoomWork b) {
      final building = HistoryFormat.buildingOfRoom(
        config,
        a.roomId,
      ).compareTo(HistoryFormat.buildingOfRoom(config, b.roomId));
      if (building != 0) return building;
      return RoomNumber.parse(
        HistoryFormat.roomNumber(config, a.roomId),
      ).compareTo(RoomNumber.parse(HistoryFormat.roomNumber(config, b.roomId)));
    }

    return SectionCard(
      title: 'Room outcomes',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final state in RoomWorkState.values)
              if (HistoryFormat.roomsIn(incident, state) case final n
                  when n > 0)
                StatusChip(
                  label: '$n ${roomWorkSpec(state).label.toLowerCase()}',
                  icon: roomWorkSpec(state).icon,
                  tone: roomWorkSpec(state).tone,
                ),
          ],
        ),
        const SizedBox(height: 8),
        SortableTable<RoomWork>(
          rows: work,
          rowKey: (w) => w.roomId,
          initialSortColumn: 0,
          columns: [
            TableColumnSpec(
              label: 'Building',
              cell: (w) => Text(HistoryFormat.buildingOfRoom(config, w.roomId)),
              compare: byRoom,
            ),
            TableColumnSpec(
              label: 'Room',
              cell: (w) => Text(HistoryFormat.roomNumber(config, w.roomId)),
              compare: (a, b) =>
                  RoomNumber.parse(HistoryFormat.roomNumber(config, a.roomId))
                      .compareTo(
                        RoomNumber.parse(
                          HistoryFormat.roomNumber(config, b.roomId),
                        ),
                      ),
            ),
            TableColumnSpec(
              label: 'Outcome',
              cell: (w) => StatusChip.roomWork(w.state),
              compare: (a, b) => a.state.index.compareTo(b.state.index),
            ),
            TableColumnSpec(
              label: 'Last update',
              cell: (w) => Text(_when(w.updatedAt, time)),
              compare: (a, b) => a.updatedAt.compareTo(b.updatedAt),
            ),
            TableColumnSpec(
              label: 'Note',
              cell: (w) => ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  w.note == null ? '' : Redaction.redactText(w.note!),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _plan(BuildContext context, TimeText time) {
    return SectionCard(
      title: 'Final plan',
      children: [
        FutureBuilder<Plan?>(
          future: plan,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Text('Loading the plan...');
            }
            if (snapshot.hasError) {
              return const Text('The plan could not be loaded.');
            }
            final p = snapshot.data;
            if (p == null) {
              return const Text('No dispatch plan was made.');
            }
            return _planSummary(p, time);
          },
        ),
      ],
    );
  }

  Widget _planSummary(Plan plan, TimeText time) {
    final planned = plan.routes.fold(0, (sum, r) => sum + r.rooms.length);
    final routes = [for (final (i, route) in plan.routes.indexed) (i, route)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FactRow(label: 'Made', value: _when(plan.createdAt, time)),
        FactRow(label: 'Technicians', value: '${plan.routes.length}'),
        FactRow(label: 'Rooms planned', value: '$planned'),
        FactRow(
          label: 'Not assigned',
          value: plan.unassigned.isEmpty
              ? '0'
              : '${plan.unassigned.length}: ${plan.unassigned.map((j) => '${HistoryFormat.buildingCode(config, j.buildingId)} ${j.roomNumber}').join(', ')}',
        ),
        if (routes.isNotEmpty) ...[
          const SizedBox(height: 8),
          SortableTable<(int, TechnicianRoute)>(
            rows: routes,
            rowKey: (r) => r.$2.technicianId,
            initialSortColumn: 0,
            columns: [
              TableColumnSpec(
                label: 'Technician',
                cell: (r) =>
                    Text(PlainText.clean(r.$2.label, singleLine: true)),
                compare: (a, b) => a.$1.compareTo(b.$1),
              ),
              TableColumnSpec(
                label: 'Rooms',
                numeric: true,
                cell: (r) => Text('${r.$2.rooms.length}'),
                compare: (a, b) =>
                    a.$2.rooms.length.compareTo(b.$2.rooms.length),
              ),
              TableColumnSpec(
                label: 'Buildings in order',
                cell: (r) => ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    r.$2.stops.isEmpty
                        ? 'None'
                        : r.$2.stops
                              .map(
                                (s) => HistoryFormat.buildingCode(
                                  config,
                                  s.buildingId,
                                ),
                              )
                              .join(', '),
                  ),
                ),
              ),
              TableColumnSpec(
                label: 'Planned finish',
                cell: (r) => Text(
                  '${PlainText.minutes(r.$2.finishMinutes)} after the plan',
                ),
                compare: (a, b) =>
                    a.$2.finishMinutes.compareTo(b.$2.finishMinutes),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _timeline(BuildContext context, TimeText time) {
    if (incident.timeline.isEmpty) {
      return const SectionCard(
        title: 'Timeline',
        children: [Text('No timeline entries.')],
      );
    }
    final entries = [for (final (i, e) in incident.timeline.indexed) (i, e)];
    int byTime((int, TimelineEntry) a, (int, TimelineEntry) b) {
      final t = a.$2.at.compareTo(b.$2.at);
      return t != 0 ? t : a.$1.compareTo(b.$1);
    }

    return SectionCard(
      title: 'Timeline',
      children: [
        SortableTable<(int, TimelineEntry)>(
          rows: entries,
          rowKey: (e) => e.$1,
          initialSortColumn: 0,
          columns: [
            TableColumnSpec(
              label: 'Time',
              cell: (e) => Text(_when(e.$2.at, time)),
              compare: byTime,
            ),
            TableColumnSpec(
              label: 'Kind',
              cell: (e) => Text(HistoryFormat.timelineKind(e.$2.kind)),
              compare: (a, b) =>
                  HistoryFormat.timelineKind(a.$2.kind)
                      .compareTo(HistoryFormat.timelineKind(b.$2.kind)),
            ),
            TableColumnSpec(
              label: 'Event',
              cell: (e) => ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(Redaction.redactText(e.$2.text)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// A clock time on the day the incident opened; a date and time on
  /// other days.
  String _when(DateTime at, TimeText time) {
    final a = at.toLocal();
    final o = incident.openedAt.toLocal();
    final sameDay = a.year == o.year && a.month == o.month && a.day == o.day;
    return sameDay ? time.clock(at) : HistoryFormat.dateTime(at, time);
  }
}
