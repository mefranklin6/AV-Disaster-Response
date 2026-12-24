import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'status_text.dart';

/// One building's row in the impact table.
@immutable
class BuildingImpact {
  /// Creates a row.
  const BuildingImpact({
    required this.buildingId,
    required this.name,
    required this.counts,
    required this.topPriority,
  });

  /// The building.
  final String buildingId;

  /// Its name with its acronym, such as "Science Hall (SCI)".
  final String name;

  /// Its devices by state.
  final StateCounts counts;

  /// The highest class priority among its rooms with offline devices, or
  /// null when no room has an offline device.
  final Priority? topPriority;

  /// Offline devices as a share of its tracked devices, 0 to 1.
  double get offlineShare =>
      counts.total == 0 ? 0 : counts.offline / counts.total;

  /// Whether anything in the building needs a look.
  bool get affected =>
      counts.offline > 0 ||
      counts.unknown > 0 ||
      counts.degraded > 0 ||
      counts.conflict > 0;
}

/// Builds the impact rows for every building that has tracked devices.
///
/// [priorityOf] gives a room's shown priority; leave it null when no
/// schedule state is available (priorities then read Unknown).
List<BuildingImpact> buildingImpacts({
  required Iterable<Device> devices,
  required Map<String, FusedStatus> statuses,
  required Map<String, StateCounts> countsByBuilding,
  required Iterable<Building> buildings,
  Priority Function(String roomId)? priorityOf,
}) {
  final byId = {for (final b in buildings) b.id: b};
  final offlineRooms = <String, Set<String>>{};
  for (final d in devices) {
    final building = d.buildingId;
    final room = d.roomId;
    if (d.retired || building == null || room == null) continue;
    if (statuses[d.id]?.state != DeviceState.offline) continue;
    (offlineRooms[building] ??= {}).add(room);
  }
  return [
    for (final MapEntry(key: id, value: counts) in countsByBuilding.entries)
      BuildingImpact(
        buildingId: id,
        name: _nameOf(byId[id], id),
        counts: counts,
        topPriority: _top(offlineRooms[id], priorityOf),
      ),
  ];
}

String _nameOf(Building? b, String id) {
  if (b == null) return id;
  final acronym = b.acronym;
  return acronym == null || acronym.isEmpty || acronym == b.name
      ? b.name
      : '${b.name} ($acronym)';
}

Priority? _top(Set<String>? rooms, Priority Function(String)? priorityOf) {
  if (rooms == null || rooms.isEmpty) return null;
  if (priorityOf == null) return Priority.unknown;
  Priority? best;
  for (final room in rooms) {
    final p = priorityOf(room);
    if (best == null || p.compareTo(best) < 0) best = p;
  }
  return best;
}

int _priorityRank(Priority? p) => p == null ? 7 : (p.level ?? 6);

/// "Buildings by impact": affected buildings in a table sorted by offline
/// devices, most first. Every column header sorts by keyboard or pointer.
class BuildingImpactSection extends StatelessWidget {
  /// Creates the section.
  const BuildingImpactSection({super.key, required this.rows});

  /// Every building with tracked devices.
  final List<BuildingImpact> rows;

  @override
  Widget build(BuildContext context) {
    final affected = [
      for (final r in rows)
        if (r.affected) r,
    ];
    final unaffected = rows.length - affected.length;
    final children = <Widget>[];
    if (rows.isEmpty) {
      children.add(const Text('No tracked device has a building yet.'));
    } else if (affected.isEmpty) {
      children.add(
        Text(
          'No building has offline, unknown or degraded devices '
          '(${plural(rows.length, 'building')} tracked).',
        ),
      );
    } else {
      children
        ..add(
          Text(
            '${plural(affected.length, 'building')} '
            '${affected.length == 1 ? 'has' : 'have'} devices that are not '
            'online.'
            '${unaffected > 0 ? ' ${plural(unaffected, 'other building')} ${unaffected == 1 ? 'has' : 'have'} every device online.' : ''}'
            ' Top priority is the most urgent class priority among rooms '
            'with offline devices.',
          ),
        )
        ..add(const SizedBox(height: 8))
        ..add(
          SortableTable<BuildingImpact>(
            rows: affected,
            rowKey: (r) => r.buildingId,
            initialSortColumn: 1,
            initialAscending: false,
            columns: [
              TableColumnSpec(
                label: 'Building',
                cell: (r) => Text(r.name),
                compare: (a, b) =>
                    a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              ),
              TableColumnSpec(
                label: 'Offline',
                numeric: true,
                cell: (r) => Text('${r.counts.offline}'),
                compare: (a, b) {
                  final byCount = a.counts.offline.compareTo(b.counts.offline);
                  return byCount != 0
                      ? byCount
                      : a.offlineShare.compareTo(b.offlineShare);
                },
              ),
              TableColumnSpec(
                label: 'Offline share',
                numeric: true,
                cell: (r) => Text(shareText(r.counts.offline, r.counts.total)),
                compare: (a, b) => a.offlineShare.compareTo(b.offlineShare),
              ),
              TableColumnSpec(
                label: 'Unknown',
                numeric: true,
                cell: (r) => Text('${r.counts.unknown}'),
                compare: (a, b) => a.counts.unknown.compareTo(b.counts.unknown),
              ),
              TableColumnSpec(
                label: 'Tracked',
                numeric: true,
                cell: (r) => Text('${r.counts.total}'),
                compare: (a, b) => a.counts.total.compareTo(b.counts.total),
              ),
              TableColumnSpec(
                label: 'Top priority',
                cell: (r) => switch (r.topPriority) {
                  final p? => StatusChip.priority(p),
                  null => const Text('No offline rooms'),
                },
                // Ascending puts P1 first, then Unknown, then buildings
                // without offline rooms.
                compare: (a, b) =>
                    _priorityRank(a.topPriority)
                        .compareTo(_priorityRank(b.topPriority)),
              ),
            ],
          ),
        );
    }
    return SectionCard(title: 'Buildings by impact', children: children);
  }
}
