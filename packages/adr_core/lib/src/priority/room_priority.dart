import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/priority.dart';
import '../model/schedule.dart';

/// One room's priority at one moment, with the facts behind it.
///
/// Nothing here names a person or an event: the schedule entries carry only
/// times, an event type and a headcount.
@immutable
final class RoomPriority {
  /// Creates a room priority.
  const RoomPriority({
    required this.roomId,
    required this.priority,
    required this.effectivePriority,
    required this.reason,
    this.currentEntry,
    this.nextEntry,
    this.deadline,
    this.headcount,
    required this.plannerWeight,
    this.nextChangeAt,
  });

  /// Decodes a room priority written by [toJson].
  factory RoomPriority.fromJson(Object? json) {
    final map = asJsonMap(json, 'roomPriority');
    final current = map['currentEntry'];
    final next = map['nextEntry'];
    return RoomPriority(
      roomId: readString(map, 'roomId'),
      priority: Priority.fromJson(map['priority']),
      effectivePriority: Priority.fromJson(map['effectivePriority']),
      reason: PriorityReason.fromJson(map['reason']),
      currentEntry: current == null ? null : ScheduleEntry.fromJson(current),
      nextEntry: next == null ? null : ScheduleEntry.fromJson(next),
      deadline: readOptDate(map, 'deadline'),
      headcount: readOptInt(map, 'headcount'),
      plannerWeight: readDouble(map, 'plannerWeight'),
      nextChangeAt: readOptDate(map, 'nextChangeAt'),
    );
  }

  /// The room.
  final String roomId;

  /// P1 to P5, or [Priority.unknown] when there is no schedule data for the
  /// room and no schedule source is usable.
  final Priority priority;

  /// The level used for ordering and planning: [priority], or the
  /// configured "unknown schedule counts as" level when [priority] is
  /// unknown. Always P1 to P5.
  final Priority effectivePriority;

  /// Why: a code plus facts (times, minutes, event type, headcount).
  final PriorityReason reason;

  /// The booking in session now that set the priority, if any.
  final ScheduleEntry? currentEntry;

  /// The next booking to start, if any (it may be on a later day).
  final ScheduleEntry? nextEntry;

  /// When the room should be working by: the end of the class in session
  /// for P1 and P2, the start of the next class for P3, else `null`. A
  /// pinned room keeps the deadline its schedule gives.
  final DateTime? deadline;

  /// Expected attendance of the booking that set the priority, if known.
  final int? headcount;

  /// How much the dispatch planner values this room: the level's planner
  /// weight times the room's weight, times a headcount factor when
  /// headcount weighting is on.
  final double plannerWeight;

  /// When this room's priority level next changes as the clock moves, or
  /// `null` if it will not change with the bookings known (or it is pinned
  /// or unknown). The UI refreshes at this time.
  final DateTime? nextChangeAt;

  /// Orders by [effectivePriority] (P1 first), then higher [plannerWeight],
  /// then earlier [deadline] (none last), then room ID.
  static int compareByUrgency(RoomPriority a, RoomPriority b) {
    final byLevel = a.effectivePriority.compareTo(b.effectivePriority);
    if (byLevel != 0) return byLevel;
    final byWeight = b.plannerWeight.compareTo(a.plannerWeight);
    if (byWeight != 0) return byWeight;
    final da = a.deadline;
    final db = b.deadline;
    if (da != null && db != null) {
      final byDeadline = da.compareTo(db);
      if (byDeadline != 0) return byDeadline;
    } else if (da != null || db != null) {
      return da != null ? -1 : 1;
    }
    return a.roomId.compareTo(b.roomId);
  }

  /// Encodes this room priority as JSON.
  JsonMap toJson() => {
    'roomId': roomId,
    'priority': priority.toJson(),
    'effectivePriority': effectivePriority.toJson(),
    'reason': reason.toJson(),
    'currentEntry': ?currentEntry?.toJson(),
    'nextEntry': ?nextEntry?.toJson(),
    if (deadline != null) 'deadline': encodeDate(deadline!),
    'headcount': ?headcount,
    'plannerWeight': plannerWeight,
    if (nextChangeAt != null) 'nextChangeAt': encodeDate(nextChangeAt!),
  };

  @override
  bool operator ==(Object other) =>
      other is RoomPriority &&
      other.roomId == roomId &&
      other.priority == priority &&
      other.effectivePriority == effectivePriority &&
      other.reason == reason &&
      other.currentEntry == currentEntry &&
      other.nextEntry == nextEntry &&
      sameMoment(other.deadline, deadline) &&
      other.headcount == headcount &&
      other.plannerWeight == plannerWeight &&
      sameMoment(other.nextChangeAt, nextChangeAt);

  @override
  int get hashCode => Object.hash(
    roomId,
    priority,
    effectivePriority,
    reason,
    currentEntry,
    nextEntry,
    momentHash(deadline),
    headcount,
    plannerWeight,
    momentHash(nextChangeAt),
  );

  @override
  String toString() =>
      'RoomPriority($roomId, ${priority.label}, ${reason.code.name})';
}
