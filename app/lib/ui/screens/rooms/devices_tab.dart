import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/heading.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'room_picker.dart';
import 'rooms_controls.dart';
import 'rooms_model.dart';
import 'rooms_tab.dart';

/// The building filter value for devices with no building.
const String noBuilding = '\u0000none';

/// The filters of the devices list.
@immutable
class DeviceFilter {
  /// Creates filters.
  const DeviceFilter({
    this.state,
    this.sourceId,
    this.buildingId,
    this.unassignedOnly = false,
    this.showRetired = false,
    this.query = '',
  });

  /// The fused state, or null for any.
  final DeviceState? state;

  /// The source, or null for any.
  final String? sourceId;

  /// The building, [noBuilding], or null for any.
  final String? buildingId;

  /// Whether only devices with no room are shown.
  final bool unassignedOnly;

  /// Whether retired devices are shown.
  final bool showRetired;

  /// The search text.
  final String query;

  /// Whether any filter is set.
  bool get isActive =>
      state != null ||
      sourceId != null ||
      buildingId != null ||
      unassignedOnly ||
      showRetired ||
      query.trim().isNotEmpty;

  /// A copy with changes. The `clear` flags select "any".
  DeviceFilter copyWith({
    DeviceState? state,
    bool clearState = false,
    String? sourceId,
    bool clearSource = false,
    String? buildingId,
    bool clearBuilding = false,
    bool? unassignedOnly,
    bool? showRetired,
    String? query,
  }) => DeviceFilter(
    state: clearState ? null : state ?? this.state,
    sourceId: clearSource ? null : sourceId ?? this.sourceId,
    buildingId: clearBuilding ? null : buildingId ?? this.buildingId,
    unassignedOnly: unassignedOnly ?? this.unassignedOnly,
    showRetired: showRetired ?? this.showRetired,
    query: query ?? this.query,
  );

  /// Whether [d] passes.
  bool accepts(Device d, RoomsIndex index) {
    if (d.retired && !showRetired) return false;
    if (state != null && index.status.stateOf(d.id) != state) return false;
    if (sourceId != null && !d.sourceIds.contains(sourceId)) return false;
    final b = buildingId;
    if (b != null &&
        (b == noBuilding ? d.buildingId != null : d.buildingId != b)) {
      return false;
    }
    if (unassignedOnly && d.roomId != null) return false;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final text = [
      d.displayName,
      index.placeOf(d),
      RoomsIndex.typeOf(d),
      ...d.ips,
      ...d.macs,
      for (final i in d.identities) ...[i.name, i.hostname, i.mac, i.ip],
    ];
    return q.split(RegExp(r'\s+')).every((t) => matchesQuery(t, text));
  }
}

/// The devices list: filters, a count and a sortable table.
class DevicesMaster extends StatelessWidget {
  /// Creates the list.
  const DevicesMaster({
    super.key,
    required this.index,
    required this.filter,
    required this.searchController,
    required this.onFilterChanged,
    required this.onOpen,
    required this.focusNodeFor,
    this.selectedDeviceId,
  });

  /// The data.
  final RoomsIndex index;

  /// The filters in use.
  final DeviceFilter filter;

  /// The search text.
  final TextEditingController searchController;

  /// Called with new filters.
  final ValueChanged<DeviceFilter> onFilterChanged;

  /// Opens a device's detail.
  final ValueChanged<String> onOpen;

  /// The focus node of a device's open button.
  final FocusNode Function(String deviceId) focusNodeFor;

  /// The device whose detail is open.
  final String? selectedDeviceId;

  @override
  Widget build(BuildContext context) {
    final all = index.status.devices;
    final rows = [
      for (final d in all)
        if (filter.accepts(d, index)) d,
    ];
    final tracked = all.where((d) => !d.retired).length;
    final sources =
        {
          for (final d in all) ...d.sourceIds,
          for (final s in index.config.sources)
            if (s.kind.providesDevices) s.id,
        }.toList()..sort(
          (a, b) => index
              .sourceLabel(a)
              .toLowerCase()
              .compareTo(index.sourceLabel(b).toLowerCase()),
        );
    final buildings = [...index.config.buildings]
      ..sort(
        (a, b) => index
            .buildingLabel(a.id)
            .toLowerCase()
            .compareTo(index.buildingLabel(b.id).toLowerCase()),
      );
    void announce(DeviceFilter next) {
      onFilterChanged(next);
      final count = all.where((d) => next.accepts(d, index)).length;
      Announcer.announceNow(context, '${plural(count, 'device')} shown');
    }

    String or(String? v) => v == null || v.isEmpty ? 'Not known' : v;
    return ListView(
      key: const PageStorageKey<String>('devices list'),
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SearchField(
              label: 'Search devices',
              hint: 'Name, room, IP, MAC or hostname',
              controller: searchController,
              onChanged: (q) => onFilterChanged(filter.copyWith(query: q)),
            ),
            FilterDropdown<String>(
              label: 'State',
              value: filter.state?.name ?? '',
              width: 200,
              options: [
                ('', 'Any state'),
                for (final s in DeviceState.values)
                  (s.name, deviceStateSpec(s).label),
              ],
              onChanged: (v) => announce(
                v.isEmpty
                    ? filter.copyWith(clearState: true)
                    : filter.copyWith(state: DeviceState.values.byName(v)),
              ),
            ),
            FilterDropdown<String>(
              label: 'Source',
              value: filter.sourceId ?? '',
              options: [
                ('', 'Any source'),
                for (final s in sources) (s, index.sourceLabel(s)),
              ],
              onChanged: (v) => announce(
                v.isEmpty
                    ? filter.copyWith(clearSource: true)
                    : filter.copyWith(sourceId: v),
              ),
            ),
            FilterDropdown<String>(
              label: 'Building',
              value: filter.buildingId ?? '',
              options: [
                ('', 'All buildings'),
                (noBuilding, 'No building'),
                for (final b in buildings)
                  (b.id, '${index.buildingLabel(b.id)} (${b.name})'),
              ],
              onChanged: (v) => announce(
                v.isEmpty
                    ? filter.copyWith(clearBuilding: true)
                    : filter.copyWith(buildingId: v),
              ),
            ),
            LabeledCheckbox(
              label: 'No room only',
              value: filter.unassignedOnly,
              onChanged: (v) => announce(filter.copyWith(unassignedOnly: v)),
            ),
            LabeledCheckbox(
              label: 'Show retired',
              value: filter.showRetired,
              onChanged: (v) => announce(filter.copyWith(showRetired: v)),
            ),
            if (filter.isActive)
              TextButton.icon(
                onPressed: () {
                  searchController.clear();
                  announce(const DeviceFilter());
                },
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Clear filters'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '${rows.length} of ${plural(tracked, 'tracked device')} shown'
          '${all.length > tracked ? ', ${all.length - tracked} retired' : ''}',
        ),
        const SizedBox(height: 8),
        if (all.isEmpty)
          const EmptyState(
            icon: Icons.devices_other,
            title: 'No devices yet',
            text:
                'Devices appear here after the first poll of a device '
                'source.',
          )
        else if (rows.isEmpty)
          const EmptyState(
            icon: Icons.filter_alt_outlined,
            text: 'No devices match these filters.',
          )
        else
          SortableTable<Device>(
            rows: rows,
            initialSortColumn: 0,
            rowKey: (d) => d.id,
            columns: [
              TableColumnSpec(
                label: 'Name',
                cell: (d) => RowOpenButton(
                  label: d.displayName,
                  selected: d.id == selectedDeviceId,
                  focusNode: focusNodeFor(d.id),
                  onPressed: () => onOpen(d.id),
                ),
                compare: (a, b) => a.displayName.toLowerCase().compareTo(
                  b.displayName.toLowerCase(),
                ),
              ),
              TableColumnSpec(
                label: 'Type',
                cell: (d) => Text(or(RoomsIndex.typeOf(d))),
                compare: (a, b) => (RoomsIndex.typeOf(a) ?? '~')
                    .toLowerCase()
                    .compareTo((RoomsIndex.typeOf(b) ?? '~').toLowerCase()),
              ),
              TableColumnSpec(
                label: 'Room',
                cell: (d) => Text(index.placeOf(d)),
                compare: (a, b) => _comparePlace(index, a, b),
              ),
              TableColumnSpec(
                label: 'State',
                cell: (d) => Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    StatusChip.device(index.status.stateOf(d.id)),
                    if (d.retired)
                      const StatusChip(
                        label: 'Retired',
                        icon: Icons.archive_outlined,
                        tone: Tone.neutral,
                      ),
                  ],
                ),
                compare: (a, b) => index.status
                    .stateOf(a.id)
                    .index
                    .compareTo(index.status.stateOf(b.id).index),
              ),
              TableColumnSpec(
                label: 'Sources',
                cell: (d) => Text(
                  (d.sourceIds.map(index.sourceLabel).toList()..sort()).join(
                    ', ',
                  ),
                ),
                compare: (a, b) =>
                    a.sourceIds.length.compareTo(b.sourceIds.length),
              ),
              TableColumnSpec(
                label: 'IP address',
                cell: (d) => Text(or((d.ips.toList()..sort()).join(', '))),
                compare: (a, b) => _ipKey(a).compareTo(_ipKey(b)),
              ),
              TableColumnSpec(
                label: 'MAC address',
                cell: (d) => Text(or((d.macs.toList()..sort()).join(', '))),
                compare: (a, b) => (a.macs.firstOrNull ?? '~').compareTo(
                  b.macs.firstOrNull ?? '~',
                ),
              ),
              TableColumnSpec(
                label: 'MAC vendor',
                cell: (d) => Text(or(index.vendorOf(d))),
                compare: (a, b) => (index.vendorOf(a) ?? '~')
                    .toLowerCase()
                    .compareTo((index.vendorOf(b) ?? '~').toLowerCase()),
              ),
            ],
          ),
      ],
    );
  }

  static int _comparePlace(RoomsIndex index, Device a, Device b) {
    final ra = a.roomId == null ? null : index.rooms[a.roomId];
    final rb = b.roomId == null ? null : index.rooms[b.roomId];
    if (ra != null && rb != null) {
      return RoomsIndex.compareRooms(index.roomRow(ra), index.roomRow(rb));
    }
    if (ra != null || rb != null) return ra != null ? -1 : 1;
    return index.placeOf(a).compareTo(index.placeOf(b));
  }

  /// Sorts IPv4 addresses numerically; devices without one go last.
  static String _ipKey(Device d) {
    final ip = (d.ips.toList()..sort()).firstOrNull;
    if (ip == null) return '~';
    return ip.split('.').map((p) => p.padLeft(3, '0')).join('.');
  }
}

/// One device: its merged identities with each source's reading, its
/// place and its flags.
class DeviceDetail extends StatefulWidget {
  /// Creates the detail.
  const DeviceDetail({
    super.key,
    required this.index,
    required this.deviceId,
    required this.onShowRoom,
    this.headingFocusNode,
  });

  /// The data.
  final RoomsIndex index;

  /// The device shown.
  final String deviceId;

  /// Lets the screen move focus to the device's name.
  final FocusNode? headingFocusNode;

  /// Shows a room on the Rooms tab.
  final ValueChanged<String> onShowRoom;

  @override
  State<DeviceDetail> createState() => _DeviceDetailState();
}

class _DeviceDetailState extends State<DeviceDetail> {
  String? _message;
  bool _messageIsError = false;
  bool _busy = false;
  final FocusNode _assignFocus = FocusNode(debugLabel: 'assign room');

  @override
  void dispose() {
    _assignFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DeviceDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deviceId != widget.deviceId) _message = null;
  }

  /// Runs one action. The buttons stay enabled while it runs (disabling
  /// the focused one would drop keyboard focus); presses are ignored
  /// instead.
  Future<void> _run(String done, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _message = done;
        _messageIsError = false;
      });
      Announcer.announceNow(context, done);
    } on Object catch (e) {
      if (!mounted) return;
      final text = actionErrorText(e);
      setState(() {
        _message = text;
        _messageIsError = true;
      });
      Announcer.announceNow(context, text);
    } finally {
      if (mounted) setState(() => _busy = false);
      // "Clear manual assignment" turns itself off once it has worked.
      keepFocusAfterChange(this, _assignFocus);
    }
  }

  Future<void> _assign(Device device) async {
    if (_busy) return;
    final choice = await showRoomPicker(
      context,
      index: widget.index,
      title: 'Assign ${device.displayName} to a room',
      allowBuildingOnly: true,
    );
    if (choice == null || !mounted) return;
    final place = choice.roomId == null
        ? '${widget.index.buildingLabel(choice.buildingId)}, building only'
        : widget.index.roomLabel(choice.roomId!);
    await _run(
      'Assigned to $place.',
      () => widget.index.status.assignRoom(
        device,
        buildingId: choice.buildingId,
        roomId: choice.roomId,
      ),
    );
  }

  Future<void> _retire(Device device) async {
    if (_busy) return;
    if (!device.retired) {
      final ok = await showConfirmDialog(
        context,
        title: 'Retire ${device.displayName}?',
        message:
            'A retired device is not counted, tracked or alerted on. You can '
            'restore it from this page with "Show retired" on.',
        confirmLabel: 'Retire device',
      );
      if (!ok || !mounted) return;
    }
    await _run(
      device.retired ? 'Device restored.' : 'Device retired.',
      () => widget.index.status.setRetired(device.id, !device.retired),
    );
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    final device = index.status.deviceById(widget.deviceId);
    if (device == null) {
      return const EmptyState(
        icon: Icons.devices_other,
        text: 'This device is no longer reported by any source.',
      );
    }
    final time = TimeText.of(context);
    final fused = index.status.statuses[device.id];
    final state = index.status.stateOf(device.id);
    final room = device.roomId;
    final message = _message;
    final identities = [...device.identities]
      ..sort(
        (a, b) => index
            .sourceLabel(a.sourceId)
            .toLowerCase()
            .compareTo(index.sourceLabel(b.sourceId).toLowerCase()),
      );
    String or(String? v) => v == null || v.isEmpty ? 'Not known' : v;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Heading(
          device.displayName,
          level: 2,
          focusNode: widget.headingFocusNode,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatusChip.device(state),
            if (device.critical)
              const StatusChip(
                label: 'Critical',
                icon: Icons.priority_high,
                tone: Tone.info,
              ),
            if (device.retired)
              const StatusChip(
                label: 'Retired',
                icon: Icons.archive_outlined,
                tone: Tone.neutral,
              ),
            if (device.manualRoomAssignment)
              const StatusChip(
                label: 'Room set by hand',
                icon: Icons.push_pin_outlined,
                tone: Tone.neutral,
              ),
          ],
        ),
        const SizedBox(height: 8),
        FactRow(
          label: 'Room',
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(index.placeOf(device)),
              if (room != null && index.rooms.containsKey(room))
                TextButton(
                  onPressed: () => widget.onShowRoom(room),
                  child: Text(
                    'Show room',
                    semanticsLabel: 'Show ${index.roomLabel(room)} in Rooms',
                  ),
                ),
            ],
          ),
        ),
        FactRow(label: 'Type', value: or(RoomsIndex.typeOf(device))),
        if (fused != null)
          FactRow(
            label: 'In this state since',
            value: readingTime(fused.since, time, index.status.lastUpdated),
          ),
        FactRow(
          label: 'IP address',
          value: or((device.ips.toList()..sort()).join(', ')),
        ),
        FactRow(
          label: 'MAC address',
          value: or((device.macs.toList()..sort()).join(', ')),
        ),
        FactRow(label: 'MAC vendor', value: or(index.vendorOf(device))),
        const SizedBox(height: 16),
        const Heading('Room and flags', level: 3),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              focusNode: _assignFocus,
              onPressed: () => _assign(device),
              icon: const Icon(Icons.meeting_room_outlined),
              label: const Text('Assign room'),
            ),
            OutlinedButton.icon(
              onPressed: !device.manualRoomAssignment
                  ? null
                  : () => _run(
                      'Manual assignment cleared. Room matching applies '
                      'again.',
                      () => index.status.clearRoomAssignment(device),
                    ),
              icon: const Icon(Icons.undo),
              label: const Text('Clear manual assignment'),
            ),
            LabeledCheckbox(
              label: 'Critical device',
              value: device.critical,
              onChanged: (v) => _run(
                v ? 'Marked critical.' : 'No longer marked critical.',
                () => index.status.setCritical(device.id, v),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _retire(device),
              icon: Icon(
                device.retired
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined,
              ),
              label: Text(device.retired ? 'Restore device' : 'Retire device'),
            ),
          ],
        ),
        if (!device.manualRoomAssignment)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('The room comes from room matching.'),
          ),
        if (message != null) ResultText(message, isError: _messageIsError),
        if (index.status.paused)
          const ResultText(
            'Updates are paused. Changes show here when you resume updates.',
          ),
        const SizedBox(height: 16),
        Heading('Source records (${identities.length})', level: 3),
        for (final identity in identities)
          _IdentityCard(
            index: index,
            identity: identity,
            reading: fused?.perSource[identity.sourceId],
          ),
      ],
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.index,
    required this.identity,
    required this.reading,
  });

  final RoomsIndex index;
  final DeviceIdentity identity;
  final Observation? reading;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final r = reading;
    final i = identity;
    final now = index.status.lastUpdated;
    final facts = <(String, String?)>[
      ('Source ID', i.nativeId),
      ('Name', i.name),
      ('Hostname', i.hostname),
      ('IP address', i.ip),
      ('MAC address', i.mac),
      ('MAC vendor', index.oui.describe(i.mac)),
      ('Manufacturer', i.manufacturer),
      ('Model', i.model),
      ('Firmware', i.firmware),
      ('Device type', i.deviceType),
      ('Room name from source', i.roomHint),
      for (final MapEntry(:key, :value) in i.extra.entries)
        if (!isSecretLikeKey(key))
          (extraLabel(key), extraValue(value, time, now)),
    ];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Heading(index.sourceLabel(i.sourceId), level: 4),
            const SizedBox(height: 4),
            FactRow(
              label: 'Reading',
              child: r == null
                  ? const Text('No reading from this source')
                  : Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        StatusChip.spec(observedStateSpec(r.state)),
                        Text('Read at ${readingTime(r.observedAt, time, now)}'),
                        if (r.detail case final detail?) Text(detail),
                      ],
                    ),
            ),
            for (final (label, value) in facts)
              if (value != null && value.isNotEmpty)
                FactRow(label: label, value: value),
          ],
        ),
      ),
    );
  }
}

/// Whether a source's extra field [key] looks like it could hold a
/// credential. Such fields are never shown, whatever an adapter puts in
/// them (no adapter does today).
bool isSecretLikeKey(String key) => RegExp(
  r'pass|secret|token|cookie|session|credential|auth|api.?key|private',
  caseSensitive: false,
).hasMatch(key);

/// Words for a source's extra field name: "lampHours" reads "Lamp hours",
/// "gveRole" reads "GVE role".
String extraLabel(String key) {
  final words = key
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll(RegExp(r'[_\-]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return key;
  const upper = {'gve', 'ip', 'mac', 'id', 'url', 'pdu', 'avsm', 'vlan', 'dns'};
  return [
    for (final (i, w) in words.indexed)
      if (upper.contains(w.toLowerCase()))
        w.toUpperCase()
      else if (i == 0)
        '${w[0].toUpperCase()}${w.substring(1)}'
      else
        w.toLowerCase(),
  ].join(' ');
}
