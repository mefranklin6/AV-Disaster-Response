import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/announcer.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/heading.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'rooms_controls.dart';
import 'rooms_model.dart';

/// Which device states the rooms list shows.
enum RoomStateFilter {
  /// Every room.
  any('Any state'),

  /// Rooms with a device offline.
  offline('Some devices offline'),

  /// Rooms with a device degraded or with sources that disagree.
  attention('Some devices degraded or disputed'),

  /// Rooms with a device in Unknown.
  unknown('Some devices unknown'),

  /// Rooms whose devices are all online.
  allOnline('All devices online'),

  /// Rooms with no devices.
  noDevices('No devices');

  const RoomStateFilter(this.label);

  /// The words in the filter.
  final String label;

  /// Whether [c] passes.
  bool accepts(StateCounts c) => switch (this) {
    any => true,
    offline => c.offline > 0,
    attention => c.degraded + c.conflict > 0,
    unknown => c.unknown > 0,
    allOnline => c.total > 0 && c.online == c.total,
    noDevices => c.total == 0,
  };
}

/// The filters of the rooms list. A priority of 0 means any, 1 to 5 a
/// level, and 6 unknown.
@immutable
class RoomFilter {
  /// Creates filters.
  const RoomFilter({
    this.buildingId,
    this.state = RoomStateFilter.any,
    this.priority = 0,
    this.query = '',
  });

  /// The building, or null for all.
  final String? buildingId;

  /// The state filter.
  final RoomStateFilter state;

  /// The priority filter.
  final int priority;

  /// The search text.
  final String query;

  /// Whether any filter is set.
  bool get isActive =>
      buildingId != null ||
      state != RoomStateFilter.any ||
      priority != 0 ||
      query.trim().isNotEmpty;

  /// A copy with changes. [clearBuilding] selects all buildings.
  RoomFilter copyWith({
    String? buildingId,
    bool clearBuilding = false,
    RoomStateFilter? state,
    int? priority,
    String? query,
  }) => RoomFilter(
    buildingId: clearBuilding ? null : buildingId ?? this.buildingId,
    state: state ?? this.state,
    priority: priority ?? this.priority,
    query: query ?? this.query,
  );

  /// Whether [row] passes, with [index] for building names.
  bool accepts(RoomRow row, RoomsIndex index) {
    if (buildingId != null && row.room.buildingId != buildingId) return false;
    if (!state.accepts(row.counts)) return false;
    if (priority != 0) {
      final level = row.priority.priority.level ?? 6;
      if (level != priority) return false;
    }
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final b = index.buildings[row.room.buildingId];
    final text = [
      row.label,
      row.room.number,
      row.room.displayName,
      ...row.room.aliases,
      b?.name,
      b?.acronym,
    ];
    return q.split(RegExp(r'\s+')).every((term) => matchesQuery(term, text));
  }
}

/// The rooms list: filters, a count and a sortable table.
class RoomsMaster extends StatelessWidget {
  /// Creates the list.
  const RoomsMaster({
    super.key,
    required this.index,
    required this.filter,
    required this.searchController,
    required this.onFilterChanged,
    required this.onOpen,
    required this.focusNodeFor,
    this.selectedRoomId,
  });

  /// The data.
  final RoomsIndex index;

  /// The filters in use.
  final RoomFilter filter;

  /// The search text.
  final TextEditingController searchController;

  /// Called with new filters.
  final ValueChanged<RoomFilter> onFilterChanged;

  /// Opens a room's detail.
  final ValueChanged<String> onOpen;

  /// The focus node of a room's open button, so focus can return to it.
  final FocusNode Function(String roomId) focusNodeFor;

  /// The room whose detail is open.
  final String? selectedRoomId;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final all = index.roomRows();
    final rows = [
      for (final r in all)
        if (filter.accepts(r, index)) r,
    ];
    final buildings = [...index.config.buildings]
      ..sort(
        (a, b) => index
            .buildingLabel(a.id)
            .toLowerCase()
            .compareTo(index.buildingLabel(b.id).toLowerCase()),
      );
    void announce(RoomFilter next) {
      onFilterChanged(next);
      final count = [
        for (final r in all)
          if (next.accepts(r, index)) r,
      ].length;
      Announcer.announceNow(context, '${plural(count, 'room')} shown');
    }

    return ListView(
      // Keeps the scroll position across tab changes and while a detail
      // replaces the list in the single-pane layout.
      key: const PageStorageKey<String>('rooms list'),
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SearchField(
              label: 'Search rooms',
              hint: 'Building, number, name or alias',
              controller: searchController,
              onChanged: (q) => onFilterChanged(filter.copyWith(query: q)),
            ),
            FilterDropdown<String>(
              label: 'Building',
              value: filter.buildingId ?? '',
              options: [
                ('', 'All buildings'),
                for (final b in buildings)
                  (b.id, '${index.buildingLabel(b.id)} (${b.name})'),
              ],
              onChanged: (v) => announce(
                v.isEmpty
                    ? filter.copyWith(clearBuilding: true)
                    : filter.copyWith(buildingId: v),
              ),
            ),
            FilterDropdown<RoomStateFilter>(
              label: 'Device state',
              value: filter.state,
              width: 260,
              options: [for (final s in RoomStateFilter.values) (s, s.label)],
              onChanged: (v) => announce(filter.copyWith(state: v)),
            ),
            FilterDropdown<int>(
              label: 'Priority',
              value: filter.priority,
              width: 180,
              options: [
                (0, 'Any priority'),
                for (var p = 1; p <= 5; p++) (p, 'P$p'),
                (6, 'Unknown'),
              ],
              onChanged: (v) => announce(filter.copyWith(priority: v)),
            ),
            if (filter.isActive)
              TextButton.icon(
                onPressed: () {
                  searchController.clear();
                  announce(const RoomFilter());
                },
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Clear filters'),
              ),
          ],
        ),
        if (index.savedScheduleNote(time) case final note?) ...[
          const SizedBox(height: 12),
          _Note(icon: Icons.history, text: note),
        ],
        const SizedBox(height: 12),
        Text(
          rows.length == all.length
              ? plural(all.length, 'room')
              : '${rows.length} of ${plural(all.length, 'room')} shown',
        ),
        const SizedBox(height: 8),
        if (all.isEmpty)
          const EmptyState(
            icon: Icons.meeting_room_outlined,
            title: 'No rooms yet',
            text:
                'Rooms come from the setup wizard, a configuration import or '
                'the room proposals in the review queue.',
          )
        else if (rows.isEmpty)
          const EmptyState(
            icon: Icons.filter_alt_outlined,
            text: 'No rooms match these filters.',
          )
        else
          SortableTable<RoomRow>(
            rows: rows,
            initialSortColumn: 0,
            rowKey: (r) => r.room.id,
            columns: [
              TableColumnSpec(
                label: 'Building',
                cell: (r) => Text(r.buildingLabel),
                compare: RoomsIndex.compareRooms,
              ),
              TableColumnSpec(
                label: 'Room',
                cell: (r) => RowOpenButton(
                  label: index.roomLabel(r.room.id, withName: true),
                  selected: r.room.id == selectedRoomId,
                  focusNode: focusNodeFor(r.room.id),
                  onPressed: () => onOpen(r.room.id),
                ),
                compare: (a, b) {
                  final n = a.room.roomNumber.compareTo(b.room.roomNumber);
                  return n != 0 ? n : RoomsIndex.compareRooms(a, b);
                },
              ),
              TableColumnSpec(
                label: 'Devices',
                cell: (r) => StatusChip.spec(roomStateSpec(r.counts)),
                compare: (a, b) => compareRoomStates(a.counts, b.counts),
              ),
              TableColumnSpec(
                label: 'Priority',
                cell: (r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatusChip.priority(r.priority.priority),
                      Text(priorityHeadline(r.priority, time)),
                    ],
                  ),
                ),
                compare: (a, b) {
                  final p = a.priority.priority.compareTo(b.priority.priority);
                  return p != 0 ? p : RoomsIndex.compareRooms(a, b);
                },
              ),
              TableColumnSpec(
                label: 'Switched PDU',
                cell: (r) => Text(r.room.hasSwitchedPdu ? 'Yes' : 'No'),
                compare: (a, b) =>
                    _bool(b.room.hasSwitchedPdu)
                        .compareTo(_bool(a.room.hasSwitchedPdu)),
              ),
              TableColumnSpec(
                label: 'Critical device',
                cell: (r) => Text(r.hasCritical ? 'Yes' : 'No'),
                compare: (a, b) =>
                    _bool(b.hasCritical).compareTo(_bool(a.hasCritical)),
              ),
            ],
          ),
      ],
    );
  }

  static int _bool(bool v) => v ? 1 : 0;
}

/// A row's "open" button, labelled with the row's name. Shared by the
/// rooms and devices tables.
class RowOpenButton extends StatelessWidget {
  /// Creates the button.
  const RowOpenButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.focusNode,
    this.selected = false,
  });

  /// The row's name; the button reads "Open" and the name.
  final String label;

  /// Opens the row.
  final VoidCallback onPressed;

  /// Lets the screen return focus here.
  final FocusNode focusNode;

  /// Whether the row's detail is open.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: TextButton(
        focusNode: focusNode,
        onPressed: onPressed,
        child: Text(
          label,
          semanticsLabel: 'Open $label',
          style: selected
              ? const TextStyle(
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.underline,
                )
              : null,
        ),
      ),
    );
  }
}

/// One room's devices, priority, today's schedule and settings.
class RoomDetail extends StatelessWidget {
  /// Creates the detail.
  const RoomDetail({
    super.key,
    required this.index,
    required this.roomId,
    required this.onEdit,
    required this.onShowDevice,
  });

  /// The data.
  final RoomsIndex index;

  /// The room shown.
  final String roomId;

  /// Opens the edit dialog.
  final VoidCallback onEdit;

  /// Shows a device on the Devices tab.
  final ValueChanged<String> onShowDevice;

  @override
  Widget build(BuildContext context) {
    final room = index.rooms[roomId];
    if (room == null) {
      return const EmptyState(
        icon: Icons.meeting_room_outlined,
        text: 'This room is no longer in the configuration.',
      );
    }
    final time = TimeText.of(context);
    final row = index.roomRow(room);
    final building = index.buildings[room.buildingId];
    final devices = [...?index.devicesByRoom[room.id]]
      ..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    final entries = index.schedule.entriesFor(room.id);
    final pinned = room.pinnedPriority;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Heading(index.roomLabel(room.id, withName: true), level: 2),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip.spec(roomStateSpec(row.counts)),
            StatusChip.priority(row.priority.priority),
            OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit room'),
            ),
          ],
        ),
        if (room.hasSwitchedPdu) ...[
          const SizedBox(height: 12),
          const _Note(
            icon: Icons.power_outlined,
            text:
                "This room has a switched PDU. Reboot outlets from the PDU's "
                'own interface. This app does not switch outlets.',
          ),
        ],
        const SizedBox(height: 16),
        const Heading('Priority', level: 3),
        for (final fact in priorityFacts(row.priority, time))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(fact),
          ),
        const SizedBox(height: 16),
        Heading('Devices (${devices.length})', level: 3),
        if (devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No devices are matched to this room.'),
          ),
        for (final d in devices)
          _RoomDevice(index: index, device: d, onShow: onShowDevice),
        const SizedBox(height: 16),
        const Heading("Today's schedule", level: 3),
        if (index.savedScheduleNote(time) case final note?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _Note(icon: Icons.history, text: note),
          ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              index.schedule.scheduleAvailable
                  ? 'No bookings today.'
                  : 'No schedule source was read, so bookings are not known.',
            ),
          )
        else
          SortableTable<ScheduleEntry>(
            rows: entries,
            initialSortColumn: 0,
            columns: [
              TableColumnSpec(
                label: 'Start',
                cell: (e) => Text(time.clock(e.start)),
                compare: (a, b) => a.start.compareTo(b.start),
              ),
              TableColumnSpec(
                label: 'End',
                cell: (e) => Text(time.clock(e.end)),
                compare: (a, b) => a.end.compareTo(b.end),
              ),
              TableColumnSpec(
                label: 'Event type',
                cell: (e) => Text(e.eventType ?? 'Not given'),
              ),
              TableColumnSpec(
                label: 'Headcount',
                numeric: true,
                cell: (e) => Text(e.headcount?.toString() ?? 'Not given'),
              ),
            ],
          ),
        const SizedBox(height: 16),
        const Heading('Room settings', level: 3),
        FactRow(label: 'Building', value: building?.name ?? room.buildingId),
        FactRow(label: 'Room number', value: room.number),
        FactRow(label: 'Display name', value: room.displayName ?? 'None'),
        FactRow(
          label: 'Aliases',
          value: room.aliases.isEmpty ? 'None' : room.aliases.join(', '),
        ),
        FactRow(label: 'Weight', value: _weight(room.weight)),
        FactRow(
          label: 'Pinned priority',
          value: pinned == null ? 'Not pinned' : 'P$pinned',
        ),
        FactRow(
          label: 'Switched PDU',
          value: room.hasSwitchedPdu ? 'Yes' : 'No',
        ),
        FactRow(label: 'Notes', value: room.notes ?? 'None'),
      ],
    );
  }

  static String _weight(double w) =>
      w == w.roundToDouble() ? w.toStringAsFixed(1) : '$w';
}

class _RoomDevice extends StatelessWidget {
  const _RoomDevice({
    required this.index,
    required this.device,
    required this.onShow,
  });

  final RoomsIndex index;
  final Device device;
  final ValueChanged<String> onShow;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final status = index.status.statuses[device.id];
    final readings = status?.perSource ?? const <String, Observation>{};
    final type = RoomsIndex.typeOf(device);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  device.displayName,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                StatusChip.device(index.status.stateOf(device.id)),
                if (device.critical)
                  const StatusChip(
                    label: 'Critical',
                    icon: Icons.priority_high,
                    tone: Tone.info,
                  ),
              ],
            ),
            if (type != null) Text('Type: $type'),
            for (final MapEntry(key: sourceId, value: o) in readings.entries)
              Text(
                '${index.sourceLabel(sourceId)}: '
                '${observedStateLabel(o.state)}, read at '
                '${readingTime(o.observedAt, time, index.status.lastUpdated)}'
                '${o.detail == null ? '' : '. ${o.detail}'}',
              ),
            if (readings.isEmpty) const Text('No source has a reading yet.'),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => onShow(device.id),
                child: Text(
                  'Show in Devices',
                  semanticsLabel: 'Show ${device.displayName} in Devices',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        border: Border.all(color: cs.outline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, color: cs.onSurface)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: TextStyle(color: cs.onSurface)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a room's display name, aliases, weight, pinned priority,
/// switched PDU and notes, and saves them through [onSave]. [onSave]
/// returns the problems that stopped the save (empty on success).
Future<void> showEditRoomDialog(
  BuildContext context, {
  required Room room,
  required String title,
  required Future<List<ValidationIssue>> Function(Room updated) onSave,
}) => showDialog<void>(
  context: context,
  builder: (context) =>
      EditRoomDialog(room: room, title: title, onSave: onSave),
);

/// The dialog behind [showEditRoomDialog]. Focus starts in the first
/// field; Escape cancels.
class EditRoomDialog extends StatefulWidget {
  /// Creates the dialog.
  const EditRoomDialog({
    super.key,
    required this.room,
    required this.title,
    required this.onSave,
  });

  /// The room as it is.
  final Room room;

  /// "Edit SCI 101".
  final String title;

  /// Saves the edited room; returns the problems, empty on success.
  final Future<List<ValidationIssue>> Function(Room updated) onSave;

  @override
  State<EditRoomDialog> createState() => _EditRoomDialogState();
}

class _EditRoomDialogState extends State<EditRoomDialog> {
  late final _name = TextEditingController(text: widget.room.displayName);
  late final _aliases = TextEditingController(
    text: widget.room.aliases.join(', '),
  );
  late final _weight = TextEditingController(
    text: RoomDetail._weight(widget.room.weight),
  );
  late final _notes = TextEditingController(text: widget.room.notes);
  late int _pinned = widget.room.pinnedPriority ?? 0;
  late bool _pdu = widget.room.hasSwitchedPdu;
  String? _weightError;
  String? _pinnedError;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _aliases.dispose();
    _weight.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final weight = double.tryParse(_weight.text.trim());
    setState(() {
      _weightError = weight == null || !weight.isFinite || weight <= 0
          ? 'Enter a number more than zero, such as 1 or 1.5.'
          : null;
      _pinnedError = null;
      _error = null;
    });
    if (_weightError != null) return;
    final name = _name.text.trim();
    final notes = _notes.text.trim();
    final aliases = {
      for (final a in _aliases.text.split(','))
        if (a.trim().isNotEmpty) a.trim(),
    }.toList();
    final updated = widget.room.copyWith(
      displayName: name.isEmpty ? null : name,
      clearDisplayName: name.isEmpty,
      aliases: aliases,
      weight: weight,
      pinnedPriority: _pinned == 0 ? null : _pinned,
      clearPinnedPriority: _pinned == 0,
      hasSwitchedPdu: _pdu,
      notes: notes.isEmpty ? null : notes,
      clearNotes: notes.isEmpty,
    );
    setState(() => _saving = true);
    List<ValidationIssue> issues;
    try {
      issues = await widget.onSave(updated);
    } on Object {
      issues = const [ValidationIssue('', 'The room could not be saved.')];
    }
    if (!mounted) return;
    if (issues.isEmpty) {
      Announcer.announceNow(context, 'Room saved');
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      final other = <String>[];
      for (final i in issues) {
        if (i.path.endsWith('.weight')) {
          _weightError = i.message;
        } else if (i.path.endsWith('.pinnedPriority')) {
          _pinnedError = i.message;
        } else {
          other.add(i.message);
        }
      }
      _error = other.isEmpty
          ? null
          : 'The room was not saved. ${other.join(' ')}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return AlertDialog(
      title: Semantics(header: true, child: Text(widget.title)),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Display name',
                helperText: 'Optional, such as Lecture Hall A.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _aliases,
              decoration: const InputDecoration(
                labelText: 'Aliases',
                helperText:
                    'Other spellings sources use for this room. Separate '
                    'them with commas.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Weight',
                helperText:
                    '1 is normal. Use more for large halls or testing rooms.',
                errorText: _weightError,
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _pinned,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Pinned priority',
                helperText: 'Overrides the schedule until unpinned.',
                errorText: _pinnedError,
              ),
              items: [
                const DropdownMenuItem(value: 0, child: Text('Not pinned')),
                for (var p = 1; p <= 5; p++)
                  DropdownMenuItem(value: p, child: Text('P$p')),
              ],
              onChanged: (v) => setState(() => _pinned = v ?? 0),
            ),
            const SizedBox(height: 8),
            LabeledCheckbox(
              label: 'Has a switched PDU',
              value: _pdu,
              onChanged: (v) => setState(() => _pdu = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Notes',
                helperText: 'For technicians. Do not include personal names.',
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              ResultText(error, isError: true),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving' : 'Save room'),
        ),
      ],
    );
  }
}
