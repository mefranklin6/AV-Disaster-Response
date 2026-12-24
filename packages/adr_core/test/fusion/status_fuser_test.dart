import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime now = DateTime.utc(2026, 9, 1, 13, 5);

DeviceIdentity gveId(String id) =>
    DeviceIdentity(sourceId: 'gve-main', kind: SourceKind.gve, nativeId: id);

DeviceIdentity pingId(String ip) => DeviceIdentity(
  sourceId: 'ping-lab',
  kind: SourceKind.ping,
  nativeId: ip,
  ip: ip,
);

DeviceIdentity avsmId(String id) =>
    DeviceIdentity(sourceId: 'avsm', kind: SourceKind.avsm, nativeId: id);

Observation obs(
  DeviceIdentity identity,
  ObservedState state, {
  Duration age = Duration.zero,
  String? detail,
}) => Observation(
  sourceId: identity.sourceId,
  nativeId: identity.nativeId,
  state: state,
  observedAt: now.subtract(age),
  detail: detail,
);

SourceHealth health(String sourceId, [SourceStatus status = SourceStatus.ok]) =>
    SourceHealth(sourceId: sourceId, status: status);

final gve = gveId('1042');
final ping = pingId('10.20.1.15');
final av = avsmId('SCI-124/Projector 1');
final device = Device(
  id: 'dev-1',
  displayName: 'SCI 124 Projector',
  identities: [gve, ping, av],
);

final allOk = {
  'gve-main': health('gve-main'),
  'ping-lab': health('ping-lab'),
  'avsm': health('avsm'),
};

const fuser = StatusFuser();

FusedStatus fuseOne(
  List<Observation> observations, {
  Map<String, SourceHealth>? sources,
  Map<String, FusedStatus> previous = const {},
  bool incident = false,
  Device? subject,
}) => fuser.fuse(
  devices: [subject ?? device],
  observations: observations,
  sourceHealth: sources ?? allOk,
  previous: previous,
  now: now,
  incident: incident,
)[(subject ?? device).id]!;

void main() {
  group('combined state', () {
    test('no readings is unknown', () {
      final status = fuseOne([]);
      expect(status.state, DeviceState.unknown);
      expect(status.perSource, isEmpty);
      expect(status.since, now);
    });

    test('all online is online', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.online),
          obs(ping, ObservedState.online),
        ]).state,
        DeviceState.online,
      );
    });

    test('all offline is offline', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.offline),
          obs(ping, ObservedState.offline),
        ]).state,
        DeviceState.offline,
      );
    });

    test('online and offline is a conflict', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.online),
          obs(ping, ObservedState.offline),
        ]).state,
        DeviceState.conflict,
      );
    });

    test('degraded with no offline is degraded', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.degraded, detail: 'Lamp fault'),
          obs(ping, ObservedState.online),
        ]).state,
        DeviceState.degraded,
      );
      expect(
        fuseOne([obs(gve, ObservedState.degraded)]).state,
        DeviceState.degraded,
      );
    });

    test('degraded with offline is a conflict', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.degraded),
          obs(ping, ObservedState.offline),
        ]).state,
        DeviceState.conflict,
      );
    });

    test('an unknown reading does not count', () {
      final status = fuseOne([
        obs(gve, ObservedState.unknown),
        obs(ping, ObservedState.offline),
      ]);
      expect(status.state, DeviceState.offline);
      expect(status.perSource['gve-main']!.state, ObservedState.unknown);
    });

    test('combine covers every mix', () {
      const on = ObservedState.online;
      const off = ObservedState.offline;
      const deg = ObservedState.degraded;
      const unk = ObservedState.unknown;
      expect(StatusFuser.combine([]), DeviceState.unknown);
      expect(StatusFuser.combine([unk]), DeviceState.unknown);
      expect(StatusFuser.combine([on, on]), DeviceState.online);
      expect(StatusFuser.combine([off]), DeviceState.offline);
      expect(StatusFuser.combine([on, off]), DeviceState.conflict);
      expect(StatusFuser.combine([on, deg]), DeviceState.degraded);
      expect(StatusFuser.combine([deg, off]), DeviceState.conflict);
      expect(StatusFuser.combine([on, deg, off]), DeviceState.conflict);
    });
  });

  group('source health', () {
    for (final status in [
      SourceStatus.unreachable,
      SourceStatus.authFailed,
      SourceStatus.misconfigured,
      SourceStatus.disabled,
      SourceStatus.neverRun,
    ]) {
      test('a ${status.name} source gives unknown, never offline', () {
        final fused = fuseOne(
          [obs(gve, ObservedState.offline)],
          sources: {...allOk, 'gve-main': health('gve-main', status)},
        );
        expect(fused.state, DeviceState.unknown);
        final reading = fused.perSource['gve-main']!;
        expect(reading.state, ObservedState.unknown);
        expect(reading.observedAt, now);
        expect(reading.detail, contains('last reading was offline'));
      });
    }

    test('a source with no health record does not count', () {
      final fused = fuseOne(
        [obs(gve, ObservedState.offline)],
        sources: {'ping-lab': health('ping-lab')},
      );
      expect(fused.state, DeviceState.unknown);
      expect(
        fused.perSource['gve-main']!.detail,
        'Source has no health record; last reading was offline.',
      );
    });

    test('a degraded source still counts', () {
      final fused = fuseOne(
        [obs(gve, ObservedState.offline)],
        sources: {'gve-main': health('gve-main', SourceStatus.degraded)},
      );
      expect(fused.state, DeviceState.offline);
    });

    test('a down source cannot outvote a usable one', () {
      final fused = fuseOne(
        [obs(gve, ObservedState.offline), obs(ping, ObservedState.online)],
        sources: {
          ...allOk,
          'gve-main': health('gve-main', SourceStatus.unreachable),
        },
      );
      expect(fused.state, DeviceState.online);
      expect(fused.perSource['ping-lab']!.state, ObservedState.online);
    });
  });

  group('staleness', () {
    // GVE polls every 2 min normally and every 30 s in an incident; data
    // is stale after 3 missed polls.
    test('a stale reading is unknown', () {
      final fused = fuseOne([
        obs(gve, ObservedState.offline, age: const Duration(minutes: 7)),
      ]);
      expect(fused.state, DeviceState.unknown);
      expect(
        fused.perSource['gve-main']!.detail,
        'Last reading (offline) is 7 min old.',
      );
    });

    test('a reading at the limit is still fresh', () {
      expect(
        fuseOne([
          obs(gve, ObservedState.offline, age: const Duration(minutes: 6)),
        ]).state,
        DeviceState.offline,
      );
    });

    test('incident intervals tighten the limit', () {
      final reading = obs(
        gve,
        ObservedState.offline,
        age: const Duration(minutes: 2),
      );
      expect(fuseOne([reading]).state, DeviceState.offline);
      expect(fuseOne([reading], incident: true).state, DeviceState.unknown);
    });

    test('staleness uses each identity kind', () {
      // Ping polls every 5 min, so 10 minutes is fresh for ping but stale
      // for GVE.
      final fused = fuseOne([
        obs(gve, ObservedState.online, age: const Duration(minutes: 10)),
        obs(ping, ObservedState.offline, age: const Duration(minutes: 10)),
      ]);
      expect(fused.state, DeviceState.offline);
    });

    test('custom polling settings apply', () {
      final status = fuser.fuse(
        devices: [device],
        observations: [
          obs(gve, ObservedState.offline, age: const Duration(minutes: 2)),
        ],
        sourceHealth: allOk,
        now: now,
        polling: const PollingSettings(staleAfterMissedPolls: 1),
      )[device.id]!;
      expect(status.state, DeviceState.offline);
      final stale = fuser.fuse(
        devices: [device],
        observations: [
          obs(gve, ObservedState.offline, age: const Duration(minutes: 3)),
        ],
        sourceHealth: allOk,
        now: now,
        polling: const PollingSettings(staleAfterMissedPolls: 1),
      )[device.id]!;
      expect(stale.state, DeviceState.unknown);
    });
  });

  group('readings', () {
    test('the latest reading per identity wins', () {
      final fused = fuseOne([
        obs(gve, ObservedState.online),
        obs(gve, ObservedState.offline, age: const Duration(minutes: 1)),
      ]);
      expect(fused.state, DeviceState.online);
    });

    test('the latest identity per source fills perSource', () {
      final second = gveId('2000');
      final twoGve = Device(
        id: 'dev-2',
        displayName: 'Two GVE identities',
        identities: [gve, second],
      );
      final fused = fuseOne([
        obs(gve, ObservedState.online, age: const Duration(minutes: 1)),
        obs(second, ObservedState.offline),
      ], subject: twoGve);
      expect(fused.perSource.keys, ['gve-main']);
      expect(fused.perSource['gve-main']!.nativeId, '2000');
      expect(fused.state, DeviceState.offline);
    });

    test('vendor detail is kept for counting readings', () {
      final fused = fuseOne([
        obs(gve, ObservedState.degraded, detail: 'Lamp fault'),
      ]);
      expect(fused.perSource['gve-main']!.detail, 'Lamp fault');
    });

    test('readings for unknown identities are ignored', () {
      final fused = fuseOne([
        obs(gveId('9999'), ObservedState.offline),
        obs(ping, ObservedState.online),
      ]);
      expect(fused.state, DeviceState.online);
    });
  });

  test('retired devices get no status', () {
    final result = fuser.fuse(
      devices: [device.copyWith(retired: true)],
      observations: [obs(gve, ObservedState.offline)],
      sourceHealth: allOk,
      now: now,
    );
    expect(result, isEmpty);
  });

  group('since', () {
    final earlier = now.subtract(const Duration(hours: 1));

    test('is kept while the state is unchanged', () {
      final previous = {
        device.id: FusedStatus(
          deviceId: device.id,
          state: DeviceState.online,
          since: earlier,
        ),
      };
      final fused = fuseOne([
        obs(gve, ObservedState.online),
      ], previous: previous);
      expect(fused.since, earlier);
    });

    test('is now when the state changes', () {
      final previous = {
        device.id: FusedStatus(
          deviceId: device.id,
          state: DeviceState.online,
          since: earlier,
        ),
      };
      final fused = fuseOne([
        obs(gve, ObservedState.offline),
      ], previous: previous);
      expect(fused.since, now);
    });
  });
}
