import 'package:meta/meta.dart';

import 'codec.dart';
import 'technician.dart';

/// Where an incident is in its life cycle.
enum IncidentState {
  /// A detection rule fired; waiting for the commander to confirm.
  suspected,

  /// Confirmed or declared; technicians are being dispatched.
  active,

  /// Devices are coming back; watching for a quiet period.
  recovering,

  /// Over. Closed incidents are read-only history.
  closed;

  /// Whether an incident may move from this state to [next].
  ///
  /// Suspected incidents can be confirmed or dismissed; active and
  /// recovering incidents can move between each other (a relapse) or close.
  bool canMoveTo(IncidentState next) => switch (this) {
    suspected => next == active || next == closed,
    active => next == recovering || next == closed,
    recovering => next == active || next == closed,
    closed => false,
  };
}

/// The commander's label for an incident. The app never sets anything but
/// [unspecified]; pattern hints state facts and leave the call to people.
enum IncidentKind {
  /// Not labelled.
  unspecified,

  /// Power loss or a power blip.
  power,

  /// Network outage.
  network,

  /// A firmware or software update gone wrong.
  firmware,

  /// A data source is down rather than the devices.
  dataSource,

  /// Anything else.
  other,
}

/// What opened an incident: a detection rule or the commander.
@immutable
sealed class IncidentTrigger {
  const IncidentTrigger();

  /// Decodes a trigger written by [toJson].
  factory IncidentTrigger.fromJson(Object? json) {
    final map = asJsonMap(json, 'trigger');
    return switch (readOptString(map, 'type')) {
      'auto' => AutoTrigger(readString(map, 'ruleId')),
      _ => const ManualTrigger(),
    };
  }

  /// Encodes this trigger as JSON.
  JsonMap toJson();
}

/// Opened by a detection rule.
final class AutoTrigger extends IncidentTrigger {
  /// Creates a trigger for the rule with [ruleId].
  const AutoTrigger(this.ruleId);

  /// The detection rule that fired, such as `minNewOffline`.
  final String ruleId;

  @override
  JsonMap toJson() => {'type': 'auto', 'ruleId': ruleId};

  @override
  bool operator ==(Object other) =>
      other is AutoTrigger && other.ruleId == ruleId;

  @override
  int get hashCode => ruleId.hashCode;

  @override
  String toString() => 'AutoTrigger($ruleId)';
}

/// Declared by the commander.
final class ManualTrigger extends IncidentTrigger {
  /// Creates a manual trigger.
  const ManualTrigger();

  @override
  JsonMap toJson() => {'type': 'manual'};

  @override
  bool operator ==(Object other) => other is ManualTrigger;

  @override
  int get hashCode => (ManualTrigger).hashCode;

  @override
  String toString() => 'ManualTrigger()';
}

/// Kinds of pattern the detector can point out.
enum PatternKind {
  /// Most devices in one building are affected.
  buildingWide,

  /// Several buildings are affected.
  multiBuilding,

  /// Affected devices share one subnet.
  subnet,

  /// Affected devices share one model.
  sameModel,

  /// Affected devices share one firmware version.
  sameFirmware,

  /// A data source is down, so its devices are Unknown.
  sourceDown,
}

/// A pattern in an incident's affected devices, worded as a fact for the
/// commander to weigh, never as a diagnosis.
///
/// Good: "18 of 20 devices in Science Hall are offline." Bad: "Science Hall
/// lost power."
@immutable
final class PatternHint {
  /// Creates a hint.
  PatternHint({
    required this.kind,
    Map<String, Object?> facts = const {},
    required this.text,
  }) : facts = freezeJsonMap(facts);

  /// Decodes a hint written by [toJson]. Throws [FormatException] for a kind
  /// this version does not know.
  factory PatternHint.fromJson(Object? json) {
    final map = asJsonMap(json, 'patternHint');
    return PatternHint(
      kind: readEnum(map, 'kind', PatternKind.values),
      facts: readOptMap(map, 'facts') ?? const {},
      text: readString(map, 'text'),
    );
  }

  /// The pattern.
  final PatternKind kind;

  /// The numbers behind [text], such as `{"buildingId": "sci",
  /// "offline": 18, "total": 20}`.
  final Map<String, Object?> facts;

  /// One factual sentence for the commander.
  final String text;

  /// Encodes this hint as JSON.
  JsonMap toJson() => {
    'kind': kind.name,
    'facts': thawJsonMap(facts),
    'text': text,
  };

  @override
  bool operator ==(Object other) =>
      other is PatternHint &&
      other.kind == kind &&
      deepEquality.equals(other.facts, facts) &&
      other.text == text;

  @override
  int get hashCode => Object.hash(kind, deepEquality.hash(facts), text);

  @override
  String toString() => 'PatternHint(${kind.name}: $text)';
}

/// Kinds of timeline entry.
enum TimelineKind {
  /// The incident changed state.
  stateChange,

  /// A detection rule fired or a pattern was found.
  detection,

  /// A room's work status changed.
  roomUpdate,

  /// The dispatch plan was built or rebuilt.
  plan,

  /// A technician was added, removed or moved.
  technician,

  /// A message draft was copied.
  message,

  /// A note from the commander; also used for kinds this version does not
  /// know.
  note,
}

/// One line in an incident's timeline.
@immutable
final class TimelineEntry {
  /// Creates an entry.
  const TimelineEntry({
    required this.at,
    required this.kind,
    required this.text,
  });

  /// Decodes an entry written by [toJson].
  factory TimelineEntry.fromJson(Object? json) {
    final map = asJsonMap(json, 'timelineEntry');
    return TimelineEntry(
      at: readDate(map, 'at'),
      kind: readEnumOr(map, 'kind', TimelineKind.values, TimelineKind.note),
      text: readString(map, 'text'),
    );
  }

  /// When it happened.
  final DateTime at;

  /// What kind of event it was.
  final TimelineKind kind;

  /// What happened, in one line. Must not hold personal data; the timeline
  /// goes into after-action exports.
  final String text;

  /// Encodes this entry as JSON.
  JsonMap toJson() => {'at': encodeDate(at), 'kind': kind.name, 'text': text};

  @override
  bool operator ==(Object other) =>
      other is TimelineEntry &&
      sameMoment(other.at, at) &&
      other.kind == kind &&
      other.text == text;

  @override
  int get hashCode => Object.hash(momentHash(at), kind, text);

  @override
  String toString() => 'TimelineEntry($at, ${kind.name}: $text)';
}

/// Work status of one affected room.
enum RoomWorkState {
  /// Not yet given to a technician.
  pending,

  /// On a technician's run sheet.
  assigned,

  /// A technician is working on it.
  inProgress,

  /// Fixed.
  done,

  /// Cannot be worked on now, such as a locked room or an exam in progress.
  blocked,
}

/// The work status of one room during an incident.
@immutable
final class RoomWork {
  /// Creates a room work record.
  const RoomWork({
    required this.roomId,
    this.state = RoomWorkState.pending,
    this.technicianId,
    required this.updatedAt,
    this.note,
    this.startedAt,
  });

  /// Decodes a record written by [toJson].
  factory RoomWork.fromJson(Object? json) {
    final map = asJsonMap(json, 'roomWork');
    return RoomWork(
      roomId: readString(map, 'roomId'),
      state: readEnumOr(
        map,
        'state',
        RoomWorkState.values,
        RoomWorkState.pending,
      ),
      technicianId: readOptString(map, 'technicianId'),
      updatedAt: readDate(map, 'updatedAt'),
      note: readOptString(map, 'note'),
      startedAt: readOptDate(map, 'startedAt'),
    );
  }

  /// The room.
  final String roomId;

  /// Its work status.
  final RoomWorkState state;

  /// The technician it is assigned to.
  final String? technicianId;

  /// When the status last changed.
  final DateTime updatedAt;

  /// Short note, such as "Locked, key requested". No personal data.
  final String? note;

  /// When work in the room began: set while [state] is
  /// [RoomWorkState.inProgress], kept when only the note changes. The
  /// planner counts the minutes left from it. Records written before this
  /// field existed have none; use [updatedAt] then.
  final DateTime? startedAt;

  /// Returns a copy with the given fields replaced. The `clear` flags set
  /// the matching optional field to `null`.
  RoomWork copyWith({
    RoomWorkState? state,
    String? technicianId,
    bool clearTechnicianId = false,
    DateTime? updatedAt,
    String? note,
    bool clearNote = false,
    DateTime? startedAt,
    bool clearStartedAt = false,
  }) => RoomWork(
    roomId: roomId,
    state: state ?? this.state,
    technicianId: clearTechnicianId ? null : technicianId ?? this.technicianId,
    updatedAt: updatedAt ?? this.updatedAt,
    note: clearNote ? null : note ?? this.note,
    startedAt: clearStartedAt ? null : startedAt ?? this.startedAt,
  );

  /// Encodes this record as JSON.
  JsonMap toJson() => {
    'roomId': roomId,
    'state': state.name,
    'technicianId': ?technicianId,
    'updatedAt': encodeDate(updatedAt),
    'note': ?note,
    if (startedAt case final at?) 'startedAt': encodeDate(at),
  };

  @override
  bool operator ==(Object other) =>
      other is RoomWork &&
      other.roomId == roomId &&
      other.state == state &&
      other.technicianId == technicianId &&
      sameMoment(other.updatedAt, updatedAt) &&
      other.note == note &&
      sameMoment(other.startedAt, startedAt);

  @override
  int get hashCode => Object.hash(
    roomId,
    state,
    technicianId,
    momentHash(updatedAt),
    note,
    momentHash(startedAt),
  );

  @override
  String toString() => 'RoomWork($roomId, ${state.name})';
}

/// An outage being handled, or one handled in the past.
@immutable
final class Incident {
  /// Creates an incident.
  Incident({
    required this.id,
    this.state = IncidentState.suspected,
    this.kind = IncidentKind.unspecified,
    required this.openedAt,
    this.closedAt,
    required this.trigger,
    List<PatternHint> patternHints = const [],
    Set<String> affectedDeviceIds = const {},
    List<TimelineEntry> timeline = const [],
    Map<String, RoomWork> roomWork = const {},
    List<Technician> technicians = const [],
    List<Technician> formerTechnicians = const [],
  }) : patternHints = List.unmodifiable(patternHints),
       affectedDeviceIds = Set.unmodifiable(affectedDeviceIds),
       timeline = List.unmodifiable(timeline),
       roomWork = Map.unmodifiable(roomWork),
       technicians = List.unmodifiable(technicians),
       formerTechnicians = List.unmodifiable(
         _former(formerTechnicians, technicians),
       );

  // [former] without duplicates and without anyone on [current] under the
  // same label. A technician on duty whose label has changed keeps the old
  // label here, so it is still hidden in the after-action report.
  static List<Technician> _former(
    Iterable<Technician> former,
    List<Technician> current,
  ) {
    final seen = <(String, String)>{for (final t in current) (t.id, t.label)};
    return [
      for (final t in former)
        if (seen.add((t.id, t.label))) t,
    ];
  }

  /// Decodes an incident written by [toJson]. Pattern hints of kinds this
  /// version does not know are skipped, and a state this version does not
  /// know reads as [IncidentState.active] so the incident stays visible and
  /// open rather than failing to load.
  factory Incident.fromJson(Object? json) {
    final map = asJsonMap(json, 'incident');
    final hints = <PatternHint>[];
    for (final raw in readList(map, 'patternHints', (item) => item)) {
      try {
        hints.add(PatternHint.fromJson(raw));
      } on FormatException {
        // A hint kind from a newer version; dropping it loses no state.
      }
    }
    final work = readOptMap(map, 'roomWork') ?? const {};
    return Incident(
      id: readString(map, 'id'),
      state: readEnumOr(
        map,
        'state',
        IncidentState.values,
        IncidentState.active,
      ),
      kind: readEnumOr(
        map,
        'kind',
        IncidentKind.values,
        IncidentKind.unspecified,
      ),
      openedAt: readDate(map, 'openedAt'),
      closedAt: readOptDate(map, 'closedAt'),
      trigger: IncidentTrigger.fromJson(map['trigger']),
      patternHints: hints,
      affectedDeviceIds: readStringList(map, 'affectedDeviceIds').toSet(),
      timeline: readList(map, 'timeline', TimelineEntry.fromJson),
      roomWork: {
        for (final MapEntry(:key, :value) in work.entries)
          key: RoomWork.fromJson(value),
      },
      technicians: readList(map, 'technicians', Technician.fromJson),
      formerTechnicians: readList(
        map,
        'formerTechnicians',
        Technician.fromJson,
      ),
    );
  }

  /// Stable identifier.
  final String id;

  /// Life-cycle state.
  final IncidentState state;

  /// The commander's label.
  final IncidentKind kind;

  /// When the incident was opened.
  final DateTime openedAt;

  /// When it was closed.
  final DateTime? closedAt;

  /// What opened it.
  final IncidentTrigger trigger;

  /// Factual patterns in the affected devices.
  final List<PatternHint> patternHints;

  /// Devices affected.
  final Set<String> affectedDeviceIds;

  /// Everything that happened, oldest first.
  final List<TimelineEntry> timeline;

  /// Work status of each affected room, keyed by room ID.
  final Map<String, RoomWork> roomWork;

  /// The technicians on duty for this incident, with their current
  /// positions. Starts as a copy of the roster; the commander adds and
  /// removes people as the response goes on.
  final List<Technician> technicians;

  /// Technicians who were on this incident and have left it, as they were
  /// when they left, oldest first. Kept so the after-action report can hide
  /// their labels (which may be names) in the timeline. A technician who
  /// rejoins under the same label is moved back to [technicians]; one whose
  /// label was changed keeps the old label here, under the same ID.
  final List<Technician> formerTechnicians;

  /// Whether the incident is not yet closed.
  bool get isOpen => state != IncidentState.closed;

  /// Returns a copy with [entry] appended to the timeline.
  Incident withTimelineEntry(TimelineEntry entry) =>
      copyWith(timeline: [...timeline, entry]);

  /// Returns a copy with [work] stored for its room.
  Incident withRoomWork(RoomWork work) =>
      copyWith(roomWork: {...roomWork, work.roomId: work});

  /// Returns a copy with [technician] replacing the one with the same ID,
  /// in the same place in [technicians], or added at the end.
  ///
  /// Keeping the place keeps each technician's number in the after-action
  /// report (`Technician 1` is the first in the list) when they move.
  Incident withTechnician(Technician technician) => copyWith(
    technicians: technicians.any((t) => t.id == technician.id)
        ? [for (final t in technicians) t.id == technician.id ? technician : t]
        : [...technicians, technician],
  );

  /// Returns a copy without the technician with [technicianId].
  Incident withoutTechnician(String technicianId) => copyWith(
    technicians: [
      for (final t in technicians)
        if (t.id != technicianId) t,
    ],
  );

  /// Returns a copy with the given fields replaced. Set [clearClosedAt] to
  /// reopen.
  ///
  /// When [technicians] drops someone, or changes their label, the old
  /// entry is added to [formerTechnicians], so no way of removing or
  /// relabelling a technician loses a label.
  Incident copyWith({
    IncidentState? state,
    IncidentKind? kind,
    DateTime? closedAt,
    bool clearClosedAt = false,
    List<PatternHint>? patternHints,
    Set<String>? affectedDeviceIds,
    List<TimelineEntry>? timeline,
    Map<String, RoomWork>? roomWork,
    List<Technician>? technicians,
  }) => Incident(
    id: id,
    state: state ?? this.state,
    kind: kind ?? this.kind,
    openedAt: openedAt,
    closedAt: clearClosedAt ? null : closedAt ?? this.closedAt,
    trigger: trigger,
    patternHints: patternHints ?? this.patternHints,
    affectedDeviceIds: affectedDeviceIds ?? this.affectedDeviceIds,
    timeline: timeline ?? this.timeline,
    roomWork: roomWork ?? this.roomWork,
    technicians: technicians ?? this.technicians,
    formerTechnicians: technicians == null
        ? formerTechnicians
        : [...formerTechnicians, ...this.technicians],
  );

  /// Encodes this incident as JSON.
  JsonMap toJson() => {
    'id': id,
    'state': state.name,
    'kind': kind.name,
    'openedAt': encodeDate(openedAt),
    if (closedAt != null) 'closedAt': encodeDate(closedAt!),
    'trigger': trigger.toJson(),
    'patternHints': [for (final hint in patternHints) hint.toJson()],
    'affectedDeviceIds': affectedDeviceIds.toList()..sort(),
    'timeline': [for (final entry in timeline) entry.toJson()],
    'roomWork': {
      for (final MapEntry(:key, :value) in roomWork.entries)
        key: value.toJson(),
    },
    'technicians': [for (final t in technicians) t.toJson()],
    if (formerTechnicians.isNotEmpty)
      'formerTechnicians': [for (final t in formerTechnicians) t.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is Incident &&
      other.id == id &&
      other.state == state &&
      other.kind == kind &&
      sameMoment(other.openedAt, openedAt) &&
      sameMoment(other.closedAt, closedAt) &&
      other.trigger == trigger &&
      deepEquality.equals(other.patternHints, patternHints) &&
      deepEquality.equals(other.affectedDeviceIds, affectedDeviceIds) &&
      deepEquality.equals(other.timeline, timeline) &&
      deepEquality.equals(other.roomWork, roomWork) &&
      deepEquality.equals(other.technicians, technicians) &&
      deepEquality.equals(other.formerTechnicians, formerTechnicians);

  @override
  int get hashCode => Object.hash(
    id,
    state,
    kind,
    momentHash(openedAt),
    momentHash(closedAt),
    trigger,
    deepEquality.hash(patternHints),
    deepEquality.hash(affectedDeviceIds),
    deepEquality.hash(timeline),
    deepEquality.hash(roomWork),
    deepEquality.hash(technicians),
    deepEquality.hash(formerTechnicians),
  );

  @override
  String toString() => 'Incident($id, ${state.name})';
}
