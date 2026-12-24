import 'package:material_ui/material_ui.dart';

import '../../map/building_impact.dart';
import '../../widgets/heading.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'map_impact.dart';

/// The text equivalent of the campus map: every building with its impact
/// in words and an icon, its counts and its top priority, most affected
/// first (WCAG 1.1.1).
///
/// Each building is one button; choosing it selects the building (and
/// the map shows it) and opens its affected rooms under it. Choosing the
/// selected building again closes them.
class MapBuildingList extends StatelessWidget {
  /// Creates the list.
  const MapBuildingList({
    super.key,
    required this.rows,
    required this.selectedId,
    required this.onSelect,
    this.onOpenRooms,
    this.rowKeyOf,
    this.focusNodeOf,
  });

  /// The buildings, in the order shown.
  final List<MapBuildingRow> rows;

  /// The selected building, or null.
  final String? selectedId;

  /// Called with a building's ID, or null to clear the selection.
  final ValueChanged<String?> onSelect;

  /// Opens the building on the Rooms & devices page; the button is left
  /// out when null.
  final ValueChanged<String>? onOpenRooms;

  /// A key for each row, so the screen can scroll to it.
  final Key Function(String buildingId)? rowKeyOf;

  /// The focus node of each row's button, so the screen can focus it.
  final FocusNode Function(String buildingId)? focusNodeOf;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in rows)
          Padding(
            key: rowKeyOf?.call(r.id),
            padding: const EdgeInsets.only(bottom: 8),
            child: MapBuildingTile(
              row: r,
              selected: r.id == selectedId,
              onToggle: () => onSelect(r.id == selectedId ? null : r.id),
              onOpenRooms: onOpenRooms == null
                  ? null
                  : () => onOpenRooms!(r.id),
              focusNode: focusNodeOf?.call(r.id),
            ),
          ),
      ],
    );
  }
}

/// One building in [MapBuildingList]: a button with the building's name,
/// impact, counts and top priority, and, when selected, its affected
/// rooms.
class MapBuildingTile extends StatelessWidget {
  /// Creates the tile.
  const MapBuildingTile({
    super.key,
    required this.row,
    required this.selected,
    required this.onToggle,
    this.onOpenRooms,
    this.focusNode,
  });

  /// The building.
  final MapBuildingRow row;

  /// Whether it is selected (its rooms show).
  final bool selected;

  /// Selects it, or clears the selection when it is selected.
  final VoidCallback onToggle;

  /// Opens it on the Rooms & devices page.
  final VoidCallback? onOpenRooms;

  /// The header button's focus node.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final top = row.impact.topPriority;
    // The button reads as one phrase. Only the visible content is left out
    // of the semantics tree: the InkWell's tap action and focus stay on
    // the button node, so screen readers can operate it.
    final header = Semantics(
      button: true,
      selected: selected,
      expanded: selected,
      label: row.summary,
      hint: selected
          ? 'Hides its rooms'
          : 'Shows its rooms on the map and here',
      child: InkWell(
        focusNode: focusNode,
        onTap: onToggle,
        borderRadius: BorderRadius.circular(8),
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected ? Icons.expand_less : Icons.expand_more,
                    color: cs.onSurface,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: cs.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusChip.spec(impactSpec(row.impact.level)),
                            if (top != null) StatusChip.priority(top),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          row.countText,
                          style: TextStyle(color: cs.onSurface),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Material(
      color: selected ? cs.surfaceContainerHigh : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected ? cs.primary : cs.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (selected)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: BuildingRoomsDetail(row: row, onOpenRooms: onOpenRooms),
            ),
        ],
      ),
    );
  }
}

/// A selected building's affected rooms: each with its priority, its
/// counts and the names of its offline devices.
class BuildingRoomsDetail extends StatelessWidget {
  /// Creates the detail.
  const BuildingRoomsDetail({super.key, required this.row, this.onOpenRooms});

  /// The building.
  final MapBuildingRow row;

  /// Opens the building on the Rooms & devices page.
  final VoidCallback? onOpenRooms;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rooms = row.rooms;
    final noRoom = row.offlineWithoutRoom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(),
        Heading(
          rooms.isEmpty
              ? 'Affected rooms in ${buildingShortName(row.building)}'
              : 'Affected rooms in ${buildingShortName(row.building)} '
                    '(${rooms.length})',
          level: 3,
        ),
        const SizedBox(height: 8),
        if (rooms.isEmpty && noRoom.isEmpty)
          Text(
            row.impact.total == 0
                ? 'No devices are tracked in this building.'
                : 'No room in this building has offline devices.',
            style: TextStyle(color: cs.onSurface),
          ),
        for (final r in rooms) _RoomEntry(room: r),
        if (noRoom.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${plural(noRoom.length, 'offline device')} with no room: '
              '${noRoom.map((d) => d.displayName).join(', ')}.',
              style: TextStyle(color: cs.onSurface),
            ),
          ),
        if (onOpenRooms case final open?) ...[
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: open,
              icon: const Icon(Icons.meeting_room_outlined),
              label: Text(
                'Open in Rooms & devices',
                semanticsLabel: 'Open ${row.building.name} in Rooms & devices',
              ),
            ),
          ),
        ],
      ],
    );
  }
}

String _scheduleNote(AffectedRoom room) {
  if (room.scheduled) return '';
  if (!room.priority.isKnown) return ' No schedule data.';
  return ' No schedule data; planned as ${room.priority.label}.';
}

class _RoomEntry extends StatelessWidget {
  const _RoomEntry({required this.room});

  final AffectedRoom room;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final names = room.offline.map((d) => d.displayName).join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  room.label,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                StatusChip.priority(room.priority),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${room.countText}.${_scheduleNote(room)}',
              style: TextStyle(color: cs.onSurface),
            ),
            Text('Offline: $names.', style: TextStyle(color: cs.onSurface)),
          ],
        ),
      ),
    );
  }
}
