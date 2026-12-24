import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/schedule_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

ScheduleEntry booking(String location, DateTime start, DateTime end) =>
    ScheduleEntry(
      sourceId: 'file',
      locationText: location,
      start: start,
      end: end,
      eventType: 'Class',
    );

void main() {
  final fileSource = SourceConfig(
    id: 'file',
    kind: SourceKind.scheduleFile,
    label: 'Schedule file',
    options: const {'path': r'C:\schedules\today.csv'},
  );

  test('priorities follow the clock and roll over at midnight', () {
    fakeAsync((async) {
      final clock = async.getClock(DateTime(2026, 12, 23, 10));
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-23'] = [
          booking(
            'Science Hall 101',
            DateTime(2026, 12, 23, 9),
            DateTime(2026, 12, 23, 11),
          ),
        ]
        ..byDay['2026-12-24'] = [
          booking(
            'SCI 102',
            DateTime(2026, 12, 24, 8),
            DateTime(2026, 12, 24, 9),
          ),
        ];
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: clock,
      );
      service.start();
      async.flushMicrotasks();

      Priority level(String room) =>
          service.latest!.priorities[room]!.effectivePriority;

      expect(service.latest!.scheduleAvailable, isTrue);
      expect(service.latest!.entries.single.roomId, 'sci-101');
      expect(level('sci-101'), Priority.p1);
      expect(level('sci-102'), Priority.p5);

      // 15 minutes left at 10:45: P2 exactly then.
      async.elapse(const Duration(minutes: 44, seconds: 59));
      expect(level('sci-101'), Priority.p1);
      async.elapse(const Duration(seconds: 1));
      expect(level('sci-101'), Priority.p2);
      async.elapse(const Duration(minutes: 15));
      expect(level('sci-101'), Priority.p5, reason: 'class over at 11:00');

      // Midnight: the new day's schedule is read. The 22nd was read once
      // at start, for bookings running past midnight; the 23rd was read
      // by this service, so the rollover does not read it again.
      async.elapse(const Duration(hours: 13));
      expect(service.latest!.day, DateTime(2026, 12, 24));
      expect(file.requests.map((d) => (d.month, d.day)).toSet(), {
        (12, 22),
        (12, 23),
        (12, 24),
      });
      expect(file.requests.where((d) => d.day == 22), hasLength(1));
      expect(level('sci-102'), Priority.p4, reason: 'later today');
      expect(level('sci-101'), Priority.p5);

      // The entries were saved for each day.
      List<ScheduleEntry>? saved;
      store.loadScheduleEntries(DateTime(2026, 12, 24)).then((e) => saved = e);
      async.flushMicrotasks();
      expect(saved!.single.locationText, 'SCI 102');

      service.dispose();
      async.flushMicrotasks();
    });
  });

  test('without a schedule source, rooms are Unknown', () {
    fakeAsync((async) {
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 10)),
      );
      service.start();
      async.flushMicrotasks();
      final p = service.latest!.priorities['sci-101']!;
      expect(p.priority, Priority.unknown);
      expect(service.priorityFor('sci-101').priority, Priority.unknown);
      service.dispose();
      async.flushMicrotasks();
    });
  });

  test('a failing source keeps the entries read earlier today', () {
    fakeAsync((async) {
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-23'] = [
          booking(
            'SCI 101',
            DateTime(2026, 12, 23, 9),
            DateTime(2026, 12, 23, 12),
          ),
        ];
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 10)),
      );
      service.start();
      async.flushMicrotasks();
      file.fail = SourceUnreachableException('Could not read the file.');
      async.elapse(const Duration(hours: 1)); // the next read fails
      expect(service.latest!.health['file']!.status, SourceStatus.unreachable);
      expect(service.latest!.entries, hasLength(1));
      expect(
        service.latest!.priorities['sci-101']!.effectivePriority,
        Priority.p1,
      );
      service.dispose();
      async.flushMicrotasks();
    });
  });

  test('a read still running at midnight is followed by a read of the new '
      'day at once', () {
    fakeAsync((async) {
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-24'] = [
          booking(
            'SCI 102',
            DateTime(2026, 12, 24, 8),
            DateTime(2026, 12, 24, 9),
          ),
        ]
        ..hold = Completer<void>();
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 23, 59)),
      );
      service.start();
      async.flushMicrotasks();
      expect(file.requests, hasLength(1), reason: 'the 23rd, still running');

      async.elapse(const Duration(minutes: 2)); // past midnight
      expect(service.latest!.day, DateTime(2026, 12, 24));
      file.hold!.complete();
      file.hold = null;
      async.elapse(const Duration(seconds: 1));

      // The 23rd's read was dropped, so it is read again afterwards for
      // bookings running past midnight.
      expect(file.requests, [
        DateTime(2026, 12, 23),
        DateTime(2026, 12, 24),
        DateTime(2026, 12, 23),
      ]);
      expect(service.latest!.entries.single.locationText, 'SCI 102');
      service.dispose();
      async.flushMicrotasks();
    });
  });

  test('after a restart with the source down, rooms keep the saved schedule '
      'and its age', () {
    fakeAsync((async) {
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-23'] = [
          booking(
            'SCI 101',
            DateTime(2026, 12, 23, 9),
            DateTime(2026, 12, 23, 12),
          ),
        ];
      final readAt = DateTime(2026, 12, 23, 8);
      final first = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(readAt),
      );
      first.start();
      async.flushMicrotasks();
      expect(first.latest!.scheduleAsOf, readAt);
      expect(first.latest!.usingSavedSchedule, isFalse);
      first.dispose();
      async.flushMicrotasks();

      // Two hours later the app starts again and the source is down.
      final down = FakeScheduleSource('file')
        ..fail = SourceUnreachableException('Could not connect.');
      final again = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': down}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 10)),
      );
      again.start();
      async.flushMicrotasks();
      final snap = again.latest!;
      expect(snap.health['file']!.status, SourceStatus.unreachable);
      expect(
        snap.health['file']!.lastSuccess!.isAtSameMomentAs(readAt),
        isTrue,
      );
      expect(snap.scheduleAvailable, isTrue);
      expect(snap.usingSavedSchedule, isTrue);
      expect(snap.scheduleAsOf!.isAtSameMomentAs(readAt), isTrue);
      expect(snap.priorities['sci-101']!.effectivePriority, Priority.p1);
      again.dispose();
      async.flushMicrotasks();
    });
  });

  test('a booking that started the day before and runs past midnight is '
      'read once a day', () {
    fakeAsync((async) {
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-22'] = [
          booking(
            'SCI 101',
            DateTime(2026, 12, 22, 22),
            DateTime(2026, 12, 23, 2),
          ),
          booking(
            'SCI 102',
            DateTime(2026, 12, 22, 20),
            DateTime(2026, 12, 22, 21),
          ),
        ]
        ..byDay['2026-12-23'] = [
          // A calendar that lists bookings overlapping the day sends the
          // overnight one again; it counts once.
          booking(
            'SCI 101',
            DateTime(2026, 12, 22, 22),
            DateTime(2026, 12, 23, 2),
          ),
          booking(
            'SCI 103',
            DateTime(2026, 12, 23, 9),
            DateTime(2026, 12, 23, 10),
          ),
        ];
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 1)),
      );
      service.start();
      async.flushMicrotasks();

      final rooms = service.latest!.entries.map((e) => e.roomId).toList();
      expect(rooms..sort(), ['sci-101', 'sci-103']);
      expect(
        service.latest!.priorities['sci-101']!.effectivePriority,
        Priority.p1,
        reason: 'in session until 02:00',
      );
      expect(file.requests, [DateTime(2026, 12, 23), DateTime(2026, 12, 22)]);

      async.elapse(const Duration(hours: 2)); // more reads of today only
      expect(
        file.requests.where((d) => d == DateTime(2026, 12, 22)),
        hasLength(1),
      );
      service.dispose();
      async.flushMicrotasks();
    });
  });

  test('at midnight a booking running past it stays, without another read '
      'of the day before', () {
    fakeAsync((async) {
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-23'] = [
          booking(
            'SCI 104',
            DateTime(2026, 12, 23, 23),
            DateTime(2026, 12, 24, 1),
          ),
        ];
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 23, 30)),
      );
      service.start();
      async.flushMicrotasks();
      final before = file.requests.length;

      async.elapse(const Duration(minutes: 40)); // 00:10 on the 24th
      expect(service.latest!.day, DateTime(2026, 12, 24));
      expect(service.latest!.entries.single.roomId, 'sci-104');
      expect(
        service.latest!.priorities['sci-104']!.effectivePriority,
        Priority.p1,
      );
      expect(file.requests.skip(before), [DateTime(2026, 12, 24)]);

      async.elapse(const Duration(hours: 1)); // 01:10: the booking is over
      expect(
        service.latest!.priorities['sci-104']!.effectivePriority,
        Priority.p5,
      );
      service.dispose();
      async.flushMicrotasks();
    });
  });
}
