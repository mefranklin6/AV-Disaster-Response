import 'dart:math' as math;

import 'package:collection/collection.dart';

import 'geo.dart';
import 'models.dart';
import 'naming.dart';

/// The fictional campus every mock source reports on: buildings, rooms,
/// devices and one day of schedule.
///
/// Everything is generated from a seed, so the same seed always gives the
/// same campus. The schedule is laid out around [now] (the simulation start)
/// so that, at start, some rooms are in session, some start soon, some have
/// classes later and some have nothing left today.
///
/// The campus, "Tallowmere University", and every name, address, person and
/// course in it is invented.
final class FakeCampus {
  FakeCampus._({
    required this.seed,
    required this.now,
    required this.buildings,
    required this.naming,
    required this.schedule,
    required this.shopBuildingCode,
    required this.shopLocation,
  }) {
    rooms = [for (final b in buildings) ...b.rooms];
    devices = [for (final r in rooms) ...r.devices];
    _buildingsByCode = {for (final b in buildings) b.code: b};
    _roomsById = {for (final r in rooms) r.id: r};
    _devicesById = {for (final d in devices) d.id: d};
    _eventsByRoom = groupBy(
      schedule.where((e) => e.room != null),
      (ScheduleEvent e) => e.room!.id,
    );
  }

  /// Fictional campus name.
  static const campusName = 'Tallowmere University';

  /// Fictional campus centre, in open country away from any real campus.
  static const center = GeoPoint(45.0, -120.0);

  /// DNS suffix used for device names. `.example` is reserved by RFC 2606.
  static const dnsSuffix = 'av.tallowmere.example';

  /// Model hit by the `firmware-brick` scenario.
  static const brickModel = 'TLP-710';

  /// Firmware hit by the `firmware-brick` scenario.
  static const brickFirmware = '2.4.1';

  /// Seed this campus was generated from.
  final int seed;

  /// The reference time the schedule was laid out around.
  final DateTime now;

  /// Buildings, in a fixed order.
  final List<Building> buildings;

  /// Naming styles per building code.
  final Map<String, BuildingNaming> naming;

  /// Every scheduled event of the day, sorted by start.
  final List<ScheduleEvent> schedule;

  /// Building that holds the AV shop (the techs' default start point).
  final String shopBuildingCode;

  /// AV shop location.
  final GeoPoint shopLocation;

  /// Every room, grouped by building and sorted low to high.
  late final List<Room> rooms;

  /// Every device.
  late final List<Device> devices;

  late final Map<String, Building> _buildingsByCode;
  late final Map<String, Room> _roomsById;
  late final Map<String, Device> _devicesById;
  late final Map<String, List<ScheduleEvent>> _eventsByRoom;

  /// Generates the campus for [seed], with the schedule laid out around
  /// [now] (default: 2026-12-23 10:20 local wall-clock time).
  factory FakeCampus.generate({int seed = 42, DateTime? now}) {
    final start = now ?? DateTime(2026, 12, 23, 10, 20);
    return _Generator(seed, start).build();
  }

  /// The building with canonical [code], or null.
  Building? buildingByCode(String code) => _buildingsByCode[code];

  /// The room with [id] (for example `SCI-124`), or null.
  Room? roomById(String id) => _roomsById[id];

  /// The device with [id], or null.
  Device? deviceById(String id) => _devicesById[id];

  /// Devices known to [source].
  Iterable<Device> devicesKnownTo(CampusSource source) =>
      devices.where((d) => d.knownTo(source));

  /// Rooms that [source] knows (have a name for that source).
  Iterable<Room> roomsKnownTo(CampusSource source) =>
      rooms.where((r) => r.names.containsKey(source));

  /// Scheduled events in room [roomId], sorted by start.
  List<ScheduleEvent> eventsForRoom(String roomId) =>
      _eventsByRoom[roomId] ?? const [];

  /// JSON summary of the truth model for the control API.
  ///
  /// Leaves out schedule events, so the fake instructor names never appear
  /// in control output.
  Map<String, Object?> toJson() => {
    'name': campusName,
    'seed': seed,
    'scheduleReference': now.toIso8601String(),
    'center': center.toJson(),
    'shop': {'building': shopBuildingCode, 'location': shopLocation.toJson()},
    'buildings': [for (final b in buildings) b.toJson()],
    'rooms': [for (final r in rooms) r.toJson()],
    'devices': [for (final d in devices) d.toJson()],
  };
}

// ---------------------------------------------------------------------------
// Generation
// ---------------------------------------------------------------------------

typedef _BuildingSpec = ({
  String code,
  String name,
  String short,
  List<String> aliases,
  Map<CampusSource, String> sourceCodes,
  String hostnameCode,
  bool crestron,
  bool lectureOnly,
});

const List<_BuildingSpec> _buildingSpecs = [
  (
    code: 'SCI',
    name: 'Science Hall',
    short: 'Science',
    aliases: ['Science', 'SCNC'],
    sourceCodes: {},
    hostnameCode: 'SCI',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'LIB',
    name: 'Alder Library',
    short: 'Library',
    aliases: ['Library', 'Alder', 'ALDR'],
    sourceCodes: {CampusSource.astra: 'ALDR'},
    hostnameCode: 'LIB',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'ENG',
    name: 'Engineering Center',
    short: 'Engineering',
    aliases: ['Engineering', 'ENGR'],
    sourceCodes: {CampusSource.gve: 'ENGR'},
    hostnameCode: 'ENG',
    crestron: true,
    lectureOnly: false,
  ),
  (
    code: 'AH',
    name: 'Arts and Humanities',
    short: 'Arts',
    aliases: ['Arts & Humanities', 'A&H', 'ARTS'],
    sourceCodes: {CampusSource.gve: 'ARTS'},
    hostnameCode: 'AH',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'QRY',
    name: 'Quarry Hall',
    short: 'Quarry',
    aliases: ['Quarry', 'QUAR', 'QRRY'],
    sourceCodes: {CampusSource.gve: 'QUAR', CampusSource.astra: 'QRRY'},
    hostnameCode: 'QRY',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'TAMK',
    name: 'Tamarack Hall',
    short: 'Tamarack',
    aliases: ['Tamarack', 'TAMR', 'TAM'],
    sourceCodes: {CampusSource.gve: 'TAMR'},
    hostnameCode: 'TAM',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'HOLT',
    name: 'Holt Hall',
    short: 'Holt',
    aliases: ['Holt'],
    sourceCodes: {},
    hostnameCode: 'HOLT',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'PAC',
    name: 'Performing Arts Center',
    short: 'PerfArts',
    aliases: ['Performing Arts', 'PERF'],
    sourceCodes: {},
    hostnameCode: 'PAC',
    crestron: true,
    lectureOnly: false,
  ),
  (
    code: 'SU',
    name: 'Student Union',
    short: 'Union',
    aliases: ['Union', 'The Union', 'UNION'],
    sourceCodes: {CampusSource.gve: 'UNION'},
    hostnameCode: 'SU',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'BUS',
    name: 'Kestrel Business Building',
    short: 'Kestrel',
    aliases: ['Kestrel Hall', 'Business', 'KBB'],
    sourceCodes: {CampusSource.astra: 'KBB'},
    hostnameCode: 'KBB',
    crestron: false,
    lectureOnly: false,
  ),
  (
    code: 'PHYS',
    name: 'Physical Sciences',
    short: 'PhysSci',
    aliases: ['Phys Sci', 'PSC'],
    sourceCodes: {CampusSource.gve: 'PSC'},
    hostnameCode: 'PHYS',
    crestron: true,
    lectureOnly: false,
  ),
  (
    code: 'LHC',
    name: 'Lecture Hall Complex',
    short: 'Lecture',
    aliases: ['Lecture Halls', 'LECT'],
    sourceCodes: {},
    hostnameCode: 'LHC',
    crestron: false,
    lectureOnly: true,
  ),
];

/// First host octet used for stale (DHCP-churned) IPs.
const _staleIpFirst = 230;

/// Building without NetDisco coverage (its edge switch was never added).
const _netdiscoGapBuilding = 'PAC';

typedef _ModelSpec = ({
  String manufacturer,
  String model,
  String oui,
  List<(String, double)> firmware,
});

const _extronOui = '00:05:A6';
const _crestronOui = '00:10:7F';
const _qscOui = '00:60:74';
const _epsonOui = '00:26:AB';

/// Locally administered prefix: an OUI lookup finds no vendor, on purpose.
const _brightlineOui = '02:4D:53';

const _extronCp = (
  manufacturer: 'Extron',
  model: 'CP-350 Pro',
  oui: _extronOui,
  firmware: [('3.12.0001', 0.7), ('3.10.0004', 0.3)],
);
const _crestronCp = (
  manufacturer: 'Crestron',
  model: 'CPX-4',
  oui: _crestronOui,
  firmware: [('2.8001.00045', 0.8), ('2.7003.00012', 0.2)],
);
const _projectorLarge = (
  manufacturer: 'Epson',
  model: 'PL-L1500',
  oui: _epsonOui,
  firmware: [('1.07', 0.6), ('1.04', 0.4)],
);
const _projectorSmall = (
  manufacturer: 'Epson',
  model: 'PL-L700',
  oui: _epsonOui,
  firmware: [('2.02', 1.0)],
);
const _display75 = (
  manufacturer: 'Brightline',
  model: 'BD-75',
  oui: _brightlineOui,
  firmware: [('5.2.1', 0.7), ('5.1.8', 0.3)],
);
const _display86 = (
  manufacturer: 'Brightline',
  model: 'BD-86',
  oui: _brightlineOui,
  firmware: [('5.2.1', 1.0)],
);
const _extronSwitcher = (
  manufacturer: 'Extron',
  model: 'SW-HD 6x2',
  oui: _extronOui,
  firmware: [('1.21', 0.75), ('1.18', 0.25)],
);
const _crestronSwitcher = (
  manufacturer: 'Crestron',
  model: 'DMX-8',
  oui: _crestronOui,
  firmware: [('1.3.4', 1.0)],
);
const _dsp = (
  manufacturer: 'QSC',
  model: 'DSP-110f',
  oui: _qscOui,
  firmware: [('9.8.0', 0.65), ('9.4.2', 0.35)],
);
const _extronPanel = (
  manufacturer: 'Extron',
  model: FakeCampus.brickModel,
  oui: _extronOui,
  firmware: [(FakeCampus.brickFirmware, 0.55), ('2.3.9', 0.45)],
);
const _crestronPanel = (
  manufacturer: 'Crestron',
  model: 'TSW-770',
  oui: _crestronOui,
  firmware: [('3.002.0012', 1.0)],
);

const _subjects = [
  ('BIOL', 'Cell Biology'),
  ('CHEM', 'General Chemistry'),
  ('PHYS', 'Mechanics'),
  ('MATH', 'Calculus II'),
  ('ENGL', 'Academic Writing'),
  ('HIST', 'World History'),
  ('ARTS', 'Studio Foundations'),
  ('MUSC', 'Music Theory'),
  ('BUSN', 'Managerial Accounting'),
  ('CSCI', 'Data Structures'),
  ('ECON', 'Microeconomics'),
  ('PSYC', 'Research Methods'),
  ('GEOL', 'Earth Systems'),
  ('PHIL', 'Ethics'),
];

// Invented names, used only to test that the app strips PII.
const _firstNames = [
  'Avery',
  'Jordan',
  'Rowan',
  'Casey',
  'Quinn',
  'Harper',
  'Emerson',
  'Reese',
  'Sasha',
  'Morgan',
  'Linden',
  'Tamsin',
];
const _lastNames = [
  'Larkspur',
  'Thistlewood',
  'Brambleton',
  'Quillfeather',
  'Ashgrove',
  'Fennimore',
  'Wrenfield',
  'Marrowby',
  'Oakhurst',
  'Pellingham',
];

/// Where a room's day stands at the reference time.
enum _DayShape {
  inSessionLong,
  inSessionEnding,
  startingSoon,
  laterToday,
  done,
  empty,
}

class _Rng {
  _Rng(int seed) : _r = math.Random(seed);
  final math.Random _r;

  bool chance(double p) => _r.nextDouble() < p;
  int range(int min, int maxInclusive) =>
      min + _r.nextInt(maxInclusive - min + 1);
  double between(double min, double max) => min + _r.nextDouble() * (max - min);
  T pick<T>(List<T> items) => items[_r.nextInt(items.length)];
  String weighted(List<(String, double)> items) {
    final total = items.fold(0.0, (s, e) => s + e.$2);
    var x = _r.nextDouble() * total;
    for (final (value, w) in items) {
      x -= w;
      if (x < 0) return value;
    }
    return items.last.$1;
  }

  List<T> shuffled<T>(List<T> items) => [...items]..shuffle(_r);
}

final class _Generator {
  _Generator(this.seed, this.now)
    : rng = _Rng(seed),
      scheduleRng = _Rng(seed * 7919 + 17);

  final int seed;
  final DateTime now;
  final _Rng rng;
  final _Rng scheduleRng;
  final _usedMacs = <String>{};
  final _naming = <String, BuildingNaming>{};

  FakeCampus build() {
    final buildings = <Building>[];
    // Shuffle styles so each seed varies but every style still appears.
    final gveStyles = _spread(GveRoomStyle.values);
    final hostStyles = _spread(HostnameStyle.values);
    final schedStyles = _spread(ScheduleLocationStyle.values);
    final avsmStyles = _spread(AvsmClientStyle.values);

    for (var i = 0; i < _buildingSpecs.length; i++) {
      final spec = _buildingSpecs[i];
      final naming = BuildingNaming(
        gve: gveStyles[i],
        hostname: hostStyles[i],
        schedule: schedStyles[i],
        avsm: avsmStyles[i],
        shortName: spec.short,
      );
      _naming[spec.code] = naming;
      final b = _building(i, spec);
      _rooms(b, spec, naming);
      buildings.add(b);
    }

    final lib = buildings.firstWhere((b) => b.code == 'LIB');
    final campusSchedule = _schedule(buildings);
    return FakeCampus._(
      seed: seed,
      now: now,
      buildings: buildings,
      naming: _naming,
      schedule: campusSchedule,
      shopBuildingCode: lib.code,
      shopLocation: lib.entrance,
    );
  }

  /// One value per building, cycling through every style in a shuffled
  /// order so that all styles are present.
  List<T> _spread<T>(List<T> styles) {
    final order = rng.shuffled(styles);
    return [
      for (var i = 0; i < _buildingSpecs.length; i++) order[i % order.length],
    ];
  }

  Building _building(int i, _BuildingSpec spec) {
    // 4 x 3 grid, ~230 m by ~200 m spacing, with jitter.
    final col = i % 4;
    final row = i ~/ 4;
    final centre = FakeCampus.center.offsetMetres(
      east: (col - 1.5) * 230 + rng.between(-35, 35),
      north: (1 - row) * 200 + rng.between(-35, 35),
    );
    final w = spec.lectureOnly ? 95.0 : rng.between(40, 85);
    final d = rng.between(25, 55);
    final theta = rng.between(-0.35, 0.35);
    final lShaped = rng.chance(0.35);
    final local = lShaped
        ? [
            (-w / 2, -d / 2),
            (w / 2, -d / 2),
            (w / 2, 0.0),
            (0.0, 0.0),
            (0.0, d / 2),
            (-w / 2, d / 2),
          ]
        : [(-w / 2, -d / 2), (w / 2, -d / 2), (w / 2, d / 2), (-w / 2, d / 2)];
    GeoPoint place(double x, double y) {
      final east = x * math.cos(theta) - y * math.sin(theta);
      final north = x * math.sin(theta) + y * math.cos(theta);
      return centre.offsetMetres(north: north, east: east);
    }

    return Building(
      code: spec.code,
      name: spec.name,
      aliases: spec.aliases,
      sourceCodes: spec.sourceCodes,
      hostnameCode: spec.hostnameCode,
      center: centre,
      outline: [for (final (x, y) in local) place(x, y)],
      entrance: place(0, -d / 2 - 2),
      subnet: '10.40.${11 + i}.0/24',
      floors: spec.lectureOnly ? 1 : rng.range(2, 3),
      hasBasement: !spec.lectureOnly && rng.chance(0.4),
    );
  }

  void _rooms(Building b, _BuildingSpec spec, BuildingNaming naming) {
    final numbers = <(String, int)>[];
    if (b.hasBasement) {
      for (final n in rng.shuffled([2, 5, 8, 12, 15]).take(rng.range(1, 2))) {
        numbers.add(('B${n.toString().padLeft(2, '0')}', 0));
      }
    }
    for (var floor = 1; floor <= b.floors; floor++) {
      final count = spec.lectureOnly ? rng.range(6, 8) : rng.range(3, 5);
      final picks = rng.shuffled(List.generate(50, (i) => i + 1)).take(count);
      for (final p in picks) {
        final base = '${floor * 100 + p}';
        numbers.add((base, floor));
        // A few split rooms, like 120 and 120A.
        if (rng.chance(0.08)) numbers.add(('${base}A', floor));
      }
    }
    numbers.sort((a, b) => _compareRoomNumbers(a.$1, b.$1));

    var host = 20;
    final gveEnrolledShare = spec.crestron ? 0.0 : 0.92;
    for (final (number, floor) in numbers) {
      final kind = spec.lectureOnly ? RoomKind.lectureHall : _pickKind();
      final capacity = switch (kind) {
        RoomKind.classroom => rng.range(24, 60),
        RoomKind.lectureHall => rng.range(120, 300),
        RoomKind.lab => rng.range(20, 32),
        RoomKind.conference => rng.range(10, 20),
      };
      final crestronRoom = spec.crestron ? rng.chance(0.85) : rng.chance(0.08);
      final inGve = !crestronRoom && rng.chance(gveEnrolledShare);
      final inAvsm = rng.chance(0.7);
      final inAstra = rng.chance(0.95);
      final names = <CampusSource, String>{
        if (inGve) CampusSource.gve: naming.gveRoomName(b, number),
        if (inAstra) CampusSource.astra: naming.scheduleLocation(b, number),
      };
      final room = Room(
        building: b,
        number: number,
        floor: floor,
        kind: kind,
        capacity: capacity,
        hasSwitchedPdu: rng.chance(0.45),
        names: names,
      );
      b.rooms.add(room);

      final roles = <DeviceRole>[DeviceRole.controlProcessor];
      switch (kind) {
        case RoomKind.lectureHall:
          roles.addAll([DeviceRole.projector, DeviceRole.projector]);
          roles.add(DeviceRole.switcher);
          roles.add(DeviceRole.dsp);
        case RoomKind.classroom:
          roles.add(
            rng.chance(0.7) ? DeviceRole.projector : DeviceRole.display,
          );
          if (rng.chance(0.5)) roles.add(DeviceRole.switcher);
          if (rng.chance(0.3)) roles.add(DeviceRole.dsp);
        case RoomKind.lab:
          roles.add(DeviceRole.display);
          if (rng.chance(0.5)) roles.add(DeviceRole.display);
          if (rng.chance(0.5)) roles.add(DeviceRole.dsp);
        case RoomKind.conference:
          roles.add(DeviceRole.display);
      }
      if (rng.chance(0.85)) roles.add(DeviceRole.touchPanel);

      final indexByRole = <DeviceRole, int>{};
      String? cpHostname;
      for (final role in roles) {
        final index = indexByRole[role] = (indexByRole[role] ?? 0) + 1;
        final model = _modelFor(role, kind, crestronRoom);
        final hostname = naming.deviceHostname(b, number, role, index);
        cpHostname ??= hostname;
        // At most 32 rooms x 6 devices from .20 stays below the stale range.
        assert(host < _staleIpFirst);
        final ip = '${b.subnetPrefix}.${host++}';

        final sources = <CampusSource>{};
        // GVE reports the Extron controller and what it controls, not DSPs.
        if (inGve && role != DeviceRole.dsp) sources.add(CampusSource.gve);
        // AVSM runs on room control systems.
        if (inAvsm &&
            (role == DeviceRole.controlProcessor ||
                (crestronRoom && role == DeviceRole.touchPanel))) {
          sources.add(CampusSource.avsm);
        }
        if (b.code != _netdiscoGapBuilding && rng.chance(0.9)) {
          sources.add(CampusSource.netdisco);
        }
        final blocksIcmp =
            (role == DeviceRole.projector || role == DeviceRole.display) &&
            rng.chance(0.15);
        if (!blocksIcmp || sources.isEmpty) sources.add(CampusSource.ping);

        final labels = <CampusSource, String>{
          if (sources.contains(CampusSource.gve))
            CampusSource.gve: roles.where((r) => r == role).length > 1
                ? '${roleLabel(role)} $index'
                : roleLabel(role),
          if (sources.contains(CampusSource.avsm))
            CampusSource.avsm: role == DeviceRole.controlProcessor
                ? naming.avsmClientName(b, number, hostname)
                : hostname,
          // Most, not all, devices have reverse DNS.
          if (sources.contains(CampusSource.netdisco) && rng.chance(0.85))
            CampusSource.netdisco:
                '${hostname.toLowerCase()}.${FakeCampus.dnsSuffix}',
        };
        final staleIp =
            sources.contains(CampusSource.netdisco) && rng.chance(0.04)
            ? '${b.subnetPrefix}.${rng.range(_staleIpFirst, 254)}'
            : null;

        room.devices.add(
          Device(
            id: '${b.code}-$number-${role.hostTag}$index',
            room: room,
            role: role,
            index: index,
            manufacturer: model.manufacturer,
            model: model.model,
            firmware: rng.weighted(model.firmware),
            serial: _serial(model.manufacturer),
            mac: _mac(model.oui),
            ip: ip,
            hostname: hostname,
            sources: sources,
            labels: labels,
            staleIp: staleIp,
            // A few devices are down on any normal day.
            baselineOffline: rng.chance(0.015),
          ),
        );
      }
      if (inAvsm) {
        room.names[CampusSource.avsm] = naming.avsmClientName(
          b,
          number,
          cpHostname!,
        );
      }
    }
  }

  RoomKind _pickKind() {
    final x = rng.between(0, 1);
    if (x < 0.62) return RoomKind.classroom;
    if (x < 0.77) return RoomKind.lab;
    if (x < 0.9) return RoomKind.conference;
    return RoomKind.lectureHall;
  }

  _ModelSpec _modelFor(DeviceRole role, RoomKind kind, bool crestron) =>
      switch (role) {
        DeviceRole.controlProcessor => crestron ? _crestronCp : _extronCp,
        DeviceRole.projector =>
          kind == RoomKind.lectureHall ? _projectorLarge : _projectorSmall,
        DeviceRole.display => rng.chance(0.3) ? _display86 : _display75,
        DeviceRole.switcher => crestron ? _crestronSwitcher : _extronSwitcher,
        DeviceRole.dsp => _dsp,
        DeviceRole.touchPanel => crestron ? _crestronPanel : _extronPanel,
      };

  String _mac(String oui) {
    while (true) {
      final tail = List.generate(
        3,
        (_) => rng.range(0, 255).toRadixString(16).padLeft(2, '0'),
      ).join(':');
      final mac = '$oui:$tail'.toUpperCase();
      if (_usedMacs.add(mac)) return mac;
    }
  }

  String _serial(String manufacturer) {
    final prefix = manufacturer.substring(0, 2).toUpperCase();
    return '$prefix${rng.range(10000000, 99999999)}';
  }

  // -------------------------------------------------------------------------
  // Schedule
  // -------------------------------------------------------------------------

  List<ScheduleEvent> _schedule(List<Building> buildings) {
    final r = scheduleRng;
    final events = <ScheduleEvent>[];
    final dayStart = DateTime(now.year, now.month, now.day, 7, 30);
    final dayEnd = DateTime(now.year, now.month, now.day, 21, 30);
    var seq = 0;

    DateTime round5(DateTime t) {
      final m = t.minute - t.minute % 5;
      return DateTime(t.year, t.month, t.day, t.hour, m);
    }

    void add(Room? room, String location, DateTime start, int minutes) {
      final end = start.add(Duration(minutes: minutes));
      final (subject, topic) = r.pick(_subjects);
      final capacity = room?.capacity ?? 40;
      final type = switch (room?.kind) {
        RoomKind.lab => 'Lab',
        RoomKind.conference => 'Meeting',
        _ => r.chance(0.06) ? 'Exam' : 'Class',
      };
      final title = type == 'Meeting'
          ? 'Department Meeting'
          : '$subject ${r.range(100, 499)} - $topic';
      events.add(
        ScheduleEvent(
          id: 'EVT-${(++seq).toString().padLeft(5, '0')}',
          room: room,
          location: location,
          title: title,
          eventType: type,
          start: start,
          end: end,
          expectedHeadcount: math.max(
            1,
            (capacity * r.between(0.4, 1.0)).round(),
          ),
          instructorName: '${r.pick(_firstNames)} ${r.pick(_lastNames)}',
        ),
      );
    }

    // Shapes cycle in a shuffled order so every one is present at start.
    final rooms = [for (final b in buildings) ...b.rooms];
    final shapes = [
      for (var i = 0; i < rooms.length; i++)
        _DayShape.values[i % _DayShape.values.length],
    ];
    final order = r.shuffled(shapes);

    for (var i = 0; i < rooms.length; i++) {
      final room = rooms[i];
      final location =
          room.names[CampusSource.astra] ??
          _naming[room.building.code]!.scheduleLocation(
            room.building,
            room.number,
          );
      final len = r.pick([50, 50, 75, 110]);
      DateTime? primaryStart;
      DateTime? primaryEnd;
      switch (order[i]) {
        case _DayShape.inSessionLong:
          // Started a while ago, with more than 15 minutes left.
          primaryStart = round5(
            now.subtract(Duration(minutes: r.range(5, 30))),
          );
          final left = r.range(20, 60);
          primaryEnd = now.add(Duration(minutes: left));
        case _DayShape.inSessionEnding:
          // Ends in under 15 minutes.
          primaryEnd = now.add(Duration(minutes: r.range(2, 13)));
          primaryStart = primaryEnd.subtract(Duration(minutes: len));
        case _DayShape.startingSoon:
          primaryStart = round5(now.add(Duration(minutes: r.range(10, 55))));
          primaryEnd = primaryStart.add(Duration(minutes: len));
        case _DayShape.laterToday:
          primaryStart = round5(now.add(Duration(minutes: r.range(80, 300))));
          primaryEnd = primaryStart.add(Duration(minutes: len));
        case _DayShape.done:
          primaryEnd = round5(now.subtract(Duration(minutes: r.range(15, 90))));
          primaryStart = primaryEnd.subtract(Duration(minutes: len));
        case _DayShape.empty:
          break;
      }
      if (primaryStart == null || primaryEnd == null) continue;
      if (primaryStart.isAfter(dayEnd) ||
          primaryStart.day != now.day ||
          primaryEnd.day != now.day) {
        continue;
      }

      // An earlier class that has already ended.
      final earlierEnd = primaryStart.subtract(const Duration(minutes: 10));
      final earlierStart = earlierEnd.subtract(Duration(minutes: len));
      if (!earlierStart.isBefore(dayStart) && r.chance(0.6)) {
        add(room, location, earlierStart, len);
      }
      add(
        room,
        location,
        primaryStart,
        primaryEnd.difference(primaryStart).inMinutes,
      );
      // Later classes, unless the room's day is done.
      if (order[i] != _DayShape.done) {
        var next = primaryEnd.add(Duration(minutes: r.pick([10, 20, 30, 70])));
        while (next.isBefore(dayEnd) && next.day == now.day && r.chance(0.55)) {
          add(room, location, round5(next), len);
          next = round5(next)
              .add(Duration(minutes: len + r.pick([10, 20, 70])));
        }
      }
    }

    // Events whose location matches no room, as real exports have.
    final sampleBuilding = buildings.first;
    for (final location in ['ONLINE', 'TBA', '${sampleBuilding.name} - 999']) {
      final start = round5(now.add(Duration(minutes: r.range(-30, 120))));
      if (start.day != now.day) continue;
      add(null, location, start, 50);
    }

    events.sort((a, b) {
      final c = a.start.compareTo(b.start);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return events;
  }
}

/// Compares room numbers low to high: basement first, then numerically, then
/// by suffix (`120` before `120A` before `121`).
int _compareRoomNumbers(String a, String b) {
  (int, int, String) key(String n) {
    if (n.startsWith('B')) return (0, int.tryParse(n.substring(1)) ?? 0, '');
    final m = RegExp(r'^(\d+)(.*)$').firstMatch(n);
    if (m == null) return (2, 0, n);
    return (1, int.parse(m.group(1)!), m.group(2)!);
  }

  final ka = key(a);
  final kb = key(b);
  if (ka.$1 != kb.$1) return ka.$1.compareTo(kb.$1);
  if (ka.$2 != kb.$2) return ka.$2.compareTo(kb.$2);
  return ka.$3.compareTo(kb.$3);
}
