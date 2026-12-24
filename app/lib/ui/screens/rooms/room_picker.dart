import 'package:material_ui/material_ui.dart';

import 'rooms_model.dart';

/// A place the commander picked: a building and, unless it is a whole
/// building, a room.
@immutable
class RoomChoice {
  /// Creates a choice.
  const RoomChoice({required this.buildingId, this.roomId});

  /// The building.
  final String buildingId;

  /// The room, or null for the building only.
  final String? roomId;

  @override
  bool operator ==(Object other) =>
      other is RoomChoice &&
      other.buildingId == buildingId &&
      other.roomId == roomId;

  @override
  int get hashCode => Object.hash(buildingId, roomId);
}

/// Asks the commander to pick a room, searching by building, number,
/// name or alias. Returns null when cancelled (Escape or Cancel).
///
/// With [allowBuildingOnly], each building is also offered as "building
/// only", for a device whose room is not known.
Future<RoomChoice?> showRoomPicker(
  BuildContext context, {
  required RoomsIndex index,
  required String title,
  bool allowBuildingOnly = false,
}) => showDialog<RoomChoice>(
  context: context,
  builder: (context) => RoomPickerDialog(
    index: index,
    title: title,
    allowBuildingOnly: allowBuildingOnly,
  ),
);

/// The dialog behind [showRoomPicker]. Focus starts in the search field.
class RoomPickerDialog extends StatefulWidget {
  /// Creates the dialog.
  const RoomPickerDialog({
    super.key,
    required this.index,
    required this.title,
    this.allowBuildingOnly = false,
  });

  /// Rooms and buildings to offer.
  final RoomsIndex index;

  /// The dialog title, such as "Assign SCI-PROJ-1 to a room".
  final String title;

  /// Whether whole buildings are offered too.
  final bool allowBuildingOnly;

  @override
  State<RoomPickerDialog> createState() => _RoomPickerDialogState();
}

typedef _Option = ({RoomChoice choice, String label, String search});

class _RoomPickerDialogState extends State<RoomPickerDialog> {
  /// The most options listed at once; typing narrows the list.
  static const int maxShown = 50;

  final _query = TextEditingController();
  late final List<_Option> _options = _build();

  List<_Option> _build() {
    final index = widget.index;
    final rows = index.roomRows()..sort(RoomsIndex.compareRooms);
    final out = <_Option>[];
    if (widget.allowBuildingOnly) {
      final buildings = [...index.config.buildings]
        ..sort(
          (a, b) => index
              .buildingLabel(a.id)
              .toLowerCase()
              .compareTo(index.buildingLabel(b.id).toLowerCase()),
        );
      for (final b in buildings) {
        out.add((
          choice: RoomChoice(buildingId: b.id),
          label: '${index.buildingLabel(b.id)}, building only (${b.name})',
          search: '${b.name} ${b.acronym ?? ''} ${b.aliases.join(' ')}'
              .toLowerCase(),
        ));
      }
    }
    for (final r in rows) {
      final b = index.buildings[r.room.buildingId];
      out.add((
        choice: RoomChoice(buildingId: r.room.buildingId, roomId: r.room.id),
        label: index.roomLabel(r.room.id, withName: true),
        search: [
          r.label,
          r.room.number,
          r.room.displayName ?? '',
          ...r.room.aliases,
          b?.name ?? '',
          b?.acronym ?? '',
        ].join(' ').toLowerCase(),
      ));
    }
    return out;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final terms = _query.text.trim().toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((t) => t.isEmpty);
    final matches = [
      for (final o in _options)
        if (terms.every(o.search.contains)) o,
    ];
    final shown = matches.take(maxShown).toList();
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final height = (size.height * 0.9 - 220 * scale).clamp(120.0, 520.0);
    final status = matches.isEmpty
        ? 'No rooms match.'
        : matches.length > shown.length
        ? 'Showing ${shown.length} of ${matches.length}. Type to narrow the list.'
        : '${matches.length} ${matches.length == 1 ? 'match' : 'matches'}.';
    return AlertDialog(
      title: Semantics(header: true, child: Text(widget.title)),
      content: SizedBox(
        width: 480,
        height: height,
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: _query,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Search rooms',
                  hintText: 'Building, number, name or alias',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (matches.length == 1) {
                    Navigator.of(context).pop(matches.single.choice);
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
            // The count follows the commander's typing (WCAG 4.1.3).
            Semantics(liveRegion: true, child: Text(status)),
            const SizedBox(height: 8),
            for (final o in shown)
              ListTile(
                leading: Icon(
                  o.choice.roomId == null
                      ? Icons.apartment
                      : Icons.meeting_room_outlined,
                ),
                title: Text(o.label),
                onTap: () => Navigator.of(context).pop(o.choice),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
