import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The behaviour every [LocalStore] must have. Run against the encrypted
/// store and the in-memory store.
void runStoreContract(String name, Future<LocalStore> Function() open) {
  group('$name contract', () {
    late LocalStore store;
    setUp(() async => store = await open());
    tearDown(() => store.close());

    final t0 = DateTime.utc(2026, 12, 23, 15);

    test('config round trip', () async {
      expect(await store.loadConfig(), isNull);
      final config = AppConfig(
        campus: Campus(name: 'Tallowmere', center: const GeoPoint(45, -120)),
        buildings: [Building(id: 'sci', name: 'Science Hall', acronym: 'SCI')],
        rooms: [Room(id: 'sci-124', buildingId: 'sci', number: '124')],
      );
      await store.saveConfig(config);
      expect(await store.loadConfig(), config);
      final changed = config.copyWith(
        campus: config.campus!.copyWith(name: 'X'),
      );
      await store.saveConfig(changed);
      expect((await store.loadConfig())!.campus!.name, 'X');
    });

    test('devices keep manual flags and can be deleted', () async {
      final a = Device(
        id: 'dev-a',
        displayName: 'SCI 124 projector',
        identities: [
          DeviceIdentity(sourceId: 'gve', kind: SourceKind.gve, nativeId: '1'),
        ],
        roomId: 'sci-124',
        buildingId: 'sci',
        manualRoomAssignment: true,
        critical: true,
      );
      final b = Device(id: 'dev-b', displayName: 'B', retired: true);
      await store.saveDevices(upsert: [a, b]);
      expect(
        {for (final d in await store.loadDevices()) d.id: d},
        {'dev-a': a, 'dev-b': b},
      );
      await store.saveDevices(delete: ['dev-b']);
      expect(await store.loadDevices(), [a]);
    });

    test('observations keep the newest reading per identity', () async {
      Observation obs(DateTime at, ObservedState state) => Observation(
        sourceId: 'gve',
        nativeId: '1',
        state: state,
        observedAt: at,
      );
      final newer = obs(t0, ObservedState.offline);
      await store.saveObservations([newer]);
      await store.saveObservations([
        obs(t0.subtract(const Duration(minutes: 1)), ObservedState.online),
      ]);
      expect(await store.loadObservations(), [newer]);
      final newest = obs(
        t0.add(const Duration(minutes: 1)),
        ObservedState.online,
      );
      await store.saveObservations([newest]);
      expect(await store.loadObservations(), [newest]);
    });

    test('statuses and health round trip', () async {
      final status = FusedStatus(
        deviceId: 'dev-a',
        state: DeviceState.offline,
        since: t0,
        perSource: {
          'gve': Observation(
            sourceId: 'gve',
            nativeId: '1',
            state: ObservedState.offline,
            observedAt: t0,
          ),
        },
      );
      await store.saveStatuses(upsert: [status]);
      expect(await store.loadStatuses(), {'dev-a': status});
      await store.saveStatuses(delete: ['dev-a']);
      expect(await store.loadStatuses(), isEmpty);

      final health = SourceHealth(
        sourceId: 'gve',
        status: SourceStatus.unreachable,
        lastAttempt: t0,
        message: 'Could not connect.',
      );
      await store.saveSourceHealth(health);
      expect(await store.loadSourceHealth(), {'gve': health});
      await store.deleteSourceHealth('gve');
      expect(await store.loadSourceHealth(), isEmpty);
    });

    test('baselines keep every version', () async {
      final v1 = NetworkBaseline(id: 'b', label: 'AV', createdAt: t0);
      final v2 = NetworkBaseline(id: 'b', createdAt: t0, version: 2);
      await store.saveBaselineVersion(v2);
      await store.saveBaselineVersion(v1);
      expect(await store.loadBaselineVersions('b'), [v1, v2]);
      await store.deleteBaseline('b');
      expect(await store.loadBaselineVersions('b'), isEmpty);
    });

    test('schedule entries are stored per day and source', () async {
      final day = DateTime(2026, 12, 23, 9);
      ScheduleEntry entry(String source, int hour) => ScheduleEntry(
        sourceId: source,
        locationText: 'SCI 124',
        roomId: 'sci-124',
        start: DateTime(2026, 12, 23, hour),
        end: DateTime(2026, 12, 23, hour + 1),
        headcount: 30,
      );
      await store.replaceScheduleEntries(day, 'astra', [entry('astra', 9)]);
      await store.replaceScheduleEntries(day, 'file', [entry('file', 10)]);
      await store.replaceScheduleEntries(day, 'astra', [entry('astra', 11)]);
      final loaded = await store.loadScheduleEntries(day);
      expect(loaded.map((e) => (e.sourceId, e.start.toLocal().hour)).toSet(), {
        ('file', 10),
        ('astra', 11),
      });
      expect(
        await store.loadScheduleEntries(day.add(const Duration(days: 1))),
        isEmpty,
      );
    });

    test('review decisions round trip', () async {
      expect((await store.loadDecisions()).links, isEmpty);
      final decisions = ReviewDecisions(
        links: [
          ManualLink({'gve/1', 'avsm/x'}),
        ],
        splits: [
          ManualSplit({'gve/2', 'ping/10.0.0.2'}),
        ],
        rooms: [
          RoomAssignment(
            identityKeys: {'gve/3'},
            roomId: 'sci-124',
            buildingId: 'sci',
            decidedAt: t0,
          ),
        ],
      );
      await store.saveDecisions(decisions);
      final loaded = await store.loadDecisions();
      expect(loaded.links, decisions.links);
      expect(loaded.splits, decisions.splits);
      expect(loaded.rooms.single.identityKeys, {'gve/3'});
      expect(loaded.rooms.single.roomId, 'sci-124');
    });

    test('incidents and plans round trip', () async {
      final incident = IncidentActions.declare(
        id: 'inc-1',
        now: t0,
        offlineDeviceIds: {'dev-a'},
      ).withRoomWork(RoomWork(roomId: 'sci-124', updatedAt: t0));
      await store.saveIncident(incident);
      expect(await store.loadIncidents(), [incident]);

      final plan1 = const DispatchPlanner().plan(
        PlanInput(
          now: t0,
          technicians: const [],
          jobs: const [],
          buildings: const [],
        ),
      );
      final plan2 = const DispatchPlanner().plan(
        PlanInput(
          now: t0.add(const Duration(minutes: 5)),
          technicians: const [],
          jobs: const [],
          buildings: const [],
        ),
      );
      expect(await store.loadPlans('inc-1'), isNull);
      await store.savePlan('inc-1', plan1);
      await store.savePlan('inc-1', plan2);
      final plans = (await store.loadPlans('inc-1'))!;
      expect(plans.current.createdAt.toUtc(), plan2.createdAt.toUtc());
      expect(plans.previous!.createdAt.toUtc(), plan1.createdAt.toUtc());
    });

    test('deleting an incident removes it and its plans only', () async {
      Incident closed(String id) => IncidentActions.moveTo(
        IncidentActions.declare(id: id, now: t0, offlineDeviceIds: const {}),
        IncidentState.closed,
        now: t0.add(const Duration(hours: 1)),
      );
      final plan = const DispatchPlanner().plan(
        PlanInput(
          now: t0,
          technicians: const [],
          jobs: const [],
          buildings: const [],
        ),
      );
      await store.saveIncident(closed('gone'));
      await store.saveIncident(closed('kept'));
      await store.savePlan('gone', plan);
      await store.savePlan('gone', plan);
      await store.savePlan('kept', plan);

      await store.deleteIncident('gone');
      expect([for (final i in await store.loadIncidents()) i.id], ['kept']);
      expect(await store.loadPlans('gone'), isNull);
      expect(await store.loadPlans('kept'), isNotNull);

      // Deleting again, or an ID that never existed, does nothing.
      await store.deleteIncident('gone');
      await store.deleteIncident('never');
      expect(await store.loadIncidents(), hasLength(1));
    });

    test('templates are null until saved', () async {
      expect(await store.loadTemplates(), isNull);
      await store.saveTemplates(const []);
      expect(await store.loadTemplates(), isEmpty);
      await store.saveTemplates(MessageTemplate.defaults);
      expect(await store.loadTemplates(), MessageTemplate.defaults);
    });

    test('preferences are kept per group', () async {
      expect(await store.loadPreferences('ui'), isNull);
      await store.savePreferences('ui', {'theme': 'dark', 'scale': 1.5});
      await store.savePreferences('desktop', {'closeToTray': false});
      await store.savePreferences('ui', {'theme': 'light'});
      expect(await store.loadPreferences('ui'), {'theme': 'light'});
      expect(await store.loadPreferences('desktop'), {'closeToTray': false});
    });

    test('prune removes only what retention allows', () async {
      final now = DateTime(2026, 12, 23, 12);
      final oldClosed = IncidentActions.moveTo(
        IncidentActions.declare(
          id: 'old',
          now: now.subtract(const Duration(days: 40)),
          offlineDeviceIds: const {},
        ),
        IncidentState.closed,
        now: now.subtract(const Duration(days: 39)),
      );
      final recentClosed = IncidentActions.moveTo(
        IncidentActions.declare(
          id: 'recent',
          now: now.subtract(const Duration(days: 2)),
          offlineDeviceIds: const {},
        ),
        IncidentState.closed,
        now: now.subtract(const Duration(days: 1)),
      );
      final oldOpen = IncidentActions.declare(
        id: 'open',
        now: now.subtract(const Duration(days: 90)),
        offlineDeviceIds: const {},
      );
      for (final i in [oldClosed, recentClosed, oldOpen]) {
        await store.saveIncident(i);
      }
      await store.saveObservations([
        Observation(
          sourceId: 's',
          nativeId: 'old',
          state: ObservedState.online,
          observedAt: now.subtract(const Duration(days: 8)),
        ),
        Observation(
          sourceId: 's',
          nativeId: 'new',
          state: ObservedState.online,
          observedAt: now.subtract(const Duration(days: 1)),
        ),
      ]);
      ScheduleEntry entry(DateTime day) => ScheduleEntry(
        sourceId: 'f',
        locationText: 'X 1',
        start: day,
        end: day.add(const Duration(hours: 1)),
      );
      for (final back in [0, 1, 2, 5]) {
        final day = DateTime(2026, 12, 23 - back, 9);
        await store.replaceScheduleEntries(day, 'f', [entry(day)]);
      }

      final report = await store.prune(
        const RetentionSettings(
          incidentDays: 30,
          observationDays: 7,
          scheduleDays: 2,
        ),
        now,
      );
      expect(report.incidents, 1);
      expect(report.observations, 1);
      expect(report.scheduleEntries, 2);
      expect((await store.loadIncidents()).map((i) => i.id).toSet(), {
        'recent',
        'open',
      });
      expect((await store.loadObservations()).single.nativeId, 'new');
      expect(
        await store.loadScheduleEntries(DateTime(2026, 12, 23)),
        hasLength(1),
      );
      expect(
        await store.loadScheduleEntries(DateTime(2026, 12, 22)),
        hasLength(1),
      );
      expect(await store.loadScheduleEntries(DateTime(2026, 12, 21)), isEmpty);
    });
  });
}
