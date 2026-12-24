import 'geo.dart';

/// The data sources the fictional campus can be seen through.
///
/// `ping` stands for the app's own ICMP sweep. `astra` is a schedule source
/// and never reports devices.
enum CampusSource {
  /// Extron GVE.
  gve,

  /// AV-System-Metrics v2.
  avsm,

  /// NetDisco.
  netdisco,

  /// Astra Schedule 8.
  astra,

  /// The app's local ping sweep.
  ping,
}

/// What a device does in a room.
enum DeviceRole {
  /// Room control processor.
  controlProcessor('CP'),

  /// Projector.
  projector('PROJ'),

  /// Flat-panel display.
  display('DISP'),

  /// Video switcher.
  switcher('SW'),

  /// Audio DSP.
  dsp('DSP'),

  /// Touch panel.
  touchPanel('TP');

  const DeviceRole(this.hostTag);

  /// Short tag used in hostnames, for example `PROJ` in `SCI-124-PROJ1`.
  final String hostTag;
}

/// Kind of teaching or meeting space.
enum RoomKind {
  /// Ordinary classroom.
  classroom,

  /// Large lecture hall.
  lectureHall,

  /// Teaching lab.
  lab,

  /// Conference or seminar room.
  conference,
}

/// A building of the fictional campus.
final class Building {
  /// Creates a building. Use `FakeCampus.generate` rather than calling this.
  Building({
    required this.code,
    required this.name,
    required this.aliases,
    required this.sourceCodes,
    required this.hostnameCode,
    required this.center,
    required this.outline,
    required this.entrance,
    required this.subnet,
    required this.floors,
    required this.hasBasement,
  });

  /// Canonical acronym, for example `SCI`.
  final String code;

  /// Full name, for example `Science Hall`.
  final String name;

  /// Other names and acronyms people and systems use for this building.
  final List<String> aliases;

  /// The building code each source uses. Missing entries use [code].
  ///
  /// Some sources deliberately use a variant acronym so that the app's
  /// alias table gets exercised.
  final Map<CampusSource, String> sourceCodes;

  /// The building code used in device hostnames, for example `TAM` in
  /// `TAM-120-PROJ1` while the canonical code is `TAMK`.
  final String hostnameCode;

  /// Rough centroid.
  final GeoPoint center;

  /// Closed polygon outline (first point is not repeated at the end).
  final List<GeoPoint> outline;

  /// Main entrance, used for walking-distance estimates.
  final GeoPoint entrance;

  /// The building's AV subnet in CIDR form, for example `10.40.11.0/24`.
  final String subnet;

  /// Number of above-ground floors that hold rooms.
  final int floors;

  /// Whether the building has basement rooms such as `B05`.
  final bool hasBasement;

  /// Rooms, sorted low to high.
  final List<Room> rooms = [];

  /// The code [source] uses for this building.
  String codeFor(CampusSource source) => sourceCodes[source] ?? code;

  /// The first three octets of [subnet], for example `10.40.11`.
  String get subnetPrefix => subnet.substring(0, subnet.lastIndexOf('.'));

  /// JSON form used by the control API.
  Map<String, Object?> toJson() => {
    'code': code,
    'name': name,
    'aliases': aliases,
    'sourceCodes': {for (final e in sourceCodes.entries) e.key.name: e.value},
    'hostnameCode': hostnameCode,
    'center': center.toJson(),
    'outline': [for (final p in outline) p.toJson()],
    'entrance': entrance.toJson(),
    'subnet': subnet,
    'floors': floors,
    'hasBasement': hasBasement,
    'rooms': [for (final r in rooms) r.id],
  };

  @override
  String toString() => 'Building($code, $name)';
}

/// A room of the fictional campus.
final class Room {
  /// Creates a room. Use `FakeCampus.generate` rather than calling this.
  Room({
    required this.building,
    required this.number,
    required this.floor,
    required this.kind,
    required this.capacity,
    required this.hasSwitchedPdu,
    required this.names,
  });

  /// The building the room is in.
  final Building building;

  /// Room number as printed on the door, for example `124`, `120A`, `B05`.
  final String number;

  /// Floor; 0 is the basement.
  final int floor;

  /// Kind of space.
  final RoomKind kind;

  /// Seats.
  final int capacity;

  /// Whether the room's AV rack sits on a switched (remotely rebootable) PDU.
  final bool hasSwitchedPdu;

  /// How each source spells this room, for example
  /// `{gve: 'SCI 124', astra: 'Science Hall - 124'}`.
  ///
  /// Sources that do not know the room have no entry. The spellings differ
  /// on purpose to exercise the app's matching pipeline.
  final Map<CampusSource, String> names;

  /// Devices in the room.
  final List<Device> devices = [];

  /// Stable ID, `<canonical code>-<number>`, for example `SCI-124`.
  String get id => '${building.code}-$number';

  /// JSON form used by the control API.
  Map<String, Object?> toJson() => {
    'id': id,
    'building': building.code,
    'number': number,
    'floor': floor,
    'kind': kind.name,
    'capacity': capacity,
    'hasSwitchedPdu': hasSwitchedPdu,
    'names': {for (final e in names.entries) e.key.name: e.value},
    'devices': [for (final d in devices) d.id],
  };

  @override
  String toString() => 'Room($id)';
}

/// One AV device of the fictional campus: the ground truth that every mock
/// source reports a partial, differently-spelled view of.
final class Device {
  /// Creates a device. Use `FakeCampus.generate` rather than calling this.
  Device({
    required this.id,
    required this.room,
    required this.role,
    required this.index,
    required this.manufacturer,
    required this.model,
    required this.firmware,
    required this.serial,
    required this.mac,
    required this.ip,
    required this.hostname,
    required this.sources,
    required this.labels,
    this.staleIp,
    this.baselineOffline = false,
  });

  /// Stable ID, unique across the campus, for example `SCI-124-PROJ1`.
  final String id;

  /// The room the device is in.
  final Room room;

  /// What the device does.
  final DeviceRole role;

  /// 1-based index among devices of the same role in the room.
  final int index;

  /// Manufacturer, matching the OUI of [mac] where the OUI is real.
  final String manufacturer;

  /// Model name.
  final String model;

  /// Firmware version string.
  final String firmware;

  /// Serial number.
  final String serial;

  /// MAC address, upper-case and colon separated.
  final String mac;

  /// Current IPv4 address in the building's subnet.
  final String ip;

  /// The device's hostname as configured on the device. Its style varies by
  /// building on purpose.
  final String hostname;

  /// The sources that know this device. A device known only to
  /// [CampusSource.ping] is "ping-only".
  final Set<CampusSource> sources;

  /// The name each source shows for this device, for example a GVE display
  /// name, an AVSM client name or a NetDisco DNS name.
  final Map<CampusSource, String> labels;

  /// An older IP that NetDisco still reports from its ARP table (DHCP churn),
  /// or null. Exercises the app's "IP alone is a weak match" rule.
  final String? staleIp;

  /// Whether the device is already offline in the healthy baseline, as a few
  /// devices always are on a real campus.
  final bool baselineOffline;

  /// The building the device is in.
  Building get building => room.building;

  /// Whether only the ping sweep can see this device.
  bool get isPingOnly =>
      sources.length == 1 && sources.contains(CampusSource.ping);

  /// Whether [source] knows this device.
  bool knownTo(CampusSource source) => sources.contains(source);

  /// JSON form used by the control API.
  Map<String, Object?> toJson() => {
    'id': id,
    'room': room.id,
    'building': building.code,
    'role': role.name,
    'manufacturer': manufacturer,
    'model': model,
    'firmware': firmware,
    'serial': serial,
    'mac': mac,
    'ip': ip,
    'hostname': hostname,
    'sources': [
      for (final s in CampusSource.values)
        if (sources.contains(s)) s.name,
    ],
    'labels': {for (final e in labels.entries) e.key.name: e.value},
    'staleIp': ?staleIp,
    'baselineOffline': baselineOffline,
  };

  @override
  String toString() => 'Device($id)';
}

/// One scheduled event (class, exam, meeting) in a room, for the simulated
/// day.
///
/// [instructorName] is fake and exists only so the app's privacy stripping
/// can be tested: the app must drop it on parse.
final class ScheduleEvent {
  /// Creates an event. Use `FakeCampus.generate` rather than calling this.
  const ScheduleEvent({
    required this.id,
    required this.room,
    required this.location,
    required this.title,
    required this.eventType,
    required this.start,
    required this.end,
    required this.expectedHeadcount,
    required this.instructorName,
  });

  /// Stable event ID.
  final String id;

  /// The room, or null for events with no physical room (for example
  /// `ONLINE` or `TBA`).
  final Room? room;

  /// Location string as a schedule export would print it, for example
  /// `Science Hall - 124`.
  final String location;

  /// Course or event title, for example `CHEM 210 - Organic Chemistry`.
  final String title;

  /// `Class`, `Exam`, `Lab` or `Meeting`.
  final String eventType;

  /// Start time (local wall-clock).
  final DateTime start;

  /// End time (local wall-clock).
  final DateTime end;

  /// Expected attendance.
  final int expectedHeadcount;

  /// A fake person name. Never real; present only to test PII stripping.
  final String instructorName;

  /// Whether the event is under way at [at].
  bool inSessionAt(DateTime at) => !start.isAfter(at) && end.isAfter(at);

  @override
  String toString() => 'ScheduleEvent($id, $location, $start-$end)';
}
