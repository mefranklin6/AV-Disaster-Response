import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/change_feed.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/incident_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:av_disaster_response/services/schedule_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

void main() {
  test('suggestion -> confirm -> plan -> mark done -> replan -> close', () {
    fakeAsync((async) {
      final clock = async.getClock(start);
      final gve = FakeDeviceSource('gve', clock: clock.now);
      for (var n = 101; n <= 106; n++) {
        gve.devices['g$n'] = 'SCI $n';
      }
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [gveConfig()]), force: true);
      async.flushMicrotasks();
      final feed = ChangeFeed(clock: clock);
      final summaries = <ChangeSummary>[];
      feed.summaries.listen(summaries.add);
      final registry = fakeRegistry(devices: {'gve': gve});
      final monitor = MonitorService(
        store: store,
        registry: registry,
        config: config,
        changes: feed,
        clock: clock,
      );
      final schedule = ScheduleService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      var ids = 0;
      final incidents = IncidentService(
        store: store,
        config: config,
        monitor: monitor,
        schedule: schedule,
        changes: feed,
        clock: clock,
        newId: () => 'inc-${++ids}',
      );
      final suggested = <DetectionResult>[];
      incidents.suggestions.listen(suggested.add);
      schedule.start();
      incidents.start();
      monitor.start();
      async.flushMicrotasks();

      // Every device goes offline; two polls confirm it.
      async.elapse(const Duration(minutes: 2));
      for (final id in gve.devices.keys) {
        gve.states[id] = ObservedState.offline;
      }
      async.elapse(const Duration(minutes: 4));
      expect(suggested, hasLength(1));
      expect(incidents.latest.suggestion, isNotNull);
      expect(incidents.current, isNull, reason: 'never opened by itself');

      // Confirm.
      Incident? opened;
      incidents.confirmSuggestion().then((i) => opened = i);
      async.flushMicrotasks();
      expect(opened!.state, IncidentState.active);
      expect(opened!.affectedDeviceIds, hasLength(6));
      expect(incidents.latest.suggestion, isNull);
      expect(monitor.incidentMode, isTrue);
      final polls = gve.polls;
      async.elapse(const Duration(seconds: 30));
      expect(gve.polls, polls + 1, reason: 'incident polling interval');

      // Two technicians, then a plan.
      unawaited(incidents.setTechnicianCount(2));
      async.flushMicrotasks();
      expect(incidents.current!.technicians.map((t) => t.label), [
        'Tech 1',
        'Tech 2',
      ]);
      // The same count again (Enter, then focus loss) changes nothing.
      unawaited(incidents.setTechnicianCount(2));
      async.flushMicrotasks();
      expect(
        incidents.current!.timeline.where(
          (e) => e.text == 'Technicians on duty: 2.',
        ),
        hasLength(1),
      );
      Plan? plan1;
      incidents.replan().then((p) => plan1 = p);
      async.flushMicrotasks();
      final planned1 = {
        for (final r in plan1!.routes) ...r.rooms.map((x) => x.roomId),
      };
      expect(planned1, {for (var n = 101; n <= 106; n++) 'sci-$n'});
      expect(incidents.current!.roomWork.values.map((w) => w.state).toSet(), {
        RoomWorkState.assigned,
      });
      expect(incidents.latest.runSheets, isNotEmpty);
      expect(
        incidents.latest.runSheets.values.join(),
        contains('Science Hall'),
      );

      // One room is done; replanning drops it and keeps the old plan.
      final techFor101 = plan1!.assignments['sci-101']!;
      unawaited(incidents.updateRoom('sci-101', RoomWorkState.done));
      async.flushMicrotasks();
      expect(
        incidents.current!.technicians
            .firstWhere((t) => t.id == techFor101)
            .currentBuildingId,
        'sci',
      );
      Plan? plan2;
      incidents.replan().then((p) => plan2 = p);
      async.flushMicrotasks();
      final planned2 = {
        for (final r in plan2!.routes) ...r.rooms.map((x) => x.roomId),
      };
      expect(planned2, planned1.difference({'sci-101'}));
      expect(incidents.latest.plans!.previous, isNotNull);

      // Drafts and the after-action report hold no secrets or names.
      List<MessageDraft>? drafts;
      incidents.drafts().then((d) => drafts = d);
      async.flushMicrotasks();
      expect(drafts, hasLength(MessageTemplate.defaults.length));
      expect(drafts!.first.message.text, contains('Science Hall'));

      unawaited(incidents.moveTo(IncidentState.closed));
      async.flushMicrotasks();
      expect(incidents.current, isNull);
      expect(monitor.incidentMode, isFalse);
      String? report;
      incidents.exportAfterAction('inc-1').then((r) => report = r);
      async.flushMicrotasks();
      expect(report, contains('Closed'));
      expect(report, isNot(contains('Tech 1')), reason: 'labels hidden');

      async.elapse(const Duration(seconds: 10));
      expect(summaries.any((s) => s.incidentsOpened == 1), isTrue);

      incidents.dispose();
      schedule.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('a declared incident covers the devices offline now', () {
    fakeAsync((async) {
      final clock = async.getClock(start);
      final gve = FakeDeviceSource('gve', clock: clock.now)
        ..devices.addAll({'a': 'LIB 101', 'b': 'LIB 102'})
        ..states['a'] = ObservedState.offline;
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [gveConfig()]), force: true);
      async.flushMicrotasks();
      final registry = fakeRegistry(devices: {'gve': gve});
      final monitor = MonitorService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final schedule = ScheduleService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final incidents = IncidentService(
        store: store,
        config: config,
        monitor: monitor,
        schedule: schedule,
        clock: clock,
      );
      schedule.start();
      incidents.start();
      monitor.start();
      async.flushMicrotasks();
      Incident? declared;
      incidents.declare().then((i) => declared = i);
      async.flushMicrotasks();
      expect(declared!.trigger, isA<ManualTrigger>());
      final offline = monitor.latest!.devices
          .where((d) => d.roomId == 'lib-101')
          .map((d) => d.id)
          .toSet();
      expect(declared!.affectedDeviceIds, offline);
      incidents.dispose();
      schedule.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('a room in progress plans only the minutes left, from its start', () {
    fakeAsync((async) {
      final clock = async.getClock(start);
      final gve = FakeDeviceSource('gve', clock: clock.now)
        ..devices.addAll({'a': 'LIB 101'})
        ..states['a'] = ObservedState.offline;
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [gveConfig()]), force: true);
      async.flushMicrotasks();
      final registry = fakeRegistry(devices: {'gve': gve});
      final monitor = MonitorService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final schedule = ScheduleService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final incidents = IncidentService(
        store: store,
        config: config,
        monitor: monitor,
        schedule: schedule,
        clock: clock,
      );
      schedule.start();
      incidents.start();
      monitor.start();
      async.flushMicrotasks();
      unawaited(incidents.declare());
      async.flushMicrotasks();
      final began = clock.now();
      unawaited(incidents.updateRoom('lib-101', RoomWorkState.inProgress));
      async.elapse(const Duration(minutes: 10));
      // Editing the note keeps the start.
      unawaited(
        incidents.updateRoom(
          'lib-101',
          RoomWorkState.inProgress,
          note: 'Projector lamp',
        ),
      );
      async.flushMicrotasks();
      final work = incidents.current!.roomWork['lib-101']!;
      expect(work.startedAt, began);
      final job = incidents
          .buildJobs(incidents.current!)
          .firstWhere((j) => j.roomId == 'lib-101');
      expect(job.startedAt, began);
      expect(
        job.minutesLeftAt(clock.now()),
        lessThan(job.serviceMinutes),
        reason: 'ten minutes are already spent',
      );

      // Any other state clears the start.
      unawaited(incidents.updateRoom('lib-101', RoomWorkState.blocked));
      async.flushMicrotasks();
      expect(incidents.current!.roomWork['lib-101']!.startedAt, isNull);
      incidents.dispose();
      schedule.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('rooms a new plan gives to nobody go back to pending', () {
    fakeAsync((async) {
      final clock = async.getClock(start);
      final gve = FakeDeviceSource('gve', clock: clock.now)
        ..devices.addAll({'a': 'LIB 101', 'b': 'LIB 102'})
        ..states.addAll({
          'a': ObservedState.offline,
          'b': ObservedState.offline,
        });
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(testCampus(sources: [gveConfig()]), force: true);
      async.flushMicrotasks();
      final registry = fakeRegistry(devices: {'gve': gve});
      final monitor = MonitorService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final schedule = ScheduleService(
        store: store,
        registry: registry,
        config: config,
        clock: clock,
      );
      final incidents = IncidentService(
        store: store,
        config: config,
        monitor: monitor,
        schedule: schedule,
        clock: clock,
      );
      schedule.start();
      incidents.start();
      monitor.start();
      async.flushMicrotasks();
      unawaited(incidents.declare());
      unawaited(incidents.setTechnicianCount(1));
      unawaited(incidents.replan());
      async.flushMicrotasks();
      expect(incidents.current!.roomWork.values.map((w) => w.state).toSet(), {
        RoomWorkState.assigned,
      });

      unawaited(incidents.setTechnicianCount(0));
      Plan? plan;
      incidents.replan().then((p) => plan = p);
      async.flushMicrotasks();
      expect(plan!.unassigned, hasLength(2));
      final work = incidents.current!.roomWork.values;
      expect(work.map((w) => w.state).toSet(), {RoomWorkState.pending});
      expect(work.map((w) => w.technicianId).toSet(), {null});
      incidents.dispose();
      schedule.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });
}
