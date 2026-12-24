import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

// Local wall-clock times, so "today" is the same day on any test machine.
final DateTime now = DateTime(2026, 9, 1, 10, 0);

DateTime plus(int minutes, [int seconds = 0]) =>
    now.add(Duration(minutes: minutes, seconds: seconds));

final Room room = Room(id: 'sci-124', buildingId: 'sci', number: '124');

ScheduleEntry booking(
  DateTime start,
  DateTime end, {
  String roomId = 'sci-124',
  String? eventType,
  int? headcount,
}) => ScheduleEntry(
  sourceId: 'astra',
  locationText: 'SCI 124',
  roomId: roomId,
  start: start,
  end: end,
  eventType: eventType,
  headcount: headcount,
);

const PriorityEngine engine = PriorityEngine(PrioritySettings());

RoomPriority one(
  List<ScheduleEntry> entries, {
  Room? r,
  DateTime? at,
  bool available = true,
  PriorityEngine e = engine,
}) => e.evaluate(
  rooms: [r ?? room],
  scheduleEntries: entries,
  now: at ?? now,
  scheduleAvailable: available,
)[(r ?? room).id]!;

void main() {
  group('boundaries', () {
    test('exactly 15 minutes remaining is P2', () {
      final p = one([booking(plus(-50), plus(15))]);
      expect(p.priority, Priority.p2);
      expect(p.reason.code, PriorityReasonCode.endingSoon);
      expect(p.reason.facts['minutesRemaining'], 15);
    });

    test('16 minutes remaining is P1', () {
      final p = one([booking(plus(-50), plus(16))]);
      expect(p.priority, Priority.p1);
      expect(p.reason.code, PriorityReasonCode.inSession);
      expect(p.reason.facts['minutesRemaining'], 16);
    });

    test('one second over 15 minutes is P1 (strictly greater)', () {
      final p = one([booking(plus(-50), plus(15, 1))]);
      expect(p.priority, Priority.p1);
      expect(p.reason.facts['minutesRemaining'], 16);
    });

    test('a class starting exactly now is in session', () {
      final p = one([booking(now, plus(75))]);
      expect(p.priority, Priority.p1);
      expect(p.currentEntry, isNotNull);
    });

    test('a class ending exactly now is ignored', () {
      final p = one([booking(plus(-75), now)]);
      expect(p.priority, Priority.p5);
      expect(p.reason.code, PriorityReasonCode.nothingLeftToday);
      expect(p.currentEntry, isNull);
    });

    test('starting in exactly 60 minutes is P3', () {
      final p = one([booking(plus(60), plus(110))]);
      expect(p.priority, Priority.p3);
      expect(p.reason.code, PriorityReasonCode.startsSoon);
      expect(p.reason.facts['minutesUntilStart'], 60);
      expect(p.deadline, plus(60));
    });

    test('starting in 61 minutes is P4', () {
      final p = one([booking(plus(61), plus(110))]);
      expect(p.priority, Priority.p4);
      expect(p.reason.code, PriorityReasonCode.laterToday);
      expect(p.reason.facts['minutesUntilStart'], 61);
      expect(p.deadline, isNull);
    });

    test('custom thresholds are honoured', () {
      const custom = PriorityEngine(
        PrioritySettings(inSessionRemainingMinutes: 5, startsWithinMinutes: 30),
      );
      expect(
        one([booking(plus(-5), plus(6))], e: custom).priority,
        Priority.p1,
      );
      expect(
        one([booking(plus(-5), plus(5))], e: custom).priority,
        Priority.p2,
      );
      expect(
        one([booking(plus(30), plus(40))], e: custom).priority,
        Priority.p3,
      );
      expect(
        one([booking(plus(31), plus(40))], e: custom).priority,
        Priority.p4,
      );
    });
  });

  group('days', () {
    test('nothing left today is P5', () {
      expect(one(const []).priority, Priority.p5);
    });

    test('a booking tomorrow is not "later today"', () {
      final tomorrow = DateTime(2026, 9, 2, 9, 0);
      final p = one([
        booking(tomorrow, tomorrow.add(const Duration(hours: 1))),
      ]);
      expect(p.priority, Priority.p5);
      expect(p.nextEntry?.start, tomorrow);
      expect(p.reason.facts['nextStart'], tomorrow.toUtc().toIso8601String());
    });

    test('a booking late today is P4', () {
      final p = one([
        booking(DateTime(2026, 9, 1, 23, 0), DateTime(2026, 9, 2, 0, 30)),
      ]);
      expect(p.priority, Priority.p4);
    });

    test('a class spanning midnight stays in session after midnight', () {
      final entry = booking(
        DateTime(2026, 9, 1, 23, 30),
        DateTime(2026, 9, 2, 0, 45),
      );
      expect(
        one([entry], at: DateTime(2026, 9, 1, 23, 40)).priority,
        Priority.p1,
      );
      expect(
        one([entry], at: DateTime(2026, 9, 2, 0, 20)).priority,
        Priority.p1,
      );
      expect(
        one([entry], at: DateTime(2026, 9, 2, 0, 30)).priority,
        Priority.p2,
      );
      expect(
        one([entry], at: DateTime(2026, 9, 2, 0, 45)).priority,
        Priority.p5,
      );
    });

    test('UTC inputs are judged by the local day', () {
      // Decoded schedules and clocks give UTC instants; "today" is still the
      // local calendar day, whatever the machine's time zone.
      final localNow = DateTime(2026, 9, 1, 21, 0);
      final utcNow = localNow.toUtc();
      final lateToday = DateTime(2026, 9, 1, 23, 0).toUtc();
      final tomorrow = DateTime(2026, 9, 2, 8, 0).toUtc();
      expect(
        one([
          booking(lateToday, lateToday.add(const Duration(minutes: 30))),
        ], at: utcNow).priority,
        Priority.p4,
      );
      final p = one([
        booking(tomorrow, tomorrow.add(const Duration(hours: 1))),
      ], at: utcNow);
      expect(p.priority, Priority.p5);
      expect(p.nextChangeAt, DateTime(2026, 9, 2));
      expect(p.nextChangeAt!.isAtSameMomentAs(DateTime(2026, 9, 2)), isTrue);
    });

    test('a class just after midnight is P3 within the window', () {
      final entry = booking(
        DateTime(2026, 9, 2, 0, 30),
        DateTime(2026, 9, 2, 1, 30),
      );
      final late = DateTime(2026, 9, 1, 23, 50);
      expect(one([entry], at: late).priority, Priority.p3);
      final p = one([entry], at: DateTime(2026, 9, 1, 22, 0));
      expect(p.priority, Priority.p5);
      // It becomes P3 when it enters the 60-minute window, before midnight.
      expect(p.nextChangeAt, DateTime(2026, 9, 1, 23, 30));
    });
  });

  group('overlaps', () {
    test('the most urgent booking wins', () {
      final p = one([
        booking(plus(30), plus(90)), // P3
        booking(plus(-40), plus(10)), // P2
        booking(plus(200), plus(260)), // P4
      ]);
      expect(p.priority, Priority.p2);
      expect(p.deadline, plus(10));
      expect(p.currentEntry?.end, plus(10));
      expect(p.nextEntry?.start, plus(30));
    });

    test('two classes in session: P1 beats P2', () {
      final p = one([
        booking(plus(-40), plus(10), headcount: 20),
        booking(plus(-10), plus(50), headcount: 80),
      ]);
      expect(p.priority, Priority.p1);
      expect(p.deadline, plus(50));
      expect(p.headcount, 80);
    });

    test('equal levels in session: the latest end decides', () {
      final p = one([
        booking(plus(-10), plus(40)),
        booking(plus(-5), plus(70)),
      ]);
      expect(p.priority, Priority.p1);
      expect(p.deadline, plus(70));
    });

    test('entries for other rooms or with no room are ignored', () {
      final other = booking(plus(-10), plus(40), roomId: 'lib-1');
      final unmatched = ScheduleEntry(
        sourceId: 'astra',
        locationText: 'Somewhere',
        start: plus(-10),
        end: plus(40),
      );
      expect(one([other, unmatched]).priority, Priority.p5);
    });

    test('zero-length bookings are ignored', () {
      expect(one([booking(plus(10), plus(10))]).priority, Priority.p5);
    });
  });

  group('pins', () {
    test('a pin overrides the schedule', () {
      final pinned = room.copyWith(pinnedPriority: 4);
      final p = one([booking(plus(-10), plus(40))], r: pinned);
      expect(p.priority, Priority.p4);
      expect(p.effectivePriority, Priority.p4);
      expect(p.reason.code, PriorityReasonCode.pinned);
      expect(p.reason.facts, {'pinnedLevel': 4, 'scheduleLevel': 'P1'});
      expect(p.plannerWeight, 5);
      expect(p.nextChangeAt, isNull);
      // The schedule's deadline is kept for the planner.
      expect(p.deadline, plus(40));
    });

    test('a pin applies even with no schedule source', () {
      final pinned = room.copyWith(pinnedPriority: 1);
      final p = one(const [], r: pinned, available: false);
      expect(p.priority, Priority.p1);
      expect(p.reason.code, PriorityReasonCode.pinned);
      expect(p.reason.facts['scheduleLevel'], 'Unknown');
    });

    test('an out-of-range pin is ignored', () {
      final odd = room.copyWith(pinnedPriority: 9);
      expect(one([booking(plus(-10), plus(40))], r: odd).priority, Priority.p1);
    });
  });

  group('unknown schedule', () {
    const counts3 = PriorityEngine(
      PrioritySettings(unknownSchedulePriority: 3),
    );

    test('no data and no usable schedule source is unknown', () {
      final p = one(const [], available: false, e: counts3);
      expect(p.priority, Priority.unknown);
      expect(p.effectivePriority, Priority.p3);
      expect(p.reason.code, PriorityReasonCode.unknownSchedule);
      expect(p.reason.facts, {'countsAs': 3});
      expect(p.plannerWeight, 20);
      expect(p.deadline, isNull);
      expect(p.nextChangeAt, isNull);
    });

    test('rooms that do have data still use it', () {
      final p = one(
        [booking(plus(-10), plus(40))],
        available: false,
        e: counts3,
      );
      expect(p.priority, Priority.p1);
    });

    test('a usable schedule with no bookings means nothing left today', () {
      expect(one(const [], e: counts3).priority, Priority.p5);
    });
  });

  group('planner weight', () {
    test('level weight times room weight', () {
      final big = room.copyWith(weight: 2.5);
      final p = one([booking(plus(-10), plus(40))], r: big);
      expect(p.plannerWeight, 250);
    });

    test('headcount is ignored unless turned on', () {
      final p = one([booking(plus(-10), plus(40), headcount: 300)]);
      expect(p.plannerWeight, 100);
      expect(p.headcount, 300);
      expect(p.reason.facts['headcount'], 300);
    });

    test('headcount raises the weight, up to a cap', () {
      const weighted = PriorityEngine(PrioritySettings(useHeadcount: true));
      expect(
        one([
          booking(plus(-10), plus(40), headcount: 50),
        ], e: weighted).plannerWeight,
        150,
      );
      expect(
        one([
          booking(plus(-10), plus(40), headcount: 1000),
        ], e: weighted).plannerWeight,
        300,
      );
      expect(
        one([booking(plus(-10), plus(40))], e: weighted).plannerWeight,
        100,
      );
      expect(
        one([
          booking(plus(-10), plus(40), headcount: 0),
        ], e: weighted).plannerWeight,
        100,
      );
    });
  });

  group('nextChangeAt', () {
    test('P1 changes to P2 at end minus the threshold', () {
      final p = one([booking(plus(-10), plus(60))]);
      expect(p.nextChangeAt, plus(45));
    });

    test('P2 changes when the class ends', () {
      final p = one([booking(plus(-50), plus(10))]);
      expect(p.nextChangeAt, plus(10));
    });

    test('P2 to P1 when a back-to-back class starts', () {
      final p = one([
        booking(plus(-50), plus(10)),
        booking(plus(10), plus(70)),
      ]);
      expect(p.priority, Priority.p2);
      expect(p.nextChangeAt, plus(10));
      final after = one([
        booking(plus(-50), plus(10)),
        booking(plus(10), plus(70)),
      ], at: plus(10));
      expect(after.priority, Priority.p1);
    });

    test('P4 changes to P3 when it enters the window', () {
      final p = one([booking(plus(240), plus(300))]);
      expect(p.nextChangeAt, plus(180));
    });

    test('P3 changes at the start', () {
      final p = one([booking(plus(30), plus(100))]);
      expect(p.nextChangeAt, plus(30));
    });

    test('P5 with a booking tomorrow changes at local midnight', () {
      final start = DateTime(2026, 9, 2, 9, 0);
      final p = one([
        booking(start, start.add(const Duration(hours: 1))),
      ], at: DateTime(2026, 9, 1, 18, 0));
      expect(p.nextChangeAt, DateTime(2026, 9, 2));
    });

    test('nothing booked: never changes', () {
      expect(one(const []).nextChangeAt, isNull);
    });

    test('a recomputation at nextChangeAt gives a different level', () {
      final entries = [
        booking(plus(-30), plus(20)),
        booking(plus(90), plus(150)),
        booking(plus(150), plus(160)),
      ];
      var at = now;
      final seen = <Priority>[];
      for (var i = 0; i < 10; i++) {
        final p = one(entries, at: at);
        seen.add(p.priority);
        final next = p.nextChangeAt;
        if (next == null) break;
        expect(next.isAfter(at), isTrue);
        expect(one(entries, at: next).priority, isNot(p.priority));
        at = next;
      }
      expect(seen, [
        Priority.p1, // 20 left
        Priority.p2, // at +5
        Priority.p4, // at +20: next starts at +90
        Priority.p3, // at +30
        Priority.p1, // at +90
        Priority.p2, // at +135 (the +150 booking is only 10 minutes)
        Priority.p5, // at +160
      ]);
    });
  });

  group('facts and JSON', () {
    test('reason facts hold only times, minutes, type and headcount', () {
      final p = one([
        booking(plus(-10), plus(40), eventType: 'Lecture', headcount: 42),
      ]);
      expect(p.reason.facts.keys.toSet(), {
        'start',
        'end',
        'minutesRemaining',
        'eventType',
        'headcount',
      });
      expect(p.reason.facts['eventType'], 'Lecture');
      expect(p.reason.facts['minutesRemaining'], 40);
    });

    test('round-trips through JSON', () {
      final p = one([
        booking(plus(-10), plus(40), eventType: 'Exam', headcount: 42),
        booking(plus(60), plus(120)),
      ]);
      final copy = RoomPriority.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(copy, p);
      final unknown = one(const [], available: false);
      expect(
        RoomPriority.fromJson(jsonDecode(jsonEncode(unknown.toJson()))),
        unknown,
      );
    });

    test(
      'compareByUrgency puts P1 first and unknown by its effective level',
      () {
        final results = engine.evaluate(
          rooms: [
            Room(id: 'a', buildingId: 'sci', number: '1'),
            Room(id: 'b', buildingId: 'sci', number: '2'),
            Room(id: 'c', buildingId: 'sci', number: '3', weight: 3),
          ],
          scheduleEntries: [
            booking(plus(30), plus(90), roomId: 'a'),
            booking(plus(-10), plus(40), roomId: 'b'),
            booking(plus(20), plus(90), roomId: 'c'),
          ],
          now: now,
        );
        final order = results.values.toList()
          ..sort(RoomPriority.compareByUrgency);
        expect(order.map((p) => p.roomId), ['b', 'c', 'a']);
      },
    );
  });
}
