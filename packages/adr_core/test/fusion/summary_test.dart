import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime now = DateTime.utc(2026, 9, 1, 13, 5);

DeviceIdentity identity(String sourceId, SourceKind kind, String id) =>
    DeviceIdentity(sourceId: sourceId, kind: kind, nativeId: id);

Device device(
  String id, {
  String? building,
  bool retired = false,
  required List<DeviceIdentity> identities,
}) => Device(
  id: id,
  displayName: id,
  buildingId: building,
  retired: retired,
  identities: identities,
);

Observation reading(DeviceIdentity identity, ObservedState state) =>
    Observation(
      sourceId: identity.sourceId,
      nativeId: identity.nativeId,
      state: state,
      observedAt: now,
    );

void main() {
  final g1 = identity('gve-main', SourceKind.gve, '1');
  final g2 = identity('gve-main', SourceKind.gve, '2');
  final g3 = identity('gve-main', SourceKind.gve, '3');
  final p1 = identity('ping-lab', SourceKind.ping, '10.20.1.15');
  final p4 = identity('ping-lab', SourceKind.ping, '10.20.1.40');

  final devices = [
    device('a', building: 'sci', identities: [g1, p1]),
    device('b', building: 'sci', identities: [g2]),
    device('c', building: 'lib', identities: [g3]),
    device('d', identities: [p4]),
    device('e', building: 'sci', retired: true, identities: [g1]),
    device('f', building: 'lib', identities: const []),
  ];
  final statuses = const StatusFuser().fuse(
    devices: devices,
    observations: [
      reading(g1, ObservedState.online),
      reading(p1, ObservedState.offline),
      reading(g2, ObservedState.offline),
      reading(g3, ObservedState.online),
      reading(p4, ObservedState.offline),
    ],
    sourceHealth: {
      'gve-main': SourceHealth(sourceId: 'gve-main', status: SourceStatus.ok),
      'ping-lab': SourceHealth(sourceId: 'ping-lab', status: SourceStatus.ok),
    },
    now: now,
  )..remove('f');

  final summary = FusionSummary.of(devices: devices, statuses: statuses);

  test('overall counts leave out retired devices', () {
    expect(summary.overall.total, 5);
    expect(summary.overall.toMap(), {
      DeviceState.online: 1,
      DeviceState.offline: 2,
      DeviceState.degraded: 0,
      DeviceState.unknown: 1,
      DeviceState.conflict: 1,
    });
  });

  test('per building, with unassigned devices apart', () {
    expect(summary.byBuilding.keys, unorderedEquals(['sci', 'lib']));
    expect(summary.byBuilding['sci']!.conflict, 1);
    expect(summary.byBuilding['sci']!.offline, 1);
    expect(summary.byBuilding['sci']!.total, 2);
    expect(summary.byBuilding['lib']!.online, 1);
    expect(summary.byBuilding['lib']!.unknown, 1);
    expect(summary.withoutBuilding.offline, 1);
    expect(summary.withoutBuilding.total, 1);
  });

  test("per source, by that source's own reading", () {
    expect(summary.bySource['gve-main']!.online, 2);
    expect(summary.bySource['gve-main']!.offline, 1);
    expect(summary.bySource['ping-lab']!.offline, 2);
    expect(summary.bySource['ping-lab']!.total, 2);
  });

  test('StateCounts equality and empty', () {
    expect(
      StateCounts.of([DeviceState.online, DeviceState.offline]),
      StateCounts.of([DeviceState.offline, DeviceState.online]),
    );
    expect(const StateCounts.empty().total, 0);
    expect(const StateCounts.empty(), StateCounts.of(const []));
  });
}
