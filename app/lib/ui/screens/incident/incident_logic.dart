import 'package:adr_core/adr_core.dart';

import '../../../state/status_state.dart';

/// Plain words for the commander's incident label.
String kindLabel(IncidentKind kind) => switch (kind) {
  IncidentKind.power => 'Power',
  IncidentKind.network => 'Network',
  IncidentKind.firmware => 'Firmware',
  IncidentKind.dataSource => 'Data source',
  IncidentKind.other => 'Other',
  IncidentKind.unspecified => 'Not sure',
};

/// The order the kind choices are offered in.
const List<IncidentKind> kindChoices = [
  IncidentKind.power,
  IncidentKind.network,
  IncidentKind.firmware,
  IncidentKind.dataSource,
  IncidentKind.other,
  IncidentKind.unspecified,
];

/// The button text that moves an incident from [from] to [to].
String transitionLabel(IncidentState from, IncidentState to) => switch (to) {
  IncidentState.active when from == IncidentState.suspected =>
    'Confirm incident',
  IncidentState.active => 'Mark active again',
  IncidentState.recovering => 'Mark recovering',
  IncidentState.closed => 'Close incident',
  IncidentState.suspected => 'Mark suspected',
};

/// The states [state] may move to, in the order the buttons appear.
List<IncidentState> allowedTransitions(IncidentState state) => [
  for (final next in const [
    IncidentState.active,
    IncidentState.recovering,
    IncidentState.closed,
  ])
    if (next != state && state.canMoveTo(next)) next,
];

/// Short, factual labels for rooms and buildings from the configuration.
class PlaceNames {
  /// Creates labels over [config].
  const PlaceNames(this.config);

  /// The configuration in use.
  final AppConfig config;

  /// "Science Hall (SCI)", or the name alone.
  String building(String buildingId) {
    final b = config.buildingById(buildingId);
    if (b == null) return buildingId;
    final acronym = b.acronym;
    return acronym == null || acronym.isEmpty || acronym == b.name
        ? b.name
        : '${b.name} ($acronym)';
  }

  /// "SCI", or the building name when it has no acronym.
  String buildingShort(String buildingId) {
    final b = config.buildingById(buildingId);
    if (b == null) return buildingId;
    final acronym = b.acronym;
    return acronym == null || acronym.isEmpty ? b.name : acronym;
  }

  /// "SCI 101".
  String room(String roomId, {String? fallbackNumber}) {
    final r = config.roomById(roomId);
    if (r == null) return fallbackNumber ?? roomId;
    return '${buildingShort(r.buildingId)} ${r.label}';
  }
}

/// What is offline in [roomId], such as "Projector offline (1 of 2
/// devices)", from the status board. `null` when the board has no devices
/// for the room.
String? roomOfflineText(StatusState status, String roomId) {
  final inRoom = [
    for (final d in status.activeDevices)
      if (d.roomId == roomId) d,
  ];
  if (inRoom.isEmpty) return null;
  final offline = [
    for (final d in inRoom)
      if (status.stateOf(d.id) == DeviceState.offline) d,
  ];
  final unknown = inRoom
      .where((d) => status.stateOf(d.id) == DeviceState.unknown)
      .length;
  final parts = <String>[];
  if (offline.isNotEmpty) {
    final types = {for (final d in offline) d.deviceType ?? 'Device'}.toList()
      ..sort();
    parts.add(
      '${types.join(', ')} offline (${offline.length} of '
      '${PlainText.count(inRoom.length, 'device')})',
    );
  }
  if (unknown > 0) parts.add('$unknown Unknown');
  if (parts.isEmpty) {
    return 'All ${PlainText.count(inRoom.length, 'device')} respond';
  }
  return parts.join('; ');
}

/// Counts for the incident header.
class RoomCounts {
  /// Creates counts.
  const RoomCounts({
    required this.affected,
    required this.done,
    required this.blocked,
    required this.remaining,
  });

  /// Rooms with an affected device or recorded work.
  final int affected;

  /// Rooms marked done.
  final int done;

  /// Rooms marked blocked.
  final int blocked;

  /// Rooms that still need a visit.
  final int remaining;

  /// Counts for [incident]: affected rooms come from [affectedDeviceIds]
  /// mapped through [roomOfDevice] plus recorded room work; [jobs] are the
  /// rooms that still need a visit.
  factory RoomCounts.of(
    Incident incident, {
    required Set<String> affectedDeviceIds,
    required String? Function(String deviceId) roomOfDevice,
    required List<Job> jobs,
  }) {
    final affected = {
      for (final id in affectedDeviceIds) ?roomOfDevice(id),
      ...incident.roomWork.keys,
    };
    var done = 0;
    var blocked = 0;
    for (final w in incident.roomWork.values) {
      if (w.state == RoomWorkState.done) done++;
      if (w.state == RoomWorkState.blocked) blocked++;
    }
    final remaining = jobs
        .where(
          (j) =>
              j.state != RoomWorkState.done && j.state != RoomWorkState.blocked,
        )
        .length;
    return RoomCounts(
      affected: affected.length,
      done: done,
      blocked: blocked,
      remaining: remaining,
    );
  }
}

/// Why the current plan no longer matches the incident, as short factual
/// sentences. Empty when the plan is current.
///
/// [jobs] (the rooms that still need a visit) is optional: leave it out
/// while live updates are paused, so the prompt only follows the
/// commander's own changes. [techniciansEdited] is set when the commander
/// changed a technician's start place since the plan was made, which the
/// plan does not record.
List<String> planStaleReasons({
  required Incident incident,
  required Plan plan,
  List<Job>? jobs,
  bool techniciansEdited = false,
}) {
  final reasons = <String>[];
  final available = {
    for (final t in incident.technicians)
      if (t.available) t.id: t.label,
  };
  final planned = {for (final r in plan.routes) r.technicianId: r.label};
  final sameIds =
      available.length == planned.length &&
      available.keys.every(planned.containsKey);
  if (!sameIds) {
    reasons.add('Technicians on duty changed.');
  } else if (available.entries.any((e) => planned[e.key] != e.value)) {
    reasons.add('A technician label changed.');
  } else if (techniciansEdited) {
    reasons.add('A technician start place changed.');
  }

  var done = 0;
  var blocked = 0;
  var moved = 0;
  var started = 0;
  final plannedRooms = <String>{};
  for (final route in plan.routes) {
    for (final room in route.rooms) {
      plannedRooms.add(room.roomId);
      final work = incident.roomWork[room.roomId];
      if (work == null) continue;
      switch (work.state) {
        case RoomWorkState.done:
          done++;
        case RoomWorkState.blocked:
          blocked++;
        case RoomWorkState.inProgress:
          if (work.technicianId != null &&
              work.technicianId != route.technicianId) {
            moved++;
          } else if (!room.inProgress) {
            started++;
          }
        case RoomWorkState.assigned:
          if (work.technicianId != null &&
              work.technicianId != route.technicianId) {
            moved++;
          }
        case RoomWorkState.pending:
          break;
      }
    }
  }
  for (final job in plan.unassigned) {
    plannedRooms.add(job.roomId);
    final work = incident.roomWork[job.roomId];
    if (work != null &&
        work.technicianId != null &&
        (work.state == RoomWorkState.assigned ||
            work.state == RoomWorkState.inProgress)) {
      moved++;
    }
  }
  if (done > 0) reasons.add('${PlainText.count(done, 'room')} marked done.');
  if (blocked > 0) {
    reasons.add('${PlainText.count(blocked, 'room')} marked blocked.');
  }
  if (moved > 0) reasons.add('${PlainText.count(moved, 'room')} reassigned.');
  if (started > 0) {
    reasons.add('${PlainText.count(started, 'room')} marked in progress.');
  }

  if (jobs != null) {
    final needVisit = {
      for (final j in jobs)
        if (j.state != RoomWorkState.done && j.state != RoomWorkState.blocked)
          j.roomId,
    };
    final allJobs = {for (final j in jobs) j.roomId};
    final added = needVisit.difference(plannedRooms).length;
    final back = plannedRooms.where((id) {
      final state = incident.roomWork[id]?.state;
      return !allJobs.contains(id) &&
          state != RoomWorkState.done &&
          state != RoomWorkState.blocked;
    }).length;
    if (added > 0) {
      reasons.add(
        '${PlainText.count(added, 'room')} need${added == 1 ? 's' : ''} a '
        'visit and ${added == 1 ? 'is' : 'are'} not in the plan.',
      );
    }
    if (back > 0) {
      reasons.add(
        '${PlainText.count(back, 'planned room')} '
        '${back == 1 ? 'has' : 'have'} every device back.',
      );
    }
  }
  return reasons;
}

/// Holds a recovery suggestion steady, so it does not flicker as devices
/// come and go: a new value is shown only after it has been suggested
/// without a break for [hold].
class SteadySuggestion {
  /// Creates a holder.
  SteadySuggestion({this.hold = const Duration(minutes: 1)});

  /// How long a new value must stay before it is shown.
  final Duration hold;

  IncidentState? _shown;
  IncidentState? _candidate;
  DateTime? _since;
  bool _started = false;

  /// The value on screen.
  IncidentState? get shown => _shown;

  /// Forgets the history, so the next [update] is shown at once (after the
  /// commander changes the state, the old suggestion no longer applies).
  void reset() {
    _started = false;
    _shown = null;
    _candidate = null;
    _since = null;
  }

  /// Takes the latest suggestion [next], evaluated at [at], and returns
  /// what to show.
  IncidentState? update(IncidentState? next, DateTime at) {
    if (!_started) {
      _started = true;
      _shown = next;
      return _shown;
    }
    if (next == _shown) {
      _candidate = null;
      _since = null;
      return _shown;
    }
    final since = _since;
    if (_candidate != next || since == null) {
      _candidate = next;
      _since = at;
      return _shown;
    }
    final held = at.difference(since);
    if (!held.isNegative && held >= hold) {
      _shown = next;
      _candidate = null;
      _since = null;
    }
    return _shown;
  }
}

/// Compares technician IDs so "tech-2" comes before "tech-10".
int compareTechnicianIds(String a, String b) {
  final re = RegExp(r'^(.*?)(\d+)$');
  final ma = re.firstMatch(a);
  final mb = re.firstMatch(b);
  if (ma != null && mb != null && ma.group(1) == mb.group(1)) {
    return int.parse(ma.group(2)!).compareTo(int.parse(mb.group(2)!));
  }
  return a.compareTo(b);
}

/// [technicians] in a steady order (by ID), so a technician who leaves
/// and rejoins, or is added later, does not move the others' cards,
/// columns or buttons. (The incident keeps technicians in the order they
/// joined.)
List<Technician> orderedTechnicians(Iterable<Technician> technicians) =>
    [...technicians]..sort((a, b) => compareTechnicianIds(a.id, b.id));

/// [routes] in the same steady order as [orderedTechnicians].
List<TechnicianRoute> orderedRoutes(Iterable<TechnicianRoute> routes) =>
    [...routes]
      ..sort((a, b) => compareTechnicianIds(a.technicianId, b.technicianId));
