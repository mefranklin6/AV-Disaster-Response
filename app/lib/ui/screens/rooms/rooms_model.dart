import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../state/schedule_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';

/// One room as the rooms table shows it.
@immutable
class RoomRow {
  /// Creates a row.
  const RoomRow({
    required this.room,
    required this.buildingLabel,
    required this.counts,
    required this.priority,
    required this.hasCritical,
  });

  /// The room.
  final Room room;

  /// The building's acronym, or its name.
  final String buildingLabel;

  /// Fused states of the room's devices (retired devices left out).
  final StateCounts counts;

  /// The room's priority now.
  final RoomPriority priority;

  /// Whether a device in the room is marked critical.
  final bool hasCritical;

  /// "SCI 101".
  String get label => '$buildingLabel ${room.number}';
}

/// Lookups the rooms screen needs, built once per frame from the state
/// objects. It holds no personal data: schedules carry times, an event
/// type and a headcount only.
class RoomsIndex {
  /// Builds the index.
  RoomsIndex({
    required this.config,
    required this.status,
    required this.schedule,
    OuiDatabase? oui,
  }) : oui = oui ?? OuiDatabase.empty {
    for (final b in config.buildings) {
      buildings[b.id] = b;
    }
    for (final r in config.rooms) {
      rooms[r.id] = r;
    }
    for (final d in status.activeDevices) {
      final room = d.roomId;
      if (room != null) (devicesByRoom[room] ??= []).add(d);
    }
    for (final d in status.devices) {
      for (final i in d.identities) {
        identities[i.key] = (device: d, identity: i);
      }
    }
  }

  /// The configuration in use.
  final AppConfig config;

  /// Devices and their states.
  final StatusState status;

  /// Bookings and priorities.
  final ScheduleState schedule;

  /// The MAC vendor list.
  final OuiDatabase oui;

  /// Buildings by ID.
  final Map<String, Building> buildings = {};

  /// Rooms by ID.
  final Map<String, Room> rooms = {};

  /// Active devices by room ID.
  final Map<String, List<Device>> devicesByRoom = {};

  /// Every identity by `DeviceIdentity.key`, with its device.
  final Map<String, ({Device device, DeviceIdentity identity})> identities = {};

  /// A sentence saying the priorities use a saved schedule, such as
  /// "Priorities use the schedule as of 09:40:12; Astra is not
  /// answering.", or null when every schedule source answers.
  /// A copy from another day than the latest device data shows its date.
  String? savedScheduleNote(TimeText time) {
    if (!schedule.usingSavedSchedule) return null;
    final asOf = schedule.scheduleAsOf;
    final when = asOf == null
        ? 'a saved schedule'
        : 'the schedule as of '
              '${readingTime(asOf, time, status.snapshot?.at)}';
    final silent = [
      for (final h in schedule.health.values)
        if (!h.status.isUsable) config.sourceById(h.sourceId)?.label,
    ].nonNulls.toList();
    final why = switch (silent.length) {
      0 => 'the schedule source has not answered yet',
      1 => '${silent.single} is not answering',
      _ => '${silent.join(', ')} are not answering',
    };
    return 'Priorities use $when; $why.';
  }

  /// The building's acronym, else its name, else the ID.
  String buildingLabel(String? id) {
    if (id == null) return 'No building';
    final b = buildings[id];
    return b?.acronym ?? b?.name ?? id;
  }

  /// "SCI 101", with the display name when set: "SCI 101, Lecture Hall A".
  String roomLabel(String roomId, {bool withName = false}) {
    final room = rooms[roomId];
    if (room == null) return roomId;
    final base = '${buildingLabel(room.buildingId)} ${room.number}';
    final name = room.displayName;
    return withName && name != null && name.isNotEmpty ? '$base, $name' : base;
  }

  /// A source's label, or its ID.
  String sourceLabel(String sourceId) =>
      config.sourceById(sourceId)?.label ?? sourceId;

  /// Where [device] is: "SCI 101", "SCI, no room" or "Unassigned".
  String placeOf(Device device) {
    final room = device.roomId;
    if (room != null) return roomLabel(room);
    final building = device.buildingId;
    if (building != null) return '${buildingLabel(building)}, no room';
    return 'Unassigned';
  }

  /// The place a [MatchCandidate] names.
  String candidateLabel(MatchCandidate c) {
    final room = c.roomId;
    if (room != null && rooms.containsKey(room)) return roomLabel(room);
    return '${buildingLabel(c.buildingId)}, building only';
  }

  /// Every room as a table row.
  List<RoomRow> roomRows() => [for (final room in config.rooms) roomRow(room)];

  /// [room] as a table row.
  RoomRow roomRow(Room room) {
    final devices = devicesByRoom[room.id] ?? const <Device>[];
    return RoomRow(
      room: room,
      buildingLabel: buildingLabel(room.buildingId),
      counts: StateCounts.of(devices.map((d) => status.stateOf(d.id))),
      priority: schedule.priorityFor(room.id),
      hasCritical: devices.any((d) => d.critical),
    );
  }

  /// The device type: the device's own, else the first source's.
  static String? typeOf(Device device) {
    if (device.deviceType case final t?) return t;
    for (final i in device.identities) {
      if (i.deviceType case final t?) return t;
    }
    return null;
  }

  /// The vendors of [device]'s MAC addresses, or `null`.
  String? vendorOf(Device device) {
    final names = {for (final mac in device.macs) ?oui.describe(mac)};
    return names.isEmpty ? null : names.join(', ');
  }

  /// Orders rooms by building label, then room number low to high.
  static int compareRooms(RoomRow a, RoomRow b) {
    final byBuilding = a.buildingLabel.toLowerCase().compareTo(
      b.buildingLabel.toLowerCase(),
    );
    if (byBuilding != 0) return byBuilding;
    return a.room.roomNumber.compareTo(b.room.roomNumber);
  }
}

/// The room's device states as an icon and words, such as "3 of 5
/// offline". Never a diagnosis.
StatusSpec roomStateSpec(StateCounts c) {
  final total = c.total;
  if (total == 0) {
    return const StatusSpec(
      'No devices',
      Icons.remove_circle_outline,
      Tone.neutral,
    );
  }
  if (c.offline > 0) {
    return StatusSpec(
      '${c.offline} of $total offline',
      Icons.cancel_outlined,
      Tone.alert,
    );
  }
  if (c.degraded > 0) {
    return StatusSpec(
      '${c.degraded} of $total degraded',
      Icons.warning_amber,
      Tone.attention,
    );
  }
  if (c.conflict > 0) {
    return StatusSpec(
      'Sources disagree on ${c.conflict} of $total',
      Icons.compare_arrows,
      Tone.attention,
    );
  }
  if (c.unknown > 0) {
    return StatusSpec(
      '${c.unknown} of $total unknown',
      Icons.help_outline,
      Tone.neutral,
    );
  }
  return StatusSpec(
    total == 1 ? '1 device online' : 'All $total online',
    Icons.check_circle_outline,
    Tone.good,
  );
}

/// Orders state summaries worst first: most offline, then degraded,
/// conflicting and unknown, then rooms with no devices last.
int compareRoomStates(StateCounts a, StateCounts b) {
  int rank(StateCounts c) => c.total == 0 ? 1 : 0;
  final byEmpty = rank(a).compareTo(rank(b));
  if (byEmpty != 0) return byEmpty;
  for (final s in [
    DeviceState.offline,
    DeviceState.degraded,
    DeviceState.conflict,
    DeviceState.unknown,
  ]) {
    final order = b[s].compareTo(a[s]);
    if (order != 0) return order;
  }
  return b.total.compareTo(a.total);
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

int? _int(Object? value) => value is num ? value.toInt() : null;

/// A short phrase for the priority's reason, such as "In session until
/// 10:50".
String priorityHeadline(RoomPriority p, TimeText time) {
  final f = p.reason.facts;
  final start = _date(f['start']);
  final end = _date(f['end']);
  return switch (p.reason.code) {
    PriorityReasonCode.inSession || PriorityReasonCode.endingSoon =>
      end == null ? 'In session' : 'In session until ${time.clock(end)}',
    PriorityReasonCode.startsSoon =>
      start == null ? 'Starts soon' : 'Starts at ${time.clock(start)}',
    PriorityReasonCode.laterToday =>
      start == null
          ? 'In use later today'
          : 'Next booking at ${time.clock(start)}',
    PriorityReasonCode.nothingLeftToday => 'No more bookings today',
    PriorityReasonCode.unknownSchedule => 'No schedule data',
    PriorityReasonCode.pinned => 'Priority pinned',
    PriorityReasonCode.other => 'Reason not shown in this version',
  };
}

/// The facts behind a priority, in words: times, minutes, event type and
/// headcount. Never a person's name.
List<String> priorityFacts(RoomPriority p, TimeText time) {
  final f = p.reason.facts;
  final start = _date(f['start']);
  final end = _date(f['end']);
  final next = _date(f['nextStart']);
  final out = <String>[priorityHeadline(p, time)];
  if (start != null && end != null) {
    out.add('Booking ${time.clock(start)} to ${time.clock(end)}');
  }
  if (_int(f['minutesRemaining']) case final m?) {
    out.add('${plural(m, 'minute')} left');
  }
  if (_int(f['minutesUntilStart']) case final m?) {
    out.add('Starts in ${plural(m, 'minute')}');
  }
  if (f['eventType'] case final String type when type.isNotEmpty) {
    out.add('Event type: $type');
  }
  if (_int(f['headcount']) case final n?) {
    out.add('Expected headcount: $n');
  }
  if (next != null) {
    out.add('Next booking ${_dayAndTime(next, time)}');
  }
  if (_int(f['pinnedLevel']) case final level?) {
    out.add('Pinned at P$level');
  }
  if (f['scheduleLevel'] case final String level) {
    out.add(
      'Schedule alone gives ${level == 'Unknown' ? 'no priority' : level}',
    );
  }
  if (_int(f['countsAs']) case final level?) {
    out.add('Counts as P$level for planning');
  }
  return out;
}

String _dayAndTime(DateTime at, TimeText time) {
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return '${days[at.weekday - 1]} at ${time.clock(at)}';
}

/// "IP address", "MAC address", "hostname" or "link" for a dedupe key.
String dedupeKeyLabel(DedupeKey key) => switch (key) {
  DedupeKey.mac => 'MAC address',
  DedupeKey.link => 'Source link',
  DedupeKey.hostname => 'Hostname',
  DedupeKey.ip => 'IP address',
};

/// Words for a match review reason.
String reviewReasonLabel(ReviewReason reason) => switch (reason) {
  ReviewReason.unmatched => 'No room matched',
  ReviewReason.lowConfidence => 'Low-confidence match',
  ReviewReason.conflict => 'Sources name different rooms',
  ReviewReason.buildingOnly => 'Building matched, no room',
};

/// Words for a dedupe review kind.
String dedupeKindLabel(DedupeReviewKind kind) => switch (kind) {
  DedupeReviewKind.possibleDuplicate => 'Possible duplicate',
  DedupeReviewKind.macConflict => 'MAC addresses differ',
};

/// Words for where a matched text came from.
String matchFieldLabel(MatchField field) => switch (field) {
  MatchField.roomHint => 'Room name from source',
  MatchField.hostname => 'Hostname',
  MatchField.address => 'IP address',
  MatchField.location => 'Schedule location',
};

/// Words for a source's reading.
String observedStateLabel(ObservedState state) => switch (state) {
  ObservedState.online => 'Online',
  ObservedState.offline => 'Offline',
  ObservedState.degraded => 'Degraded',
  ObservedState.unknown => 'Unknown',
};

/// The [StatusSpec] for a source's reading.
StatusSpec observedStateSpec(ObservedState state) => switch (state) {
  ObservedState.online => deviceStateSpec(DeviceState.online),
  ObservedState.offline => deviceStateSpec(DeviceState.offline),
  ObservedState.degraded => deviceStateSpec(DeviceState.degraded),
  ObservedState.unknown => deviceStateSpec(DeviceState.unknown),
};

/// Whether [query] (already lower case) appears in any of [fields].
bool matchesQuery(String query, Iterable<String?> fields) {
  if (query.isEmpty) return true;
  for (final f in fields) {
    if (f != null && f.toLowerCase().contains(query)) return true;
  }
  return false;
}

/// When a source read something: "10:05:31" on the day of [reference]
/// (the snapshot time), else "Tue 22 Dec at 10:05", so an old reading is
/// never mistaken for a fresh one.
String readingTime(DateTime at, TimeText time, DateTime? reference) {
  final local = at.toLocal();
  final ref = (reference ?? local).toLocal();
  final sameDay =
      local.year == ref.year &&
      local.month == ref.month &&
      local.day == ref.day;
  if (sameDay) return time.clockSeconds(local);
  return '${DateFormat('EEE d MMM y').format(local)} at ${time.clock(local)}';
}

/// A source's extra value in words: "true" reads "Yes", a timestamp reads
/// as a local time (see [readingTime]); anything else as given.
String extraValue(String value, TimeText time, DateTime? reference) {
  final v = value.trim();
  if (v == 'true') return 'Yes';
  if (v == 'false') return 'No';
  if (RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}').hasMatch(v)) {
    final at = DateTime.tryParse(v);
    if (at != null) return readingTime(at, time, reference);
  }
  return value;
}
