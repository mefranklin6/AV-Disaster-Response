import 'dart:math' as math;

import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/announcer.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/heading.dart';
import '../widgets/status_chip.dart';
import '../widgets/time_text.dart';
import 'building_impact.dart';
import 'campus_map_view.dart';
import 'geo_utils.dart';
import 'kit_map.dart';
import 'map_markers.dart';
import 'outline_draft.dart';

/// Adds, edits and deletes buildings: name, acronym, other names, the
/// entrance point technicians walk to, and the outline drawn on the map.
///
/// It performs the following:
/// 1. Click an empty spot on the map, or choose "Add building", to add a
///    building there; click a building to edit it.
/// 2. The form below the map takes the name, acronym, other names and the
///    entrance as latitude and longitude. "Pick the entrance on the map"
///    sets the entrance from the next click.
/// 3. "Draw outline on the map" turns each click into the next corner of
///    the outline, with Undo last corner, Clear outline and Finish outline
///    under the map. The outline shows on the map as it is drawn.
/// 4. The corner list in the form is the text equivalent of the outline:
///    each corner's latitude and longitude can be typed, moved with the
///    next click on the map, or removed. "Add corner" and "Add the map
///    centre as a corner" add corners without clicking the map.
/// 5. The building list is the text equivalent of the map, with Edit and
///    Delete for each building.
///
/// An outline needs at least 3 corners and must not cross itself; Finish
/// and Save say so next to the corner list.
///
/// Every change calls [onChanged] with the whole new list; pass it back as
/// [buildings]. The map is 400 pixels tall; place the editor in a scroll
/// view.
class BuildingEditor extends StatefulWidget {
  /// Creates the editor.
  const BuildingEditor({
    super.key,
    required this.buildings,
    required this.onChanged,
    this.center,
  });

  /// The buildings, as last saved.
  final List<Building> buildings;

  /// Called with the new list after an add, edit or delete.
  final ValueChanged<List<Building>> onChanged;

  /// Where the map opens; without it the map fits every building.
  final GeoPoint? center;

  @override
  State<BuildingEditor> createState() => _BuildingEditorState();
}

/// What the form is doing.
enum _Mode { closed, adding, editing }

/// The [_BuildingEditorState._problems] key of the outline as a whole.
const String _outlineKey = 'outline';

class _BuildingEditorState extends State<BuildingEditor> {
  final MapController _controller = MapController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _acronym = TextEditingController();
  final TextEditingController _aliases = TextEditingController();
  final TextEditingController _lat = TextEditingController();
  final TextEditingController _lon = TextEditingController();
  final FocusNode _nameFocus = FocusNode(debugLabel: 'Building name');
  final FocusNode _addFocus = FocusNode(debugLabel: 'Add building');
  final FocusNode _mapFocus = FocusNode(debugLabel: 'Campus map');
  final FocusNode _drawFocus = FocusNode(debugLabel: 'Draw outline');
  final FocusNode _addCornerFocus = FocusNode(debugLabel: 'Add corner');

  /// Holds focus while it is on a drawing bar button, so focus can move
  /// on when the bar goes away.
  final FocusNode _barFocus = FocusNode(
    debugLabel: 'Drawing bar',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final GlobalKey _formKey = GlobalKey();
  final GlobalKey _mapKey = GlobalKey();
  final OutlineDraft _outline = OutlineDraft();

  _Mode _mode = _Mode.closed;
  String? _editingId;
  bool _picking = false;
  bool _drawing = false;

  /// The corner whose new place the next map click sets, or null.
  int? _movingId;

  /// Whether the outline differs from the saved one.
  bool _outlineChanged = false;
  Map<String, String> _problems = const {};

  @override
  void dispose() {
    _controller.dispose();
    for (final c in [_name, _acronym, _aliases, _lat, _lon]) {
      c.dispose();
    }
    for (final f in [
      _nameFocus,
      _addFocus,
      _mapFocus,
      _drawFocus,
      _addCornerFocus,
      _barFocus,
    ]) {
      f.dispose();
    }
    _outline.dispose();
    super.dispose();
  }

  Building? _byId(String? id) =>
      id == null ? null : widget.buildings.where((b) => b.id == id).firstOrNull;

  List<GeoPoint> get _allPoints => [
    for (final b in widget.buildings) ...buildingPoints(b),
  ];

  GeoPoint? get _draftEntrance {
    if (latitudeProblem(_lat.text) != null ||
        longitudeProblem(_lon.text) != null) {
      return null;
    }
    return GeoPoint(parseCoordinate(_lat.text)!, parseCoordinate(_lon.text)!);
  }

  /// Whether the next map click goes to the form rather than choosing a
  /// building.
  bool get _mapBusy => _picking || _drawing || _movingId != null;

  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
  }

  void _openForm() {
    _afterFrame(() {
      _nameFocus.requestFocus();
      final ctx = _formKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx);
    });
  }

  void _resetModes() {
    _picking = false;
    _drawing = false;
    _movingId = null;
    _outlineChanged = false;
    _problems = const {};
  }

  void _startAdd([GeoPoint? at]) {
    setState(() {
      _mode = _Mode.adding;
      _editingId = null;
      _resetModes();
      _name.clear();
      _acronym.clear();
      _aliases.clear();
      _lat.text = at == null ? '' : formatCoordinate(at.lat);
      _lon.text = at == null ? '' : formatCoordinate(at.lon);
      _outline.clear();
    });
    _openForm();
  }

  void _startEdit(Building b) {
    setState(() {
      _mode = _Mode.editing;
      _editingId = b.id;
      _resetModes();
      _name.text = b.name;
      _acronym.text = b.acronym ?? '';
      _aliases.text = b.aliases.join(', ');
      _lat.text = b.entrance == null ? '' : formatCoordinate(b.entrance!.lat);
      _lon.text = b.entrance == null ? '' : formatCoordinate(b.entrance!.lon);
      _outline.load(b.outline);
    });
    _openForm();
  }

  void _close() {
    setState(() {
      _mode = _Mode.closed;
      _editingId = null;
      _resetModes();
      _outline.clear();
    });
    _afterFrame(_addFocus.requestFocus);
  }

  void _onMapTap(GeoPoint point) {
    if (_picking) {
      setState(() {
        _picking = false;
        _lat.text = formatCoordinate(point.lat);
        _lon.text = formatCoordinate(point.lon);
        _problems = {..._problems}
          ..remove('lat')
          ..remove('lon');
      });
      Announcer.announceNow(context, 'Entrance set to ${formatPoint(point)}.');
      _nameFocus.requestFocus();
      return;
    }
    if (_outline.byId(_movingId) case final corner?) {
      final number = _outline.indexOf(corner) + 1;
      setState(() {
        _movingId = null;
        corner.set(point);
        _outlineEdited(corner);
      });
      Announcer.announceNow(
        context,
        'Corner $number moved to ${formatPoint(point)}.',
      );
      if (!_drawing) corner.latFocus.requestFocus();
      return;
    }
    if (_drawing) {
      _addCorner(point);
      return;
    }
    for (final b in widget.buildings) {
      if (pointInPolygon(point, b.outline)) {
        _startEdit(b);
        return;
      }
    }
    _startAdd(point);
  }

  void _togglePicking() {
    setState(() {
      _picking = !_picking;
      _drawing = false;
      _movingId = null;
    });
    Announcer.announceNow(
      context,
      _picking
          ? 'Click the map where the entrance is. Press Escape to stop.'
          : 'Stopped picking the entrance.',
    );
  }

  /// Scrolls the map into view and gives it focus, so arrow keys move it.
  void _showMap() {
    _afterFrame(() {
      final ctx = _mapKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx);
      _mapFocus.requestFocus();
    });
  }

  void _toggleDrawing() {
    if (_drawing) {
      // The bar under the map goes away; a button in it may have focus.
      final inBar = _barFocus.hasFocus;
      setState(() => _drawing = false);
      Announcer.announceNow(
        context,
        'Stopped drawing. The outline has '
        '${plural(_outline.length, 'corner')}.',
      );
      if (inBar) _afterFrame(_drawFocus.requestFocus);
      return;
    }
    setState(() {
      _drawing = true;
      _picking = false;
      _movingId = null;
    });
    Announcer.announceNow(
      context,
      'Drawing the outline. Click the map at each corner of the building, '
      'then choose Finish outline. Press Escape to stop.',
    );
    _showMap();
  }

  /// Marks the outline changed and clears the problems [corner] had.
  /// Call inside setState.
  void _outlineEdited([OutlineCorner? corner, String? field]) {
    _outlineChanged = true;
    final next = {..._problems}..remove(_outlineKey);
    if (corner != null) {
      for (final f in field == null ? const ['lat', 'lon'] : [field]) {
        next.remove('corner-${corner.id}-$f');
      }
    }
    _problems = next;
  }

  void _clearCornerProblems() {
    _problems = {
      for (final e in _problems.entries)
        if (e.key != _outlineKey && !e.key.startsWith('corner-'))
          e.key: e.value,
    };
  }

  void _addCorner(GeoPoint? at) {
    late OutlineCorner corner;
    setState(() {
      corner = _outline.add(at);
      _outlineEdited();
    });
    if (at == null) {
      Announcer.announceNow(
        context,
        'Added corner ${_outline.length}. Type its latitude and longitude.',
      );
      _afterFrame(corner.latFocus.requestFocus);
    } else {
      Announcer.announceNow(
        context,
        'Added corner ${_outline.length} at ${formatPoint(at)}.',
      );
    }
  }

  void _addMapCentre() {
    GeoPoint point;
    try {
      point = toGeoPoint(_controller.camera.center);
    } on Object {
      // Not laid out yet: the map shows its opening centre.
      point = widget.center ?? centerOf(_allPoints) ?? const GeoPoint(0, 0);
    }
    _addCorner(point);
  }

  void _undoCorner() {
    if (_outline.isEmpty) return;
    final last = _outline.corners.last;
    final number = _outline.length;
    setState(() {
      if (_movingId == last.id) _movingId = null;
      _outline.remove(last);
      _outlineEdited(last);
    });
    Announcer.announceNow(context, 'Removed corner $number. ${_cornersLeft()}');
    // The Undo button is disabled once nothing is left to undo.
    if (_outline.isEmpty) _afterFrame(_mapFocus.requestFocus);
  }

  void _clearOutline() {
    if (_outline.isEmpty) return;
    setState(() {
      _outline.clear();
      _movingId = null;
      _outlineChanged = true;
      _clearCornerProblems();
    });
    Announcer.announceNow(
      context,
      _mode == _Mode.editing
          ? 'Outline cleared. Cancel keeps the saved outline.'
          : 'Outline cleared.',
    );
    // The Clear button is now disabled: move focus somewhere sensible.
    _afterFrame(_drawing ? _mapFocus.requestFocus : _drawFocus.requestFocus);
  }

  void _removeCorner(OutlineCorner corner) {
    final index = _outline.indexOf(corner);
    if (index < 0) return;
    setState(() {
      if (_movingId == corner.id) _movingId = null;
      _outline.remove(corner);
      _outlineEdited(corner);
    });
    Announcer.announceNow(
      context,
      'Removed corner ${index + 1}. ${_cornersLeft()}',
    );
    // The focused Remove button is gone: focus the corner that took its
    // place, else the one before, else "Add corner".
    final corners = _outline.corners;
    final FocusNode next = corners.isEmpty
        ? _addCornerFocus
        : corners[math.min(index, corners.length - 1)].latFocus;
    _afterFrame(next.requestFocus);
  }

  String _cornersLeft() => switch (_outline.length) {
    0 => 'No corners left.',
    1 => '1 corner left.',
    final n => '$n corners left.',
  };

  void _toggleMove(OutlineCorner corner) {
    final number = _outline.indexOf(corner) + 1;
    if (_movingId == corner.id) {
      setState(() => _movingId = null);
      Announcer.announceNow(context, 'Stopped moving corner $number.');
      return;
    }
    setState(() {
      _movingId = corner.id;
      _picking = false;
    });
    Announcer.announceNow(
      context,
      'Click the map where corner $number goes. Press Escape to stop.',
    );
    _afterFrame(() {
      final ctx = _mapKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx);
    });
  }

  /// Escape stops picking, moving or drawing. Otherwise it is left for
  /// the screen around the editor, such as a dialog that closes on Escape.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_mapBusy) {
      return KeyEventResult.ignored;
    }
    if (_picking) {
      _togglePicking();
    } else if (_outline.byId(_movingId) case final corner?) {
      _toggleMove(corner);
    } else if (_drawing) {
      _toggleDrawing();
    }
    return KeyEventResult.handled;
  }

  /// The problems with the corners and the outline, keyed like
  /// [_problems]. With no corners there is no problem unless [required].
  Map<String, String> _outlineProblems({bool required = false}) {
    final problems = <String, String>{};
    if (_outline.isEmpty) {
      if (required) problems[_outlineKey] = outlineProblem(const [])!;
      return problems;
    }
    for (final c in _outline.corners) {
      if (latitudeProblem(c.lat.text) case final p?) {
        problems['corner-${c.id}-lat'] = p;
      }
      if (longitudeProblem(c.lon.text) case final p?) {
        problems['corner-${c.id}-lon'] = p;
      }
    }
    if (problems.isNotEmpty) {
      problems[_outlineKey] =
          'Some corners need a change. The problems are shown by their '
          'fields.';
      return problems;
    }
    if (outlineProblem(_outline.points!) case final p?) {
      problems[_outlineKey] = p;
    }
    return problems;
  }

  void _finishOutline() {
    final problems = _outlineProblems(required: true);
    if (problems.isNotEmpty) {
      setState(() {
        _clearCornerProblems();
        _problems = {..._problems, ...problems};
      });
      Announcer.announceNow(
        context,
        'Outline not finished. ${problems[_outlineKey]}',
      );
      return;
    }
    setState(() {
      _drawing = false;
      _movingId = null;
      _clearCornerProblems();
    });
    Announcer.announceNow(
      context,
      'Outline finished with ${plural(_outline.length, 'corner')}. Save the '
      'building to keep it.',
    );
    _afterFrame(() {
      final ctx = _drawFocus.context;
      if (ctx != null) Scrollable.ensureVisible(ctx);
      _drawFocus.requestFocus();
    });
  }

  static String _slug(String text) {
    final s = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? 'building' : s;
  }

  String _uniqueId(String base) {
    final taken = {for (final b in widget.buildings) b.id};
    if (!taken.contains(base)) return base;
    var n = 2;
    while (taken.contains('$base-$n')) {
      n++;
    }
    return '$base-$n';
  }

  void _save() {
    final editing = _byId(_editingId);
    final name = _name.text.trim();
    final acronym = _acronym.text.trim();
    final latText = _lat.text.trim();
    final lonText = _lon.text.trim();
    final problems = <String, String>{};
    if (name.isEmpty) problems['name'] = 'Enter the building name.';
    if (acronym.isNotEmpty &&
        widget.buildings.any(
          (b) =>
              b.id != editing?.id &&
              (b.acronym ?? '').trim().toUpperCase() == acronym.toUpperCase(),
        )) {
      problems['acronym'] = 'Another building already uses this acronym.';
    }
    // An outline left as it was saved (such as one from OpenStreetMap) is
    // kept exactly, without re-checking it.
    final List<GeoPoint> outline;
    if (!_outlineChanged) {
      outline = editing?.outline ?? const [];
    } else {
      final outlineProblems = _outlineProblems();
      problems.addAll(outlineProblems);
      outline = outlineProblems.isEmpty
          ? (_outline.points ?? const [])
          : const [];
    }
    // A drawn outline with a problem has its own message; the entrance
    // is not asked for as well.
    final hasOutline =
        openRing(outline).length >= 3 || problems.containsKey(_outlineKey);
    if (latText.isEmpty && lonText.isEmpty) {
      if (!hasOutline) {
        problems['lat'] =
            'Enter the entrance, pick it on the map or draw an outline, so '
            'the building shows on the map.';
      }
    } else {
      if (latitudeProblem(latText) case final p?) problems['lat'] = p;
      if (longitudeProblem(lonText) case final p?) problems['lon'] = p;
    }
    if (problems.isNotEmpty) {
      setState(() => _problems = problems);
      final fields = problems.keys.where((k) => k != _outlineKey).length;
      final outlineNote = problems[_outlineKey];
      final summary = switch (fields) {
        0 => 'Building not saved.',
        1 => 'Building not saved. One field needs a change.',
        _ => 'Building not saved. $fields fields need a change.',
      };
      Announcer.announceNow(
        context,
        outlineNote == null ? summary : '$summary Outline: $outlineNote',
      );
      return;
    }
    final aliases = <String>[];
    for (final a in _aliases.text.split(',')) {
      final t = a.trim();
      if (t.isNotEmpty && !aliases.contains(t)) aliases.add(t);
    }
    final entrance = latText.isEmpty
        ? null
        : GeoPoint(parseCoordinate(latText)!, parseCoordinate(lonText)!);
    final List<Building> next;
    if (editing == null) {
      final added = Building(
        id: _uniqueId(_slug(acronym.isEmpty ? name : acronym)),
        name: name,
        acronym: acronym.isEmpty ? null : acronym,
        aliases: aliases,
        outline: outline,
        entrance: entrance,
      );
      next = [...widget.buildings, added];
    } else {
      final updated = Building(
        id: editing.id,
        name: name,
        acronym: acronym.isEmpty ? null : acronym,
        aliases: aliases,
        outline: outline,
        entrance: entrance,
        osmId: editing.osmId,
      );
      next = [
        for (final b in widget.buildings) b.id == editing.id ? updated : b,
      ];
    }
    widget.onChanged(next);
    Announcer.announceNow(context, 'Saved $name.');
    _close();
  }

  Future<void> _delete(Building b) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${b.name}?',
      message:
          'The building is removed from the map and the building list. '
          'Rooms in it stop matching until it is added again.',
      confirmLabel: 'Delete building',
      destructive: true,
    );
    if (!ok || !mounted) return;
    widget.onChanged([
      for (final other in widget.buildings)
        if (other.id != b.id) other,
    ]);
    if (_editingId == b.id) {
      _close();
    } else {
      // The focused Delete button is gone: move focus somewhere sensible.
      _afterFrame(_addFocus.requestFocus);
    }
    Announcer.announceNow(context, 'Deleted ${b.name}.');
  }

  String _mapLabel() {
    final count = plural(widget.buildings.length, 'building');
    if (_drawing) {
      return 'Map of $count, drawing an outline of '
          '${plural(_outline.length, 'corner')}. Each click adds the next '
          'corner. The corner list below the map gives the same corners as '
          'text.';
    }
    return 'Map of $count. Click an empty spot to add a building there, or '
        'a building to edit it. The building list below gives the same '
        'information as text.';
  }

  /// The outline being edited, its numbered corners and the entrance.
  List<Widget> _draftLayers(ColorScheme cs, TextScaler scaler) {
    if (_mode == _Mode.closed) return const [];
    final corners = _outline.drawable;
    final points = [for (final (_, p) in corners) toLatLng(p)];
    final crossing = _problems.containsKey(_outlineKey);
    final draft = _draftEntrance;
    final pinSize = BuildingMarker.measure('Entrance', null, scaler);
    final dot = _CornerDot.measure(scaler);
    return [
      if (points.length >= 3)
        PolygonLayer(
          polygonLabels: false,
          polygons: [
            Polygon(
              points: points,
              color: cs.primary.withValues(alpha: 0.18),
              borderColor: cs.primary,
              borderStrokeWidth: 4,
              pattern: crossing
                  ? StrokePattern.dashed(segments: const [10, 6])
                  : const StrokePattern.solid(),
            ),
          ],
        )
      else if (points.length == 2)
        PolylineLayer(
          polylines: [
            Polyline(points: points, color: cs.primary, strokeWidth: 4),
          ],
        ),
      MarkerLayer(
        markers: [
          if (draft != null)
            Marker(
              point: toLatLng(draft),
              width: pinSize.width,
              height: pinSize.height,
              child: const BuildingMarker(
                spec: StatusSpec('Entrance', Icons.place, Tone.info),
                title: 'Entrance',
              ),
            ),
          for (final (number, p) in corners)
            Marker(
              key: ValueKey('outline-corner-$number'),
              point: toLatLng(p),
              width: dot,
              height: dot,
              child: _CornerDot(
                number: number,
                moving: _outline.corners[number - 1].id == _movingId,
              ),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final center =
        widget.center ?? centerOf(_allPoints) ?? const GeoPoint(0, 0);
    final fit = widget.center == null ? fitPoints(_allPoints) : null;
    final moving = _outline.byId(_movingId);
    final map = KitMap(
      controller: _controller,
      focusNode: _mapFocus,
      initialCenter: center,
      initialZoom: widget.center == null && _allPoints.isEmpty ? 3 : 16,
      initialFit: fit,
      semanticLabel: _mapLabel(),
      onTap: _onMapTap,
      overlay: _picking
          ? _MapBanner(
              icon: Icons.place,
              text: 'Click the map where the entrance is.',
            )
          : moving != null
          ? _MapBanner(
              icon: Icons.open_with,
              text:
                  'Click the map where corner '
                  '${_outline.indexOf(moving) + 1} goes.',
            )
          : null,
      layers: [
        ...campusLayers(
          context,
          // The building being edited is drawn from the form instead.
          buildings: [
            for (final b in widget.buildings)
              if (b.id != _editingId) b,
          ],
          onBuildingTap: (id) {
            if (_mapBusy) return;
            if (_byId(id) case final b?) _startEdit(b);
          },
        ),
        ..._draftLayers(cs, scaler),
        if (_drawing) const MapCrosshair(),
      ],
    );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(key: _mapKey, height: 400, child: map),
          if (_drawing) ...[const SizedBox(height: 12), _drawingBar(cs)],
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                focusNode: _addFocus,
                onPressed: () => _startAdd(),
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('Add building'),
              ),
            ],
          ),
          if (_mode != _Mode.closed) ...[const SizedBox(height: 16), _form(cs)],
          const SizedBox(height: 16),
          Heading('Buildings (${widget.buildings.length})', level: 3),
          const SizedBox(height: 8),
          if (widget.buildings.isEmpty)
            const Text(
              'No buildings yet. Add one with the button above or by '
              'clicking the map.',
            )
          else
            for (final b in widget.buildings) _row(b, cs),
        ],
      ),
    );
  }

  /// The controls for drawing, right under the map where the clicks are.
  Widget _drawingBar(ColorScheme cs) {
    final problem = _problems[_outlineKey];
    final bar = Container(
      key: const ValueKey('outline-drawing-bar'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.primary, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.draw_outlined, color: cs.onSurface),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Drawing the outline: '
                  '${plural(_outline.length, 'corner')}. Click the map at '
                  'each corner of the building, in order around it.',
                  style: TextStyle(color: cs.onSurface),
                ),
              ),
            ],
          ),
          if (problem != null) ...[
            const SizedBox(height: 8),
            _ProblemText(problem),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _outline.isEmpty ? null : _undoCorner,
                icon: const Icon(Icons.undo),
                label: const Text('Undo last corner'),
              ),
              OutlinedButton.icon(
                onPressed: _addMapCentre,
                icon: const Icon(Icons.my_location),
                label: const Text('Add the map centre as a corner'),
              ),
              TextButton.icon(
                onPressed: _outline.isEmpty ? null : _clearOutline,
                icon: const Icon(Icons.layers_clear_outlined),
                label: const Text('Clear outline'),
              ),
              FilledButton.icon(
                onPressed: _finishOutline,
                icon: const Icon(Icons.check),
                label: const Text('Finish outline'),
              ),
            ],
          ),
        ],
      ),
    );
    return Focus(
      focusNode: _barFocus,
      canRequestFocus: false,
      skipTraversal: true,
      child: bar,
    );
  }

  Widget _row(Building b, ColorScheme cs) {
    final facts = [
      if (b.entrance case final e?) 'Entrance ${formatPoint(e)}',
      if (openRing(b.outline).length >= 3)
        'Outline of ${openRing(b.outline).length} points'
      else
        'No outline',
      if (b.aliases.isNotEmpty) 'Other names: ${b.aliases.join(', ')}',
    ];
    final editing = b.id == _editingId;
    return Card(
      key: ValueKey('building-row-${b.id}'),
      color: editing ? cs.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 200),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    buildingDisplayName(b) + (editing ? ' (editing)' : ''),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(facts.join('. '), style: TextStyle(color: cs.onSurface)),
                ],
              ),
            ),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () => _startEdit(b),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text('Edit', semanticsLabel: 'Edit ${b.name}'),
                ),
                TextButton.icon(
                  onPressed: () => _delete(b),
                  icon: const Icon(Icons.delete_outline),
                  label: Text('Delete', semanticsLabel: 'Delete ${b.name}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _deco(String label, String key, {String? helper}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
        errorText: _problems[key],
        errorMaxLines: 4,
        border: const OutlineInputBorder(),
      );

  /// Two coordinate fields side by side, or one above the other when the
  /// column is narrow, followed by [extra].
  Widget _coordinateRow(
    Widget Function(double width) lat,
    Widget Function(double width) lon, {
    List<Widget> extra = const [],
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final fieldWidth = math.min(
        constraints.maxWidth,
        240 * MediaQuery.textScalerOf(context).scale(1),
      );
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [lat(fieldWidth), lon(fieldWidth), ...extra],
      );
    },
  );

  static const TextInputType _coordinateKeyboard =
      TextInputType.numberWithOptions(signed: true, decimal: true);

  Widget _form(ColorScheme cs) {
    final editing = _byId(_editingId);
    final title = editing == null ? 'Add building' : 'Edit ${editing.name}';
    return Card(
      key: _formKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Heading(title, level: 3),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                focusNode: _nameFocus,
                decoration: _deco(
                  'Name',
                  'name',
                  helper: 'Such as Science Hall.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _acronym,
                decoration: _deco(
                  'Acronym (optional)',
                  'acronym',
                  helper: 'The short code in room and host names, such as SCI.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _aliases,
                decoration: _deco(
                  'Other names (optional)',
                  'aliases',
                  helper:
                      'Other spellings sources use, separated by commas, '
                      'such as Sciences, SCIH.',
                ),
              ),
              const SizedBox(height: 12),
              _coordinateRow(
                (width) => SizedBox(
                  width: width,
                  child: TextField(
                    controller: _lat,
                    onChanged: (_) => setState(() {}),
                    keyboardType: _coordinateKeyboard,
                    decoration: _deco('Entrance latitude', 'lat'),
                  ),
                ),
                (width) => SizedBox(
                  width: width,
                  child: TextField(
                    controller: _lon,
                    onChanged: (_) => setState(() {}),
                    keyboardType: _coordinateKeyboard,
                    decoration: _deco('Entrance longitude', 'lon'),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              ..._outlineSection(cs),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(onPressed: _save, child: const Text('Save')),
                  OutlinedButton.icon(
                    onPressed: _togglePicking,
                    icon: Icon(_picking ? Icons.close : Icons.place_outlined),
                    label: Text(
                      _picking
                          ? 'Stop picking the entrance'
                          : 'Pick the entrance on the map',
                    ),
                  ),
                  TextButton(onPressed: _close, child: const Text('Cancel')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The outline's corner list: the keyboard and screen reader way to
  /// draw and edit the outline, and the text equivalent of the drawing.
  List<Widget> _outlineSection(ColorScheme cs) {
    final corners = _outline.corners;
    final problem = _problems[_outlineKey];
    return [
      Heading('Outline (${plural(corners.length, 'corner')})', level: 4),
      const SizedBox(height: 4),
      Text(
        'Optional. The outline shows the building\'s shape on the map. '
        'Draw it by clicking each corner on the map, or add the corners '
        'here in order around the building.',
        style: TextStyle(color: cs.onSurface),
      ),
      if (problem != null) ...[
        const SizedBox(height: 8),
        _ProblemText(problem),
      ],
      const SizedBox(height: 12),
      if (corners.isEmpty)
        const Text('No outline yet.')
      else
        for (var i = 0; i < corners.length; i++) ...[
          _cornerRow(i, corners[i]),
          const SizedBox(height: 12),
        ],
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            focusNode: _drawFocus,
            onPressed: _toggleDrawing,
            icon: Icon(_drawing ? Icons.close : Icons.draw_outlined),
            label: Text(_drawing ? 'Stop drawing' : 'Draw outline on the map'),
          ),
          OutlinedButton.icon(
            focusNode: _addCornerFocus,
            onPressed: () => _addCorner(null),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Add corner'),
          ),
          // While drawing, these sit under the map instead.
          if (!_drawing) ...[
            OutlinedButton.icon(
              onPressed: _addMapCentre,
              icon: const Icon(Icons.my_location),
              label: const Text('Add the map centre as a corner'),
            ),
            TextButton.icon(
              onPressed: corners.isEmpty ? null : _clearOutline,
              icon: const Icon(Icons.layers_clear_outlined),
              label: const Text('Clear outline'),
            ),
          ],
        ],
      ),
    ];
  }

  Widget _cornerRow(int index, OutlineCorner corner) {
    final number = index + 1;
    final moving = corner.id == _movingId;
    return KeyedSubtree(
      key: ValueKey('outline-corner-row-${corner.id}'),
      child: _coordinateRow(
        (width) => SizedBox(
          width: width,
          child: TextField(
            controller: corner.lat,
            focusNode: corner.latFocus,
            onChanged: (_) => setState(() => _outlineEdited(corner, 'lat')),
            keyboardType: _coordinateKeyboard,
            decoration: _deco(
              'Corner $number latitude',
              'corner-${corner.id}-lat',
            ),
          ),
        ),
        (width) => SizedBox(
          width: width,
          child: TextField(
            controller: corner.lon,
            onChanged: (_) => setState(() => _outlineEdited(corner, 'lon')),
            keyboardType: _coordinateKeyboard,
            decoration: _deco(
              'Corner $number longitude',
              'corner-${corner.id}-lon',
            ),
          ),
        ),
        extra: [
          TextButton.icon(
            onPressed: () => _toggleMove(corner),
            icon: Icon(moving ? Icons.close : Icons.open_with),
            label: Text(
              moving ? 'Stop moving' : 'Move on the map',
              semanticsLabel: moving
                  ? 'Stop moving corner $number'
                  : 'Move corner $number on the map',
            ),
          ),
          TextButton.icon(
            onPressed: () => _removeCorner(corner),
            icon: const Icon(Icons.remove_circle_outline),
            label: Text('Remove', semanticsLabel: 'Remove corner $number'),
          ),
        ],
      ),
    );
  }
}

/// A problem with the outline as a whole: an error icon and the words.
class _ProblemText extends StatelessWidget {
  const _ProblemText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      key: const ValueKey('outline-problem'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, color: cs.error),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(color: cs.error)),
        ),
      ],
    );
  }
}

/// A numbered corner of the outline being drawn. Hidden from screen
/// readers with the rest of the map; the corner list says the same.
class _CornerDot extends StatelessWidget {
  const _CornerDot({required this.number, this.moving = false});

  final int number;
  final bool moving;

  static const double _fontSize = 12;

  /// The dot's diameter at the current text size.
  static double measure(TextScaler scaler) => scaler.scale(_fontSize) * 2 + 8;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = moving ? cs.tertiary : cs.primary;
    final fg = moving ? cs.onTertiary : cs.onPrimary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: cs.surface, width: 2),
      ),
      child: Center(
        child: Text(
          '$number',
          style: TextStyle(
            color: fg,
            fontSize: _fontSize,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// A note over the map while its next click sets a point.
class _MapBanner extends StatelessWidget {
  const _MapBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.primary, width: 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: cs.onSurface),
          const SizedBox(width: 6),
          Flexible(
            child: Text(text, style: TextStyle(color: cs.onSurface)),
          ),
        ],
      ),
    );
  }
}
