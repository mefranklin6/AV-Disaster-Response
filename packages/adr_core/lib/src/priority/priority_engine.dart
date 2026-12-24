import 'dart:math' as math;

import '../model/priority.dart';
import '../model/room.dart';
import '../model/schedule.dart';
import '../model/settings/priority_settings.dart';
import 'room_priority.dart';

/// Ranks rooms P1 to P5 from their bookings, with the default rules
/// (thresholds from [PrioritySettings]):
///
/// | Priority | Rule |
/// | --- | --- |
/// | P1 | In session, with strictly more than `inSessionRemainingMinutes` left |
/// | P2 | In session, otherwise |
/// | P3 | Starts after now and no later than now + `startsWithinMinutes` |
/// | P4 | Starts later on the same local day |
/// | P5 | Nothing left today |
///
/// Further rules:
/// 1. A room the commander pinned (`Room.pinnedPriority`, 1 to 5) takes the
///    pinned level, with reason [PriorityReasonCode.pinned].
/// 2. A room with no bookings at all, when `scheduleAvailable` is false
///    (no schedule source configured or healthy), is [Priority.unknown];
///    its effective level is `PrioritySettings.unknownPriority`.
/// 3. Overlapping bookings: the room takes the most urgent level.
/// 4. A booking that has ended (end at or before now) is ignored, as is a
///    zero-length booking. A booking is in session from its start
///    (inclusive) to its end (exclusive).
/// 5. "Today" is the local calendar day of now; a booking is "later today"
///    when it starts before the next local midnight. A class spanning
///    midnight is in session on both sides of it.
///
/// The engine is pure: the caller passes `now`.
final class PriorityEngine {
  /// Creates an engine.
  ///
  /// When `settings.useHeadcount` is on, the planner weight is multiplied by
  /// `min(1 + headcount / headcountReference, maxHeadcountFactor)`, so
  /// headcount only ever raises a room's weight.
  const PriorityEngine(
    this.settings, {
    this.headcountReference = 100,
    this.maxHeadcountFactor = 3,
  });

  /// The thresholds and weights.
  final PrioritySettings settings;

  /// The headcount that adds 1 to the headcount factor.
  final double headcountReference;

  /// The largest headcount factor.
  final double maxHeadcountFactor;

  /// The priority of every room in [rooms] at [now], keyed by room ID.
  ///
  /// [scheduleEntries] must already be matched to rooms; entries with no
  /// `roomId`, or for rooms not in [rooms], are ignored.
  Map<String, RoomPriority> evaluate({
    required Iterable<Room> rooms,
    required Iterable<ScheduleEntry> scheduleEntries,
    required DateTime now,
    bool scheduleAvailable = true,
  }) {
    final byRoom = <String, List<ScheduleEntry>>{};
    for (final entry in scheduleEntries) {
      final roomId = entry.roomId;
      if (roomId != null) (byRoom[roomId] ??= []).add(entry);
    }
    return {
      for (final room in rooms)
        room.id: evaluateRoom(
          room,
          byRoom[room.id] ?? const [],
          now: now,
          scheduleAvailable: scheduleAvailable,
        ),
    };
  }

  /// The priority of [room] at [now] from [entries] (its bookings; entries
  /// for other rooms are ignored).
  RoomPriority evaluateRoom(
    Room room,
    List<ScheduleEntry> entries, {
    required DateTime now,
    bool scheduleAvailable = true,
  }) {
    final own = [
      for (final e in entries)
        if (e.roomId == room.id) e,
    ];
    final pin = room.pinnedPriority;
    final pinned = pin != null && pin >= 1 && pin <= 5
        ? Priority.of(pin)
        : null;
    final noData = own.isEmpty && !scheduleAvailable;

    if (noData) {
      final effective = pinned ?? settings.unknownPriority;
      return RoomPriority(
        roomId: room.id,
        priority: pinned ?? Priority.unknown,
        effectivePriority: effective,
        reason: pinned != null
            ? PriorityReason(PriorityReasonCode.pinned, {
                'pinnedLevel': pinned.level,
                'scheduleLevel': Priority.unknown.label,
              })
            : PriorityReason(PriorityReasonCode.unknownSchedule, {
                'countsAs': effective.level,
              }),
        plannerWeight: _weight(room, effective, null),
      );
    }

    final c = _classify(own, now);
    final next = _nextEntry(own, now);
    final decider = c.entry;
    final headcount = decider?.headcount;
    final priority = pinned ?? c.priority;
    final deadline = switch (c.code) {
      PriorityReasonCode.inSession ||
      PriorityReasonCode.endingSoon => decider!.end,
      PriorityReasonCode.startsSoon => decider!.start,
      _ => null,
    };
    final reason = pinned != null
        ? PriorityReason(PriorityReasonCode.pinned, {
            'pinnedLevel': pinned.level,
            'scheduleLevel': c.priority.label,
          })
        : _reason(c, next, now);
    return RoomPriority(
      roomId: room.id,
      priority: priority,
      effectivePriority: priority,
      reason: reason,
      currentEntry: c.inSession ? decider : null,
      nextEntry: next,
      deadline: deadline,
      headcount: headcount,
      plannerWeight: _weight(room, priority, headcount),
      nextChangeAt: pinned != null ? null : _nextChange(own, now, c.priority),
    );
  }

  double _weight(Room room, Priority priority, int? headcount) {
    var weight = settings.weightFor(priority) * room.weight;
    if (settings.useHeadcount && headcount != null && headcountReference > 0) {
      weight *= math.min(
        1 + headcount / headcountReference,
        math.max(1.0, maxHeadcountFactor),
      );
    }
    return weight;
  }

  static int _ceilMinutes(Duration d) =>
      (d.inMicroseconds + Duration.microsecondsPerMinute - 1) ~/
      Duration.microsecondsPerMinute;

  static DateTime _nextLocalMidnight(DateTime now) {
    final l = now.toLocal();
    return DateTime(l.year, l.month, l.day + 1);
  }

  static DateTime _localDayStart(DateTime moment) {
    final l = moment.toLocal();
    return DateTime(l.year, l.month, l.day);
  }

  /// The level one booking gives at [now], or `null` if it gives none.
  _EntryClass? _classifyEntry(ScheduleEntry e, DateTime now) {
    if (!e.end.isAfter(now) || !e.end.isAfter(e.start)) return null;
    if (e.isInSessionAt(now)) {
      final remaining = e.end.difference(now);
      return remaining > Duration(minutes: settings.inSessionRemainingMinutes)
          ? _EntryClass(Priority.p1, PriorityReasonCode.inSession, e)
          : _EntryClass(Priority.p2, PriorityReasonCode.endingSoon, e);
    }
    // Starts after now.
    final window = now.add(Duration(minutes: settings.startsWithinMinutes));
    if (!e.start.isAfter(window)) {
      return _EntryClass(Priority.p3, PriorityReasonCode.startsSoon, e);
    }
    if (e.start.isBefore(_nextLocalMidnight(now))) {
      return _EntryClass(Priority.p4, PriorityReasonCode.laterToday, e);
    }
    return null;
  }

  /// The room's level at [now]: the most urgent booking wins. Ties go to
  /// the booking with the latest end when in session (the room stays in
  /// use longest), else the earliest start.
  _EntryClass _classify(List<ScheduleEntry> entries, DateTime now) {
    _EntryClass? best;
    for (final e in entries) {
      final c = _classifyEntry(e, now);
      if (c == null) continue;
      if (best == null || _better(c, best)) best = c;
    }
    return best ??
        const _EntryClass(Priority.p5, PriorityReasonCode.nothingLeftToday);
  }

  static bool _better(_EntryClass a, _EntryClass b) {
    final byLevel = a.priority.compareTo(b.priority);
    if (byLevel != 0) return byLevel < 0;
    final ea = a.entry!;
    final eb = b.entry!;
    if (a.inSession) {
      if (!ea.end.isAtSameMomentAs(eb.end)) return ea.end.isAfter(eb.end);
      return ea.start.isBefore(eb.start);
    }
    if (!ea.start.isAtSameMomentAs(eb.start)) {
      return ea.start.isBefore(eb.start);
    }
    return ea.end.isBefore(eb.end);
  }

  static ScheduleEntry? _nextEntry(List<ScheduleEntry> entries, DateTime now) {
    ScheduleEntry? next;
    for (final e in entries) {
      if (!e.start.isAfter(now) || !e.end.isAfter(e.start)) continue;
      if (next == null ||
          e.start.isBefore(next.start) ||
          (e.start.isAtSameMomentAs(next.start) && e.end.isBefore(next.end))) {
        next = e;
      }
    }
    return next;
  }

  PriorityReason _reason(_EntryClass c, ScheduleEntry? next, DateTime now) {
    final e = c.entry;
    if (e == null) {
      return PriorityReason(PriorityReasonCode.nothingLeftToday, {
        if (next != null) 'nextStart': next.start.toUtc().toIso8601String(),
      });
    }
    return PriorityReason(c.code, {
      'start': e.start.toUtc().toIso8601String(),
      'end': e.end.toUtc().toIso8601String(),
      if (c.inSession)
        'minutesRemaining': _ceilMinutes(e.end.difference(now))
      else
        'minutesUntilStart': _ceilMinutes(e.start.difference(now)),
      'eventType': ?e.eventType,
      'headcount': ?e.headcount,
    });
  }

  /// The first instant after [now] at which the room's level differs from
  /// [current], or `null`.
  ///
  /// The level can only change at these instants: a booking's start and
  /// end, its end minus the in-session threshold, its start minus the
  /// starts-within window, and the local midnight that begins its start
  /// day. Each candidate is checked in time order.
  DateTime? _nextChange(
    List<ScheduleEntry> entries,
    DateTime now,
    Priority current,
  ) {
    final threshold = Duration(minutes: settings.inSessionRemainingMinutes);
    final window = Duration(minutes: settings.startsWithinMinutes);
    final candidates = <DateTime>[];
    for (final e in entries) {
      if (!e.end.isAfter(now) || !e.end.isAfter(e.start)) continue;
      for (final t in [
        e.start,
        e.end,
        e.end.subtract(threshold),
        e.start.subtract(window),
        _localDayStart(e.start),
      ]) {
        if (t.isAfter(now)) candidates.add(t);
      }
    }
    candidates.sort();
    for (final t in candidates) {
      if (_classify(entries, t).priority != current) return t;
    }
    return null;
  }
}

/// A booking's level at one instant, or P5 with no booking.
final class _EntryClass {
  const _EntryClass(this.priority, this.code, [this.entry]);

  final Priority priority;
  final PriorityReasonCode code;
  final ScheduleEntry? entry;

  bool get inSession =>
      code == PriorityReasonCode.inSession ||
      code == PriorityReasonCode.endingSoon;
}
