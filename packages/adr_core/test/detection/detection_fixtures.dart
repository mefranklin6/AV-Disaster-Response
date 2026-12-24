// A small fictional campus for the detection tests.

import 'package:adr_core/adr_core.dart';

final DateTime t0 = DateTime.utc(2026, 9, 1, 14, 0);

DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

final List<Building> buildings = [
  Building(id: 'sci', name: 'Science Hall', acronym: 'SCI'),
  Building(id: 'lib', name: 'Library', acronym: 'LIB'),
  Building(id: 'art', name: 'Arts Center', acronym: 'ART'),
  Building(id: 'eng', name: 'Engineering Annex', acronym: 'ENG'),
];

final SourceConfig gve = SourceConfig(
  id: 'gve',
  kind: SourceKind.gve,
  label: 'GVE (main)',
);

final SourceConfig ping = SourceConfig(
  id: 'ping',
  kind: SourceKind.ping,
  label: 'Ping sweep',
);

/// Builds a device reported by [source].
Device dev(
  String id,
  String building, {
  String source = 'gve',
  String? ip,
  String? model,
  String? firmware,
  bool retired = false,
}) => Device(
  id: id,
  displayName: id.toUpperCase(),
  buildingId: building,
  retired: retired,
  identities: [
    DeviceIdentity(
      sourceId: source,
      kind: source == 'ping' ? SourceKind.ping : SourceKind.gve,
      nativeId: id,
      ip: ip,
      model: model,
      firmware: firmware,
    ),
  ],
);

/// Six devices in Science Hall and four in each other building, each on
/// its building's /24. One "DTP-X 400" (firmware 2.1.0) per building.
List<Device> campusDevices() {
  final subnets = {'sci': 1, 'lib': 2, 'art': 3, 'eng': 4};
  final counts = {'sci': 6, 'lib': 4, 'art': 4, 'eng': 4};
  return [
    for (final b in counts.keys)
      for (var i = 1; i <= counts[b]!; i++)
        dev(
          '$b-$i',
          b,
          ip: '10.1.${subnets[b]}.${10 + i}',
          model: i == 1 ? 'DTP-X 400' : 'Panel $i',
          firmware: i == 1 ? '2.1.0' : '1.0',
        ),
  ];
}

/// Fused statuses: every device in [devices] is online unless listed in
/// [states].
Map<String, FusedStatus> statuses(
  Iterable<Device> devices,
  DateTime now, [
  Map<String, DeviceState> states = const {},
]) => {
  for (final d in devices)
    d.id: FusedStatus(
      deviceId: d.id,
      state: states[d.id] ?? DeviceState.online,
      since: now,
    ),
};

Map<String, DeviceState> offline(Iterable<String> ids) => {
  for (final id in ids) id: DeviceState.offline,
};

DetectionInput input(
  List<Device> devices,
  DateTime now, [
  Map<String, DeviceState> states = const {},
  List<SourceHealth> health = const [],
]) => DetectionInput(
  devices: devices,
  statuses: statuses(devices, now, states),
  buildings: buildings,
  sources: [gve, ping],
  sourceHealth: health,
);

/// Words that would turn a fact into a diagnosis or an instruction.
const List<String> forbiddenWords = [
  'failure',
  'outage cause',
  'broken',
  'power failure',
  'faulty',
  'should',
  'must',
  'replace',
];

/// Every forbidden word found in [text], case-insensitively.
List<String> diagnosticWordsIn(String text) => [
  for (final word in forbiddenWords)
    if (text.toLowerCase().contains(word)) word,
];
