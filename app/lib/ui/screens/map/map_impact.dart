import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:material_ui/material_ui.dart';

import '../../map/building_impact.dart';
import '../../widgets/time_text.dart';

/// A room in a building with at least one offline device.
@immutable
class AffectedRoom {
  /// Creates an affected room.
  const AffectedRoom({
    required this.roomId,
    required this.label,
    required this.priority,
    required this.scheduled,
    required this.offline,
    required this.total,
  });

  /// The room's ID.
  final String roomId;

  /// The room as people say it, such as "SCI 101".
  final String label;

  /// The priority the plan uses (P1 to P5).
  final Priority priority;

  /// Whether [priority] comes from the schedule. False means no schedule
  /// data, so [priority] is the configured level for unknown rooms.
  final bool scheduled;

  /// The offline devices in the room, by name.
  final List<Device> offline;

  /// Devices tracked in the room.
  final int total;

  /// "2 of 3 devices offline".
  String get countText =>
      '${offline.length} of ${plural(total, 'device')} '
      'offline';
}

/// One building on the map screen: its counts, impact and affected rooms.
@immutable
class MapBuildingRow {
  /// Creates a row.
  const MapBuildingRow({
    required this.building,
    required this.counts,
    required this.impact,
    required this.rooms,
    required this.offlineWithoutRoom,
  });

  /// The building.
  final Building building;

  /// Its tracked devices by state.
  final StateCounts counts;

  /// What the map shows for it.
  final BuildingImpact impact;

  /// Rooms with offline devices, most urgent first.
  final List<AffectedRoom> rooms;

  /// Offline devices in the building that have no room.
  final List<Device> offlineWithoutRoom;

  /// The building's ID.
  String get id => building.id;

  /// "Science Hall (SCI)".
  String get name => buildingDisplayName(building);

  /// The counts in words: "3 of 6 devices offline. 1 unknown."
  String get countText {
    final unknown = counts.unknown;
    final degraded = counts.degraded + counts.conflict;
    return [
      '${impact.countText}.',
      if (unknown > 0) '$unknown unknown.',
      if (degraded > 0) '$degraded degraded or disputed.',
    ].join(' ');
  }

  /// The whole row in one phrase, for screen readers and announcements.
  String get summary {
    final top = impact.topPriority;
    return [
      '$name.',
      '${impactSpec(impact.level).label}.',
      countText,
      if (top != null) 'Top priority ${prioritySpoken(top)}.',
    ].join(' ');
  }
}

/// "P1", or "unknown".
String prioritySpoken(Priority p) =>
    p.level == null ? 'unknown' : 'P${p.level}';

/// The building rows for the map screen, sorted by impact: most offline
/// devices first, then the most urgent top priority, then the largest
/// share offline, then by name.
///
/// [devices] are the devices shown (retired ones are skipped);
/// [stateOf] gives each one's fused state. [priorityOf] gives a room's
/// shown priority; leave it null when there is no schedule state.
List<MapBuildingRow> mapBuildingRows({
  required List<Building> buildings,
  required List<Room> rooms,
  required Iterable<Device> devices,
  required DeviceState Function(String deviceId) stateOf,
  RoomPriority Function(String roomId)? priorityOf,
}) {
  final roomsById = {for (final r in rooms) r.id: r};
  final byBuilding = <String, List<Device>>{};
  for (final d in devices) {
    final b = d.buildingId;
    if (d.retired || b == null) continue;
    (byBuilding[b] ??= []).add(d);
  }
  final result = <MapBuildingRow>[];
  for (final b in buildings) {
    final list = byBuilding[b.id] ?? const <Device>[];
    final counts = StateCounts.of([for (final d in list) stateOf(d.id)]);
    final byRoom = <String, List<Device>>{};
    final noRoom = <Device>[];
    for (final d in list) {
      final room = d.roomId;
      if (room == null) {
        if (stateOf(d.id) == DeviceState.offline) noRoom.add(d);
      } else {
        (byRoom[room] ??= []).add(d);
      }
    }
    final affected = <AffectedRoom>[];
    for (final MapEntry(key: roomId, value: inRoom) in byRoom.entries) {
      final offline = [
        for (final d in inRoom)
          if (stateOf(d.id) == DeviceState.offline) d,
      ]..sort((a, c) => a.displayName.compareTo(c.displayName));
      if (offline.isEmpty) continue;
      final p = priorityOf?.call(roomId);
      affected.add(
        AffectedRoom(
          roomId: roomId,
          label: _roomLabel(b, roomsById[roomId], roomId),
          priority: p?.effectivePriority ?? Priority.unknown,
          scheduled: p != null && p.priority.isKnown,
          offline: offline,
          total: inRoom.length,
        ),
      );
    }
    affected.sort((a, c) {
      final byPriority = a.priority.compareTo(c.priority);
      if (byPriority != 0) return byPriority;
      final ra = roomsById[a.roomId];
      final rc = roomsById[c.roomId];
      if (ra != null && rc != null) return Room.compareByNumber(ra, rc);
      return a.label.compareTo(c.label);
    });
    Priority? top;
    for (final r in affected) {
      if (top == null || r.priority.compareTo(top) < 0) top = r.priority;
    }
    result.add(
      MapBuildingRow(
        building: b,
        counts: counts,
        impact: BuildingImpact(
          offline: counts.offline,
          total: counts.total,
          topPriority: top,
        ),
        rooms: affected,
        offlineWithoutRoom: noRoom,
      ),
    );
  }
  result.sort(compareByImpact);
  return result;
}

/// Orders rows by impact (see [mapBuildingRows]).
int compareByImpact(MapBuildingRow a, MapBuildingRow b) {
  final byOffline = b.impact.offline.compareTo(a.impact.offline);
  if (byOffline != 0) return byOffline;
  final pa = a.impact.topPriority;
  final pb = b.impact.topPriority;
  if (pa != pb) {
    if (pa == null) return 1;
    if (pb == null) return -1;
    final byPriority = pa.compareTo(pb);
    if (byPriority != 0) return byPriority;
  }
  double share(MapBuildingRow r) =>
      r.impact.total == 0 ? 0 : r.impact.offline / r.impact.total;
  final byShare = share(b).compareTo(share(a));
  if (byShare != 0) return byShare;
  // Buildings with devices before those with none.
  final byTracked = (b.impact.total > 0 ? 1 : 0).compareTo(
    a.impact.total > 0 ? 1 : 0,
  );
  if (byTracked != 0) return byTracked;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

String _roomLabel(Building b, Room? room, String roomId) {
  if (room == null) return roomId;
  return '${buildingShortName(b)} ${room.label}';
}

/// The impact by building ID, for [CampusMapView].
Map<String, BuildingImpact> impactById(List<MapBuildingRow> rows) => {
  for (final r in rows) r.id: r.impact,
};
