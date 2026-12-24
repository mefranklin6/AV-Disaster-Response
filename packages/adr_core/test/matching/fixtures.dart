/// The fictional campus of `tools/mock_servers`, rebuilt for matching tests.
///
/// adr_core cannot depend on the mock servers, so this file copies the
/// building specs from `lib/src/campus/fake_campus.dart` and the naming
/// styles from `lib/src/campus/naming.dart`. Keep it in step with them.
library;

import 'package:adr_core/adr_core.dart';

typedef Spec = ({
  String code,
  String name,
  String short,
  List<String> aliases,
  Map<String, String> sourceCodes,
  String hostnameCode,
});

const List<Spec> specs = [
  (
    code: 'SCI',
    name: 'Science Hall',
    short: 'Science',
    aliases: ['Science', 'SCNC'],
    sourceCodes: {},
    hostnameCode: 'SCI',
  ),
  (
    code: 'LIB',
    name: 'Alder Library',
    short: 'Library',
    aliases: ['Library', 'Alder', 'ALDR'],
    sourceCodes: {'astra': 'ALDR'},
    hostnameCode: 'LIB',
  ),
  (
    code: 'ENG',
    name: 'Engineering Center',
    short: 'Engineering',
    aliases: ['Engineering', 'ENGR'],
    sourceCodes: {'gve': 'ENGR'},
    hostnameCode: 'ENG',
  ),
  (
    code: 'AH',
    name: 'Arts and Humanities',
    short: 'Arts',
    aliases: ['Arts & Humanities', 'A&H', 'ARTS'],
    sourceCodes: {'gve': 'ARTS'},
    hostnameCode: 'AH',
  ),
  (
    code: 'QRY',
    name: 'Quarry Hall',
    short: 'Quarry',
    aliases: ['Quarry', 'QUAR', 'QRRY'],
    sourceCodes: {'gve': 'QUAR', 'astra': 'QRRY'},
    hostnameCode: 'QRY',
  ),
  (
    code: 'TAMK',
    name: 'Tamarack Hall',
    short: 'Tamarack',
    aliases: ['Tamarack', 'TAMR', 'TAM'],
    sourceCodes: {'gve': 'TAMR'},
    hostnameCode: 'TAM',
  ),
  (
    code: 'HOLT',
    name: 'Holt Hall',
    short: 'Holt',
    aliases: ['Holt'],
    sourceCodes: {},
    hostnameCode: 'HOLT',
  ),
  (
    code: 'PAC',
    name: 'Performing Arts Center',
    short: 'PerfArts',
    aliases: ['Performing Arts', 'PERF'],
    sourceCodes: {},
    hostnameCode: 'PAC',
  ),
  (
    code: 'SU',
    name: 'Student Union',
    short: 'Union',
    aliases: ['Union', 'The Union', 'UNION'],
    sourceCodes: {'gve': 'UNION'},
    hostnameCode: 'SU',
  ),
  (
    code: 'BUS',
    name: 'Kestrel Business Building',
    short: 'Kestrel',
    aliases: ['Kestrel Hall', 'Business', 'KBB'],
    sourceCodes: {'astra': 'KBB'},
    hostnameCode: 'KBB',
  ),
  (
    code: 'PHYS',
    name: 'Physical Sciences',
    short: 'PhysSci',
    aliases: ['Phys Sci', 'PSC'],
    sourceCodes: {'gve': 'PSC'},
    hostnameCode: 'PHYS',
  ),
  (
    code: 'LHC',
    name: 'Lecture Hall Complex',
    short: 'Lecture',
    aliases: ['Lecture Halls', 'LECT'],
    sourceCodes: {},
    hostnameCode: 'LHC',
  ),
];

/// Building ID for a spec: its code in lower case.
String idOf(Spec spec) => spec.code.toLowerCase();

/// Subnet of the building at [index], as the mock campus assigns it.
String subnetOf(int index) => '10.40.${11 + index}.0/24';

/// An address inside the building's subnet.
String ipIn(int index, [int host = 50]) => '10.40.${11 + index}.$host';

final List<Building> buildings = [
  for (final s in specs)
    Building(id: idOf(s), name: s.name, acronym: s.code, aliases: s.aliases),
];

/// Room numbers every fixture building has on record.
const List<String> roomNumbers = ['B05', '101', '124', '124A', '212'];

final List<Room> rooms = [
  for (final s in specs)
    for (final n in roomNumbers)
      Room(id: '${idOf(s)}-${n.toLowerCase()}', buildingId: idOf(s), number: n),
];

final List<SubnetBuilding> subnets = [
  for (var i = 0; i < specs.length; i++)
    SubnetBuilding(cidr: subnetOf(i), buildingId: idOf(specs[i])),
];

/// A matcher over the fixture campus with the default patterns.
RoomMatcher campusMatcher({
  List<AliasEntry> aliases = const [],
  bool withSubnets = true,
  List<Room>? roomList,
}) => RoomMatcher(
  buildings: buildings,
  rooms: roomList ?? rooms,
  settings: MatchingSettings(
    aliases: aliases,
    subnetBuildings: withSubnets ? subnets : const [],
  ),
);

String _code(Spec s, String source) => s.sourceCodes[source] ?? s.code;

/// GVE room names, one per `GveRoomStyle`.
Map<String, String> gveNames(Spec s, String n) => {
  'codeSpaceNumber': '${_code(s, 'gve')} $n',
  'shortNameDashNumber': '${s.short}-$n',
  'codeNumber': '${_code(s, 'gve')}$n',
  'fullNameSpaceNumber': '${s.name} $n',
};

/// Schedule locations, one per `ScheduleLocationStyle`.
Map<String, String> scheduleLocations(Spec s, String n) => {
  'fullNameDashNumber': '${s.name} - $n',
  'codePadded': '${_code(s, 'astra')} ${n.padLeft(4, '0')}',
  'fullNameRoomNumber': '${s.name} Room $n',
  'codeDashNumber': '${_code(s, 'astra')}-$n',
};

/// Hostnames of a projector, one per `HostnameStyle`.
Map<String, String> hostnames(Spec s, String n) => {
  'upperDashed': '${s.hostnameCode}-$n-PROJ1',
  'lowerCompact': '${s.hostnameCode}$n-proj1'.toLowerCase(),
  'upperIndexDashed': '${s.hostnameCode}$n-PROJ-1',
};

/// AV-System-Metrics client names, one per `AvsmClientStyle`.
Map<String, String> avsmNames(Spec s, String n) => {
  'hostname': '${s.hostnameCode}-$n-CP1',
  'underscoredName': '${s.name.replaceAll(' ', '_')}_$n',
};
