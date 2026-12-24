import 'package:meta/meta.dart';

import '../model/incident.dart';
import '../model/priority.dart';
import '../model/room.dart';
import 'plain_text.dart';
import 'template_engine.dart';

/// Device counts for one building, as input to [ImpactSummary.build].
@immutable
final class BuildingImpactInput {
  /// Creates an input.
  const BuildingImpactInput({
    required this.buildingId,
    required this.name,
    required this.offlineDevices,
    required this.totalDevices,
  });

  /// The building.
  final String buildingId;

  /// Its display name.
  final String name;

  /// Devices offline now.
  final int offlineDevices;

  /// Devices monitored.
  final int totalDevices;
}

/// One room, as input to [ImpactSummary.build]: an affected room with its
/// priority, or a restored room.
@immutable
final class ImpactRoomInput {
  /// Creates an input.
  const ImpactRoomInput({
    required this.roomId,
    required this.buildingId,
    required this.label,
    this.priority = Priority.unknown,
  });

  /// The room.
  final String roomId;

  /// Its building.
  final String buildingId;

  /// What people call it, such as `124` or `Lecture Hall A`.
  final String label;

  /// Its priority. Ignored for restored rooms.
  final Priority priority;
}

/// The impact in one building.
@immutable
final class BuildingImpact {
  /// Creates a building impact.
  BuildingImpact({
    required this.buildingId,
    required this.name,
    required this.offlineDevices,
    required this.totalDevices,
    required List<ImpactRoomInput> rooms,
    required this.restoredRooms,
  }) : rooms = List.unmodifiable(rooms);

  /// The building.
  final String buildingId;

  /// Its display name.
  final String name;

  /// Devices offline.
  final int offlineDevices;

  /// Devices monitored.
  final int totalDevices;

  /// Affected rooms, highest priority first, then by room number (low to
  /// high).
  final List<ImpactRoomInput> rooms;

  /// Rooms restored in this building.
  final int restoredRooms;

  /// The best priority among [rooms], or `null` when there are none.
  Priority? get highestPriority => rooms.isEmpty ? null : rooms.first.priority;

  /// Offline devices as a whole percentage of the total, 0 when there are
  /// none.
  int get percentOffline =>
      totalDevices <= 0 ? 0 : (offlineDevices * 100 / totalDevices).round();

  /// Room count per priority label, best first, such as `1 P1, 2 P3`.
  String get priorityMix {
    final counts = <Priority, int>{};
    for (final room in rooms) {
      counts[room.priority] = (counts[room.priority] ?? 0) + 1;
    }
    final levels = counts.keys.toList()..sort();
    return levels.map((p) => '${counts[p]} ${p.label}').join(', ');
  }

  /// One factual line, such as `Science Hall: 12 of 14 devices offline; 3
  /// rooms affected (1 P1, 2 P3)`.
  String get line {
    final parts = <String>[
      if (offlineDevices > 0 || totalDevices > 0)
        '$offlineDevices of ${PlainText.count(totalDevices, 'device')} offline',
      if (rooms.isNotEmpty)
        '${PlainText.count(rooms.length, 'room')} affected ($priorityMix)',
      if (restoredRooms > 0)
        '${PlainText.count(restoredRooms, 'room')} restored',
    ];
    return '${PlainText.clean(name, singleLine: true)}: ${parts.join('; ')}';
  }
}

/// Building-level impact of an incident, for message templates and the
/// status board.
///
/// It holds counts and building names only: no person fields exist here,
/// so templates filled from it cannot carry personal data.
@immutable
final class ImpactSummary {
  ImpactSummary._({
    required this.state,
    required this.kind,
    required this.openedAt,
    required this.asOf,
    required this.technicianCount,
    required this.buildings,
    required this.restored,
    required this.devicesOffline,
    required this.devicesTotal,
    required this.roomsByPriority,
  });

  /// Builds a summary.
  ///
  /// [buildings] may list every monitored building; buildings with nothing
  /// offline and no affected or restored rooms are left out of [buildings]
  /// but still count toward [devicesTotal]. Building lines sort by affected
  /// rooms, then offline devices, then best priority, then name.
  ///
  /// Repeated entries count once: the first entry for a building ID, and
  /// the first entry for a room ID. A room listed as both affected and
  /// restored counts as affected.
  factory ImpactSummary.build({
    required IncidentState state,
    IncidentKind kind = IncidentKind.unspecified,
    required DateTime openedAt,
    required DateTime asOf,
    List<BuildingImpactInput> buildings = const [],
    List<ImpactRoomInput> affectedRooms = const [],
    List<ImpactRoomInput> restoredRooms = const [],
    int technicianCount = 0,
  }) {
    int nonNegative(int value) => value < 0 ? 0 : value;
    // Offline devices are counted among the total, so the total is never
    // below them ("12 of 10 offline" cannot be written).
    int total(BuildingImpactInput? input) {
      final offline = nonNegative(input?.offlineDevices ?? 0);
      final all = nonNegative(input?.totalDevices ?? 0);
      return all < offline ? offline : all;
    }

    final affected = <String, ImpactRoomInput>{};
    for (final room in affectedRooms) {
      affected.putIfAbsent(room.roomId, () => room);
    }
    final restoredById = <String, ImpactRoomInput>{};
    for (final room in restoredRooms) {
      if (!affected.containsKey(room.roomId)) {
        restoredById.putIfAbsent(room.roomId, () => room);
      }
    }
    final byBuilding = <String, List<ImpactRoomInput>>{};
    for (final room in affected.values) {
      byBuilding.putIfAbsent(room.buildingId, () => []).add(room);
    }
    final restoredBy = <String, int>{};
    for (final room in restoredById.values) {
      restoredBy[room.buildingId] = (restoredBy[room.buildingId] ?? 0) + 1;
    }
    final known = <String, BuildingImpactInput>{};
    for (final b in buildings) {
      known.putIfAbsent(b.buildingId, () => b);
    }
    final ids = {...known.keys, ...byBuilding.keys, ...restoredBy.keys};
    final impacts = <BuildingImpact>[];
    for (final id in ids) {
      final input = known[id];
      final rooms = [...?byBuilding[id]]
        ..sort((a, b) {
          final byPriority = a.priority.compareTo(b.priority);
          return byPriority != 0 ? byPriority : _compareRooms(a, b);
        });
      final offline = nonNegative(input?.offlineDevices ?? 0);
      final restoredHere = restoredBy[id] ?? 0;
      if (offline == 0 && rooms.isEmpty && restoredHere == 0) continue;
      impacts.add(
        BuildingImpact(
          buildingId: id,
          name: input?.name ?? id,
          offlineDevices: offline,
          totalDevices: total(input),
          rooms: rooms,
          restoredRooms: restoredHere,
        ),
      );
    }
    impacts.sort((a, b) {
      final byRooms = b.rooms.length.compareTo(a.rooms.length);
      if (byRooms != 0) return byRooms;
      final byOffline = b.offlineDevices.compareTo(a.offlineDevices);
      if (byOffline != 0) return byOffline;
      final byPriority = (a.highestPriority ?? Priority.unknown).compareTo(
        b.highestPriority ?? Priority.unknown,
      );
      if (byPriority != 0) return byPriority;
      final byName = a.name.compareTo(b.name);
      return byName != 0 ? byName : a.buildingId.compareTo(b.buildingId);
    });
    final counts = <Priority, int>{};
    for (final room in affected.values) {
      counts[room.priority] = (counts[room.priority] ?? 0) + 1;
    }
    final names = {for (final b in known.values) b.buildingId: b.name};
    return ImpactSummary._(
      state: state,
      kind: kind,
      openedAt: openedAt,
      asOf: asOf,
      technicianCount: nonNegative(technicianCount),
      buildings: List.unmodifiable(impacts),
      restored: List.unmodifiable([
        for (final room
            in [...restoredById.values]..sort((a, b) {
              final byBuilding = (names[a.buildingId] ?? a.buildingId)
                  .compareTo(names[b.buildingId] ?? b.buildingId);
              if (byBuilding != 0) return byBuilding;
              final byId = a.buildingId.compareTo(b.buildingId);
              return byId != 0 ? byId : _compareRooms(a, b);
            }))
          (building: names[room.buildingId] ?? room.buildingId, room: room),
      ]),
      devicesOffline: known.values.fold(
        0,
        (sum, b) => sum + nonNegative(b.offlineDevices),
      ),
      devicesTotal: known.values.fold(0, (sum, b) => sum + total(b)),
      roomsByPriority: Map.unmodifiable(counts),
    );
  }

  // Low to high by room number, then by room ID so ties do not depend on
  // the input order.
  static int _compareRooms(ImpactRoomInput a, ImpactRoomInput b) {
    final byNumber = RoomNumber.parse(a.label)
        .compareTo(RoomNumber.parse(b.label));
    return byNumber != 0 ? byNumber : a.roomId.compareTo(b.roomId);
  }

  /// The incident's state.
  final IncidentState state;

  /// The commander's label for the incident.
  final IncidentKind kind;

  /// When the incident was opened.
  final DateTime openedAt;

  /// When the counts were taken.
  final DateTime asOf;

  /// Technicians responding.
  final int technicianCount;

  /// Affected buildings, most affected first.
  final List<BuildingImpact> buildings;

  /// Restored rooms with their building names, sorted by building then
  /// room.
  final List<({String building, ImpactRoomInput room})> restored;

  /// Devices offline across every building given.
  final int devicesOffline;

  /// Devices monitored across every building given.
  final int devicesTotal;

  /// Affected rooms per priority.
  final Map<Priority, int> roomsByPriority;

  /// Buildings with devices offline or rooms affected; [buildings] may
  /// also hold buildings with only restored rooms.
  List<BuildingImpact> get affectedBuildings => [
    for (final b in buildings)
      if (b.offlineDevices > 0 || b.rooms.isNotEmpty) b,
  ];

  /// Affected rooms.
  int get roomCount => roomsByPriority.values.fold(0, (a, b) => a + b);

  /// Affected rooms at P1 or P2.
  int get urgentRoomCount =>
      (roomsByPriority[Priority.p1] ?? 0) + (roomsByPriority[Priority.p2] ?? 0);

  /// How many buildings [topBuildings] holds in the template context.
  static const int topBuildingCount = 5;

  static String _kindLabel(IncidentKind kind) => switch (kind) {
    IncidentKind.unspecified => 'Unspecified',
    IncidentKind.power => 'Power',
    IncidentKind.network => 'Network',
    IncidentKind.firmware => 'Firmware',
    IncidentKind.dataSource => 'Data source',
    IncidentKind.other => 'Other',
  };

  static String _stateLabel(IncidentState state) => switch (state) {
    IncidentState.suspected => 'Suspected',
    IncidentState.active => 'Active',
    IncidentState.recovering => 'Recovering',
    IncidentState.closed => 'Closed',
  };

  static const Map<String, TemplateField> _roomFields = {
    'room': TemplateField.text('Room label, such as 124.'),
    'priority': TemplateField.text('Room priority, P1 to P5 or Unknown.'),
  };

  static const Map<String, TemplateField> _buildingFields = {
    'name': TemplateField.text('Building name.'),
    'offline': TemplateField.text('Devices offline in the building.'),
    'total': TemplateField.text('Devices monitored in the building.'),
    'percent': TemplateField.text('Percent of devices offline, 0 to 100.'),
    'roomCount': TemplateField.text('Affected rooms in the building.'),
    'roomsText': TemplateField.text('Affected rooms, such as "3 rooms".'),
    'roomList': TemplateField.text('Affected room labels, comma-separated.'),
    'priorityMix': TemplateField.text('Rooms per priority, such as "1 P1".'),
    'restoredCount': TemplateField.text('Rooms restored in the building.'),
    'line': TemplateField.text(
      'One factual line, such as "Science Hall: 12 of 14 devices offline".',
    ),
    'rooms': TemplateField.list('Affected rooms.', _roomFields),
  };

  /// Every placeholder a message template may use. This is the allow-list
  /// [MessageTemplate]s validate against; it holds no person fields.
  static const TemplateSchema schema = {
    'incidentState': TemplateField.text(
      'Suspected, Active, Recovering or Closed.',
    ),
    'incidentKind': TemplateField.text(
      "The commander's label: Unspecified, Power, Network, Firmware, "
      'Data source or Other.',
    ),
    'openedAt': TemplateField.text('Time the incident was opened.'),
    'openedDate': TemplateField.text('Date the incident was opened.'),
    'asOf': TemplateField.text('Time the counts were taken.'),
    'asOfDate': TemplateField.text('Date the counts were taken.'),
    'elapsed': TemplateField.text('Time since opening, such as "1 h 5 min".'),
    'buildingCount': TemplateField.text(
      'Buildings with devices offline or rooms affected.',
    ),
    'buildingsText': TemplateField.text(
      'Affected buildings, such as "3 buildings".',
    ),
    'buildingList': TemplateField.text('Affected building names.'),
    'deviceOfflineCount': TemplateField.text('Devices offline.'),
    'deviceTotalCount': TemplateField.text('Devices monitored.'),
    'roomCount': TemplateField.text('Affected rooms.'),
    'roomsText': TemplateField.text('Affected rooms, such as "18 rooms".'),
    'urgentRoomCount': TemplateField.text('Affected rooms at P1 or P2.'),
    'p1Count': TemplateField.text('Affected P1 rooms.'),
    'p2Count': TemplateField.text('Affected P2 rooms.'),
    'p3Count': TemplateField.text('Affected P3 rooms.'),
    'p4Count': TemplateField.text('Affected P4 rooms.'),
    'p5Count': TemplateField.text('Affected P5 rooms.'),
    'unknownPriorityCount': TemplateField.text(
      'Affected rooms with no priority.',
    ),
    'restoredRoomCount': TemplateField.text('Rooms restored.'),
    'restoredRoomsText': TemplateField.text(
      'Rooms restored, such as "4 rooms".',
    ),
    'technicianCount': TemplateField.text('Technicians responding.'),
    'techniciansText': TemplateField.text(
      'Technicians responding, such as "3 technicians".',
    ),
    'hasBuildings': TemplateField.flag(
      'Whether any building has devices offline or rooms affected.',
    ),
    'hasRestored': TemplateField.flag('Whether any room is restored.'),
    'isRecovering': TemplateField.flag('Whether the state is Recovering.'),
    'isClosed': TemplateField.flag('Whether the state is Closed.'),
    'buildings': TemplateField.list(
      'Buildings with devices offline, affected or restored rooms, most '
      'affected first.',
      _buildingFields,
    ),
    'topBuildings': TemplateField.list(
      'The $topBuildingCount most affected buildings.',
      _buildingFields,
    ),
    'restoredRooms': TemplateField.list('Restored rooms.', {
      'building': TemplateField.text('Building name.'),
      'room': TemplateField.text('Room label.'),
    }),
  };

  /// The values for [schema], ready for `TextTemplate.render`.
  ///
  /// [formatTime] and [formatDate] default to local `HH:mm` and
  /// `yyyy-MM-dd`.
  Map<String, Object?> toTemplateContext({
    TimeFormatter? formatTime,
    TimeFormatter? formatDate,
  }) {
    final time = formatTime ?? PlainText.clockTime;
    final date = formatDate ?? PlainText.date;
    String clean(String text) => PlainText.clean(text, singleLine: true);
    Map<String, Object?> building(BuildingImpact b) => {
      'name': clean(b.name),
      'offline': b.offlineDevices,
      'total': b.totalDevices,
      'percent': b.percentOffline,
      'roomCount': b.rooms.length,
      'roomsText': PlainText.count(b.rooms.length, 'room'),
      'roomList': b.rooms.map((r) => clean(r.label)).join(', '),
      'priorityMix': b.priorityMix,
      'restoredCount': b.restoredRooms,
      'line': b.line,
      'rooms': [
        for (final r in b.rooms)
          {'room': clean(r.label), 'priority': r.priority.label},
      ],
    };
    final all = [for (final b in buildings) building(b)];
    final affected = affectedBuildings;
    final elapsed =
        asOf.difference(openedAt).inSeconds / Duration.secondsPerMinute;
    final context = <String, Object?>{
      'incidentState': _stateLabel(state),
      'incidentKind': _kindLabel(kind),
      'openedAt': time(openedAt),
      'openedDate': date(openedAt),
      'asOf': time(asOf),
      'asOfDate': date(asOf),
      'elapsed': PlainText.minutes(elapsed),
      'buildingCount': affected.length,
      'buildingsText': PlainText.count(affected.length, 'building'),
      'buildingList': PlainText.list([for (final b in affected) clean(b.name)]),
      'deviceOfflineCount': devicesOffline,
      'deviceTotalCount': devicesTotal,
      'roomCount': roomCount,
      'roomsText': PlainText.count(roomCount, 'room'),
      'urgentRoomCount': urgentRoomCount,
      for (var level = 1; level <= 5; level++)
        'p${level}Count': roomsByPriority[Priority.of(level)] ?? 0,
      'unknownPriorityCount': roomsByPriority[Priority.unknown] ?? 0,
      'restoredRoomCount': restored.length,
      'restoredRoomsText': PlainText.count(restored.length, 'room'),
      'technicianCount': technicianCount,
      'techniciansText': PlainText.count(technicianCount, 'technician'),
      'hasBuildings': affected.isNotEmpty,
      'hasRestored': restored.isNotEmpty,
      'isRecovering': state == IncidentState.recovering,
      'isClosed': state == IncidentState.closed,
      'buildings': all,
      'topBuildings': all.take(topBuildingCount).toList(),
      'restoredRooms': [
        for (final r in restored)
          {'building': clean(r.building), 'room': clean(r.room.label)},
      ],
    };
    assert(
      context.keys.toSet().containsAll(schema.keys) &&
          schema.keys.toSet().containsAll(context.keys),
      'The template context and schema must list the same fields.',
    );
    return context;
  }
}
