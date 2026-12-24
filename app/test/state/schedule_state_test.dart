import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/schedule_service.dart';
import 'package:av_disaster_response/state/schedule_state.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

void main() {
  final fileSource = SourceConfig(
    id: 'file',
    kind: SourceKind.scheduleFile,
    label: 'Schedule file',
    options: const {'path': r'C:\schedules\today.csv'},
  );

  test('shows the saved schedule and its age while the source is down, and '
      'holds still while updates are paused', () {
    fakeAsync((async) {
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [fileSource]), force: true);
      async.flushMicrotasks();
      final readAt = DateTime(2026, 12, 23, 8);
      final file = FakeScheduleSource('file')
        ..byDay['2026-12-23'] = [
          ScheduleEntry(
            sourceId: 'file',
            locationText: 'SCI 101',
            start: DateTime(2026, 12, 23, 9),
            end: DateTime(2026, 12, 23, 12),
            eventType: 'Class',
          ),
        ];
      final first = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': file}),
        config: config,
        clock: async.getClock(readAt),
      );
      first.start();
      async.flushMicrotasks();
      first.dispose();
      async.flushMicrotasks();

      final down = FakeScheduleSource('file')
        ..fail = SourceUnreachableException('Could not connect.');
      final service = ScheduleService(
        store: store,
        registry: fakeRegistry(schedules: {'file': down}),
        config: config,
        clock: async.getClock(DateTime(2026, 12, 23, 10)),
      );
      final state = ScheduleState(schedule: service);
      var notified = 0;
      state.addListener(() => notified++);
      service.start();
      async.flushMicrotasks();
      state.start();
      async.flushMicrotasks();

      expect(state.usingSavedSchedule, isTrue);
      expect(state.scheduleAsOf!.isAtSameMomentAs(readAt), isTrue);
      expect(state.scheduleAvailable, isTrue);
      expect(state.priorityFor('sci-101').effectivePriority, Priority.p1);

      // Paused: the service keeps computing, the state holds still.
      state.updatesPaused = true;
      final shown = state.snapshot;
      async.elapse(const Duration(minutes: 5));
      expect(state.snapshot, same(shown));
      state.updatesPaused = false;
      expect(state.snapshot, isNot(same(shown)));
      expect(state.usingSavedSchedule, isTrue);
      expect(notified, greaterThan(0));

      state.dispose();
      service.dispose();
      async.flushMicrotasks();
      // Nothing is sent to a disposed state.
      expect(() => state.updatesPaused = true, returnsNormally);
    });
  });
}
