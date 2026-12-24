import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/incident_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:av_disaster_response/services/schedule_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final DateTime now = DateTime(2026, 12, 23, 10);

Incident closedAt(String id, DateTime closed) => IncidentActions.moveTo(
  IncidentActions.declare(
    id: id,
    now: closed.subtract(const Duration(hours: 2)),
    offlineDeviceIds: const {},
  ),
  IncidentState.closed,
  now: closed,
);

typedef _Parts = ({
  MemoryLocalStore store,
  IncidentService incidents,
  MonitorService monitor,
  ScheduleService schedule,
});

/// The service over a memory store holding [stored], started but with no
/// polling (the monitor is never started).
Future<_Parts> _open(List<Incident> stored) async {
  final store = MemoryLocalStore();
  for (final i in stored) {
    await store.saveIncident(i);
  }
  final config = ConfigService(store);
  await config.save(testCampus(), force: true);
  final registry = fakeRegistry();
  final clock = Clock.fixed(now);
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
  await incidents.start();
  addTearDown(() async {
    await incidents.dispose();
    await schedule.dispose();
    await monitor.dispose();
  });
  return (
    store: store,
    incidents: incidents,
    monitor: monitor,
    schedule: schedule,
  );
}

List<String> _ids(List<Incident> incidents) => [
  for (final i in incidents) i.id,
];

void main() {
  group('deleteIncident', () {
    test(
      'removes a closed incident and its plans from store and history',
      () async {
        final old = closedAt('old', now.subtract(const Duration(days: 3)));
        final recent = closedAt(
          'recent',
          now.subtract(const Duration(days: 1)),
        );
        final p = await _open([old, recent]);
        await p.store.savePlan(
          'old',
          const DispatchPlanner().plan(
            PlanInput(
              now: now,
              technicians: const [],
              jobs: const [],
              buildings: const [],
            ),
          ),
        );
        expect(_ids(p.incidents.latest.history), ['recent', 'old']);

        final published = p.incidents.snapshots.first;
        await p.incidents.deleteIncident('old');

        expect(_ids((await published).history), ['recent']);
        expect(_ids(p.incidents.latest.history), ['recent']);
        expect(_ids(await p.store.loadIncidents()), ['recent']);
        expect(await p.store.loadPlans('old'), isNull);
      },
    );

    test('refuses the open incident with a plain message', () async {
      final p = await _open([]);
      final open = await p.incidents.declare();

      await expectLater(
        p.incidents.deleteIncident(open.id),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Close the incident before deleting it.',
          ),
        ),
      );
      expect(_ids(await p.store.loadIncidents()), [open.id]);
      expect(p.incidents.current?.id, open.id);

      // Once closed it can go.
      await p.incidents.moveTo(IncidentState.closed);
      await p.incidents.deleteIncident(open.id);
      expect(p.incidents.latest.history, isEmpty);
      expect(await p.store.loadIncidents(), isEmpty);
    });
  });

  test('reloadHistory drops incidents the retention prune removed', () async {
    final expired = closedAt('expired', now.subtract(const Duration(days: 40)));
    final kept = closedAt('kept', now.subtract(const Duration(days: 2)));
    final p = await _open([expired, kept]);
    expect(_ids(p.incidents.latest.history), ['kept', 'expired']);

    final report = await p.store.prune(
      const RetentionSettings(incidentDays: 30),
      now,
    );
    expect(report.incidents, 1);
    // The service still shows it until it reloads.
    expect(_ids(p.incidents.latest.history), ['kept', 'expired']);

    await p.incidents.reloadHistory();
    expect(_ids(p.incidents.latest.history), ['kept']);
  });

  test('setKind writes the kind in plain words on the timeline', () async {
    final p = await _open([]);
    await p.incidents.declare();
    await p.incidents.setKind(IncidentKind.dataSource);
    await p.incidents.setKind(IncidentKind.unspecified);

    final texts = [for (final e in p.incidents.current!.timeline) e.text];
    expect(texts, contains('Kind set to Data source.'));
    expect(texts, contains('Kind set to Not sure.'));
    expect(texts.where((t) => t.contains('dataSource')), isEmpty);
  });

  test('incidentKindLabel gives every kind a plain word', () {
    for (final kind in IncidentKind.values) {
      final label = incidentKindLabel(kind);
      expect(label, isNot(kind.name), reason: '$kind');
      expect(label, matches(RegExp(r'^[A-Z][a-z]+( [a-z]+)?$')));
    }
  });
}
