import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

final DateTime t0 = DateTime(2026, 12, 20, 9);

final Incident closed = IncidentActions.moveTo(
  IncidentActions.declare(id: 'closed', now: t0, offlineDeviceIds: const {}),
  IncidentState.closed,
  now: t0.add(const Duration(hours: 2)),
);

Plan emptyPlan(DateTime at) => const DispatchPlanner().plan(
  PlanInput(
    now: at,
    technicians: const [],
    jobs: const [],
    buildings: const [],
  ),
);

/// Services and state over a memory store holding [closed] and its plan,
/// with incidents started but nothing polling.
Future<(AppServices, MemoryLocalStore)> _open() async {
  final store = MemoryLocalStore();
  await store.saveConfig(testCampus());
  await store.saveIncident(closed);
  await store.savePlan(closed.id, emptyPlan(t0));
  final app = await AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: fakeRegistry(),
    ouiDirectory: Directory.systemTemp,
  );
  await app.incidents.start();
  app.incident.start();
  addTearDown(app.dispose);
  return (app, store);
}

void main() {
  test('deleteIncident removes a closed incident from the history', () async {
    final (app, store) = await _open();
    final state = app.incident;
    expect(state.history.map((i) => i.id), [closed.id]);
    var notified = 0;
    state.addListener(() => notified++);

    await state.deleteIncident(closed.id);
    // The service publishes asynchronously.
    await pumpEventQueue();

    expect(state.history, isEmpty);
    expect(state.lastError, isNull);
    expect(notified, greaterThan(0));
    expect(await store.loadIncidents(), isEmpty);
    expect(await store.loadPlans(closed.id), isNull);
  });

  test('deleteIncident rethrows for the open incident and says why', () async {
    final (app, store) = await _open();
    final state = app.incident;
    final open = await state.declare();

    await expectLater(state.deleteIncident(open.id), throwsStateError);
    expect(state.lastError, 'The incident was not deleted.');
    expect(state.busy, isFalse);
    expect((await store.loadIncidents()).map((i) => i.id), contains(open.id));
  });

  test('loadPlans reads the open incident from the service and a past one '
      'from the store', () async {
    final (app, _) = await _open();
    final state = app.incident;
    final past = await state.loadPlans(closed.id);
    expect(past!.current.createdAt.toUtc(), t0.toUtc());
    expect(await state.loadPlans('none'), isNull);

    final open = await state.declare();
    expect(await state.loadPlans(open.id), isNull);
    final plan = await state.replan();
    await pumpEventQueue();
    final current = await state.loadPlans(open.id);
    expect(identical(current, state.plans), isTrue);
    expect(current!.current, same(plan));
  });
}
