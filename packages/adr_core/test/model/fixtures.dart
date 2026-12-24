// Sample data for a fictional campus, shared by the model tests.

import 'dart:convert';

import 'package:adr_core/adr_core.dart';

/// Encodes with [encode], passes through a real JSON string, and decodes
/// with [decode], so anything that is not JSON-safe fails loudly.
T roundTrip<T>(
  T value,
  Object? Function(T) encode,
  T Function(Object?) decode,
) => decode(jsonDecode(jsonEncode(encode(value))));

final DateTime t0 = DateTime.utc(2026, 9, 1, 13, 5);

const GeoPoint shopPoint = GeoPoint(44.0001, -93.0001);

final Campus campus = Campus(
  name: 'Example State University',
  center: const GeoPoint(44.0, -93.0),
  defaultZoom: 16.5,
  shopLocations: const [
    NamedPlace(id: 'shop', label: 'AV shop', point: shopPoint),
    NamedPlace(
      id: 'annex',
      label: 'Annex staging',
      point: GeoPoint(44.002, -93.003),
    ),
  ],
);

final Building scienceHall = Building(
  id: 'sci',
  name: 'Science Hall',
  acronym: 'SCI',
  aliases: const ['Sci Hall', 'Science'],
  outline: const [
    GeoPoint(44.0, -93.0),
    GeoPoint(44.0, -92.999),
    GeoPoint(44.001, -92.999),
    GeoPoint(44.001, -93.0),
    GeoPoint(44.0, -93.0),
  ],
  entrance: const GeoPoint(44.0, -92.9995),
  osmId: 'way/1000001',
);

final Building library = Building(id: 'lib', name: 'Library', acronym: 'LIB');

final Room sci124 = Room(
  id: 'sci-124',
  buildingId: 'sci',
  number: '124',
  displayName: 'Lecture Hall A',
  aliases: const ['SCI-124', 'Science 124'],
  weight: 2.5,
  pinnedPriority: 1,
  hasSwitchedPdu: true,
  notes: 'Rack in closet by the north door',
);

final Room lib10 = Room(id: 'lib-10', buildingId: 'lib', number: '10');

final DeviceIdentity gveProjector = DeviceIdentity(
  sourceId: 'gve-main',
  kind: SourceKind.gve,
  nativeId: '4411',
  name: 'SCI 124 Projector',
  mac: 'AA:BB:CC:00:11:22',
  ip: '10.20.30.40',
  hostname: 'sci-124-proj1.campus.example.edu',
  manufacturer: 'Example AV',
  model: 'PJ-9000',
  firmware: '1.2.3',
  deviceType: 'Projector',
  roomHint: 'SCI 124',
  nativeRoomId: '77',
  extra: const {'lampHours': '1200'},
);

final Observation offlineReading = Observation(
  sourceId: 'gve-main',
  nativeId: '4411',
  state: ObservedState.offline,
  observedAt: t0,
  detail: 'No response',
);

final SourceConfig gveSource = SourceConfig(
  id: 'gve-main',
  kind: SourceKind.gve,
  label: 'GVE (main)',
  baseUrl: Uri.parse('https://gve.campus.example.edu/GVE'),
  options: const {
    'username': 'svc-readonly',
    'deviceTypes': ['Projector', 'Display'],
    'ignoreRooms': <String>[],
    'tls': {'fingerprintSha256': 'AB:CD'},
  },
  secretRef: 'source.gve-main',
);
