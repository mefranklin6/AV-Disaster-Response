import 'dart:async';

import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime(2026, 12, 23, 10, 20);
  late Simulation sim;
  late FakeCampus campus;

  Simulation make(String scenario) {
    campus = FakeCampus.generate(seed: 42, now: start);
    return Simulation(
      campus: campus,
      clock: SimClock.manual(start),
      scenario: scenario,
    );
  }

  Set<String> offlineAt(Duration offset) =>
      sim.snapshot(start.add(offset)).offlineDeviceIds.toSet();

  Set<String> baseline() => {
    for (final d in campus.devices)
      if (d.baselineOffline) d.id,
  };

  Set<String> ids(bool Function(Device d) where) => {
    for (final d in campus.devices)
      if (where(d)) d.id,
  };

  tearDown(() => sim.close());

  test('every built-in scenario is present', () {
    sim = make('healthy');
    expect(sim.scenarios.map((s) => s.name), [
      'healthy',
      'building-power',
      'partial-campus',
      'firmware-brick',
      'source-down',
      'flapping',
      'staged-recovery',
    ]);
    expect(() => sim.setScenario('nope'), throwsArgumentError);
  });

  test('healthy: only baseline devices are offline, all day', () {
    sim = make('healthy');
    expect(baseline(), isNotEmpty);
    for (final m in [0, 5, 60, 600]) {
      expect(offlineAt(Duration(minutes: m)), baseline());
    }
    for (final s in CampusSource.values) {
      expect(
        sim.sourceAvailable(s, start.add(const Duration(hours: 2))),
        isTrue,
      );
    }
  });

  test('building-power: the target building goes dark at +2 min', () {
    sim = make('building-power');
    final building = ids((d) => d.building.code == buildingPowerTarget);
    expect(offlineAt(const Duration(minutes: 1, seconds: 59)), baseline());
    expect(offlineAt(const Duration(minutes: 2)), {...baseline(), ...building});
    expect(offlineAt(const Duration(hours: 3)), {...baseline(), ...building});
    final device = campus.devices.firstWhere(
      (d) => d.building.code == buildingPowerTarget && !d.baselineOffline,
    );
    final status = sim.statusOf(device, start.add(const Duration(minutes: 10)));
    expect(status.state, DeviceState.offline);
    expect(status.since, start.add(const Duration(minutes: 2)));
  });

  test('partial-campus: three buildings, then a fourth by subnet', () {
    sim = make('partial-campus');
    final first = ids((d) => partialCampusFirstWave.contains(d.building.code));
    final fourth = ids((d) => d.building.code == partialCampusSubnetBuilding);
    expect(offlineAt(const Duration(minutes: 1)), baseline());
    expect(offlineAt(const Duration(minutes: 3)), {...baseline(), ...first});
    expect(offlineAt(const Duration(minutes: 5)), {
      ...baseline(),
      ...first,
      ...fourth,
    });
  });

  test('firmware-brick: one model + firmware goes down across campus', () {
    sim = make('firmware-brick');
    final bricked = ids(
      (d) =>
          d.model == FakeCampus.brickModel &&
          d.firmware == FakeCampus.brickFirmware,
    );
    expect(offlineAt(const Duration(minutes: 1)), baseline());
    final down = offlineAt(const Duration(minutes: 2));
    expect(down, {...baseline(), ...bricked});
    // Same model on other firmware is unaffected.
    for (final d in campus.devices.where(
      (d) =>
          d.model == FakeCampus.brickModel &&
          d.firmware != FakeCampus.brickFirmware &&
          !d.baselineOffline,
    )) {
      expect(down, isNot(contains(d.id)));
    }
  });

  test('source-down: GVE 503, then timeout, then back; devices fine', () {
    sim = make('source-down');
    SourceStatus gveAt(int minutes) => sim.sourceStatus(
      CampusSource.gve,
      start.add(Duration(minutes: minutes)),
    );
    expect(gveAt(0), SourceStatus.up);
    expect(gveAt(1), SourceStatus.unavailable);
    expect(gveAt(9), SourceStatus.unavailable);
    expect(gveAt(10), SourceStatus.timeout);
    expect(gveAt(24), SourceStatus.timeout);
    expect(gveAt(25), SourceStatus.up);
    expect(
      sim.sourceAvailable(
        CampusSource.avsm,
        start.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
    for (final m in [0, 5, 15, 30]) {
      expect(offlineAt(Duration(minutes: m)), baseline());
    }
  });

  test('flapping: a few devices toggle out of phase, then settle', () {
    sim = make('flapping');
    final at1 = offlineAt(const Duration(minutes: 1)).difference(baseline());
    final at2 = offlineAt(const Duration(minutes: 2, seconds: 30))
        .difference(baseline());
    expect(at1, isNotEmpty);
    expect(at2, isNotEmpty);
    expect(at1.intersection(at2), isEmpty, reason: 'they toggle');
    expect(at1.union(at2), hasLength(flappingDeviceCount));
    expect(offlineAt(const Duration(minutes: 4)).difference(baseline()), at1);
    expect(offlineAt(const Duration(minutes: 31)), baseline());
    expect(offlineAt(const Duration(minutes: 59)), baseline());
    // The flapping devices are spread across campus.
    final buildings = {
      for (final id in at1.union(at2)) campus.deviceById(id)!.building.code,
    };
    expect(buildings.length, greaterThan(1));
  });

  test('staged-recovery: outage, then devices return over 20 min', () {
    sim = make('staged-recovery');
    final hit = ids(
      (d) =>
          stagedRecoveryBuildings.contains(d.building.code) &&
          !d.baselineOffline,
    );
    int downAt(int minutes) =>
        offlineAt(Duration(minutes: minutes)).intersection(hit).length;
    expect(downAt(0), 0);
    expect(downAt(1), hit.length);
    expect(downAt(6), lessThanOrEqualTo(hit.length));
    final mid = downAt(16);
    expect(mid, lessThan(hit.length));
    expect(mid, greaterThan(downAt(26)));
    // After the window, about 10% stay down for a hands-on visit.
    final stuck = downAt(26);
    expect(stuck, greaterThan(0));
    expect(stuck, lessThan(hit.length ~/ 4));
    expect(downAt(120), stuck);
    // Returns are monotonic: once back, a device stays back.
    var previous = hit.length;
    for (var m = 6; m <= 27; m++) {
      final now = downAt(m);
      expect(now, lessThanOrEqualTo(previous));
      previous = now;
    }
  });

  test('scenario timing follows the moment it was selected', () {
    sim = make('healthy');
    sim.advance(const Duration(minutes: 30));
    sim.setScenario('building-power');
    final building = ids((d) => d.building.code == buildingPowerTarget);
    expect(sim.snapshot().offlineDeviceIds.toSet(), baseline());
    sim.advance(const Duration(minutes: 2));
    expect(sim.snapshot().offlineDeviceIds.toSet(), {
      ...baseline(),
      ...building,
    });
    expect(sim.scenarioStartedAt, start.add(const Duration(minutes: 30)));
    sim.reset();
    expect(sim.now, start);
    expect(sim.scenario.name, 'healthy');
  });

  test('stateOf and sourceAvailable default to now', () {
    sim = make('building-power');
    final device = campus.devices.firstWhere(
      (d) => d.building.code == buildingPowerTarget && !d.baselineOffline,
    );
    expect(sim.stateOf(device), DeviceState.online);
    sim.advance(const Duration(minutes: 2));
    expect(sim.stateOf(device), DeviceState.offline);
    expect(sim.sourceAvailable(CampusSource.gve), isTrue);
  });

  test('changes fires on advance, scenario change and reset', () async {
    sim = make('healthy');
    var count = 0;
    final sub = sim.changes.listen((_) => count++);
    sim.advance(const Duration(seconds: 1));
    sim.setScenario('flapping');
    sim.reset();
    await Future<void>.delayed(Duration.zero);
    expect(count, 3);
    await sub.cancel();
  });

  group('DeviceSelector', () {
    setUp(() => sim = make('healthy'));

    test('filters combine with AND', () {
      final picked = const DeviceSelector(
        buildings: {'SCI'},
        roles: {DeviceRole.controlProcessor},
      ).select(campus);
      expect(picked, isNotEmpty);
      expect(picked.every((d) => d.building.code == 'SCI'), isTrue);
      expect(
        picked.every((d) => d.role == DeviceRole.controlProcessor),
        isTrue,
      );
    });

    test('subnet, source and ping-only filters', () {
      final sci = campus.buildingByCode('SCI')!;
      expect(
        DeviceSelector(subnets: {sci.subnet}).select(campus),
        campus.devices.where((d) => d.building == sci).toList(),
      );
      expect(
        const DeviceSelector(knownTo: {CampusSource.avsm}).select(campus),
        campus.devicesKnownTo(CampusSource.avsm).toList(),
      );
      expect(
        const DeviceSelector(pingOnly: true).select(campus),
        everyElement(predicate<Device>((d) => d.isPingOnly)),
      );
    });

    test('sampling is stable', () {
      const s = DeviceSelector(sample: 5);
      expect(s.select(campus), hasLength(5));
      expect(s.select(campus), s.select(campus));
    });
  });

  test('a real-time clock moves by itself', () {
    var wall = DateTime(2030);
    final clock = SimClock.real(start, wallClock: () => wall);
    expect(clock.now(), start);
    wall = wall.add(const Duration(seconds: 90));
    expect(clock.now(), start.add(const Duration(seconds: 90)));
    clock.advance(const Duration(minutes: 1));
    expect(clock.now(), start.add(const Duration(seconds: 150)));
    clock.reset();
    expect(clock.now(), start);
    sim = make('healthy');
  });
}
