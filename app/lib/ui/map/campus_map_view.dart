import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/status_chip.dart';
import '../widgets/time_text.dart';
import 'building_impact.dart';
import 'geo_utils.dart';
import 'kit_map.dart';
import 'map_markers.dart';

/// The campus map: building outlines coloured by impact, with a pattern
/// and a label marker ("SCI, 12 offline") for each, plus [extraMarkers].
///
/// It fills the space its parent gives it; with unbounded height it takes
/// 420 pixels. The drawing is hidden from screen readers: every screen
/// that shows it must also list the same buildings and counts as text
/// (WCAG 1.1.1). Use [MapLegend] with [impactLegendEntries] for the key.
///
/// Clicking a building's outline or marker calls [onBuildingTap]. The
/// selected building gets a thicker outline and a ring, and the map moves
/// to it when it is off screen.
///
/// With [onMapTap], clicking anywhere else on the map reports that point.
/// For the keyboard, the map then shows a crosshair at its centre and a
/// [centerPickLabel] button: move the map with the arrow keys and press
/// the button to pick the point under the crosshair.
class CampusMapView extends StatefulWidget {
  /// Creates the map.
  const CampusMapView({
    super.key,
    required this.buildings,
    this.impact = const {},
    this.selectedBuildingId,
    this.onBuildingTap,
    this.onMapTap,
    this.centerPickLabel = 'Use the point under the crosshair',
    this.center,
    this.zoom,
    this.extraMarkers = const [],
  });

  /// The buildings to draw.
  final List<Building> buildings;

  /// Impact by building ID. Buildings without an entry are drawn plain,
  /// with their name only.
  final Map<String, BuildingImpact> impact;

  /// The selected building, or null.
  final String? selectedBuildingId;

  /// Called with a building's ID when it is clicked.
  final ValueChanged<String>? onBuildingTap;

  /// Called with the point clicked on the map. When [onBuildingTap] is set
  /// too, clicks on a building go there instead. The [centerPickLabel]
  /// button calls it with the map's centre.
  final ValueChanged<GeoPoint>? onMapTap;

  /// The label of the button that picks the map's centre for [onMapTap].
  final String centerPickLabel;

  /// The opening centre. Without it the map fits every building.
  final GeoPoint? center;

  /// The opening zoom (16 by default).
  final double? zoom;

  /// Other points to show, such as the AV shop.
  final List<MapMarkerData> extraMarkers;

  @override
  State<CampusMapView> createState() => _CampusMapViewState();
}

class _CampusMapViewState extends State<CampusMapView> {
  final MapController _controller = MapController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<GeoPoint> get _allPoints => [
    for (final b in widget.buildings) ...buildingPoints(b),
  ];

  GeoPoint get _initialCenter =>
      widget.center ?? centerOf(_allPoints) ?? const GeoPoint(0, 0);

  double get _initialZoom =>
      widget.zoom ?? (widget.center == null && _allPoints.isEmpty ? 3 : 16);

  CameraFit? get _initialFit =>
      widget.center == null ? fitPoints(_allPoints) : null;

  @override
  void didUpdateWidget(CampusMapView old) {
    super.didUpdateWidget(old);
    if (widget.center != old.center || widget.zoom != old.zoom) {
      _move(_reset);
    } else if (old.buildings.isEmpty &&
        widget.buildings.isNotEmpty &&
        widget.center == null) {
      _move(_reset);
    }
    final selected = widget.selectedBuildingId;
    if (selected != null && selected != old.selectedBuildingId) {
      _move(() => _showBuilding(selected));
    }
  }

  void _move(VoidCallback action) {
    // The controller is attached once the map has been laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        action();
      } on Object {
        // Not attached yet: the map opens at the right place anyway.
      }
    });
  }

  void _reset() {
    final fit = _initialFit;
    if (fit != null) {
      _controller.fitCamera(fit);
    } else {
      _controller.move(toLatLng(_initialCenter), _initialZoom);
    }
  }

  void _showBuilding(String id) {
    final b = widget.buildings.where((b) => b.id == id).firstOrNull;
    final point = b?.centroid;
    if (point == null) return;
    final camera = _controller.camera;
    if (!camera.visibleBounds.contains(toLatLng(point))) {
      _controller.move(toLatLng(point), camera.zoom);
    }
  }

  void _onTap(GeoPoint point) {
    final onTap = widget.onBuildingTap;
    if (onTap != null) {
      for (final b in widget.buildings) {
        if (pointInPolygon(point, b.outline)) {
          onTap(b.id);
          return;
        }
      }
    }
    widget.onMapTap?.call(point);
  }

  void _pickCenter() {
    final onMapTap = widget.onMapTap;
    if (onMapTap == null) return;
    GeoPoint point;
    try {
      point = toGeoPoint(_controller.camera.center);
    } on Object {
      // Not laid out yet: the map shows its opening centre.
      point = _initialCenter;
    }
    onMapTap(point);
  }

  String _summary() {
    final count = widget.buildings.length;
    if (count == 0) return 'Campus map. No buildings yet.';
    if (widget.impact.isEmpty) {
      return 'Campus map with ${plural(count, 'building')}.';
    }
    final hit = widget.buildings
        .where((b) => (widget.impact[b.id]?.offline ?? 0) > 0)
        .length;
    return 'Campus map with ${plural(count, 'building')}; $hit with devices '
        'offline. The building list gives the same information as text.';
  }

  @override
  Widget build(BuildContext context) {
    final picks = widget.onMapTap != null;
    final map = KitMap(
      controller: _controller,
      initialCenter: _initialCenter,
      initialZoom: _initialZoom,
      initialFit: _initialFit,
      onReset: _reset,
      semanticLabel: _summary(),
      semanticHint: picks
          ? '$kitMapKeyboardHint Click a point, or move the map and use '
                '"${widget.centerPickLabel}".'
          : kitMapKeyboardHint,
      onTap: _onTap,
      overlay: picks
          ? _CenterPickButton(
              label: widget.centerPickLabel,
              onPressed: _pickCenter,
            )
          : null,
      layers: [
        ...campusLayers(
          context,
          buildings: widget.buildings,
          impact: widget.impact,
          selectedBuildingId: widget.selectedBuildingId,
          onBuildingTap: widget.onBuildingTap,
          extraMarkers: widget.extraMarkers,
        ),
        if (picks) const MapCrosshair(),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.hasBoundedHeight
          ? map
          : SizedBox(height: 420, child: map),
    );
  }
}

/// The button over the map that picks the point under the crosshair.
class _CenterPickButton extends StatelessWidget {
  const _CenterPickButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.my_location),
      label: Text(label),
    );
  }
}

/// A crosshair at the map's centre, for [CampusMapView.centerPickLabel] and
/// other maps that act on the point under it.
/// Drawn in two colours so it shows on light and dark tiles alike.
class MapCrosshair extends StatelessWidget {
  /// Creates the crosshair.
  const MapCrosshair({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IgnorePointer(
      key: const ValueKey('map-crosshair'),
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(Icons.add, size: 40, color: cs.surface),
            Icon(Icons.add, size: 32, color: cs.onSurface),
          ],
        ),
      ),
    );
  }
}

/// The building outlines and markers of a [CampusMapView], for maps in the
/// kit that add their own layers or tap handling.
List<Widget> campusLayers(
  BuildContext context, {
  required List<Building> buildings,
  Map<String, BuildingImpact> impact = const {},
  String? selectedBuildingId,
  ValueChanged<String>? onBuildingTap,
  List<MapMarkerData> extraMarkers = const [],
}) {
  final cs = Theme.of(context).colorScheme;
  final scaler = MediaQuery.textScalerOf(context);
  final selectedId = selectedBuildingId;
  final polygons = <Polygon<String>>[];
  final markers = <Marker>[];
  // Draw the selected building last, so its outline is on top.
  final ordered = [
    for (final b in buildings)
      if (b.id != selectedId) b,
    ...buildings.where((b) => b.id == selectedId),
  ];
  for (final b in ordered) {
    final selected = b.id == selectedId;
    final hit = impact[b.id];
    final spec = hit == null ? plainBuildingSpec : impactSpec(hit.level);
    final (bg, _) = toneColors(cs, spec.tone);
    final ring = openRing(b.outline);
    if (ring.length >= 3) {
      polygons.add(
        Polygon<String>(
          points: [for (final p in ring) toLatLng(p)],
          color: bg.withValues(alpha: hit == null ? 0.45 : 0.6),
          borderColor: selected ? cs.primary : toneBorder(cs, spec.tone),
          borderStrokeWidth: selected
              ? 5
              : hit == null || hit.level == ImpactLevel.noDevices
              ? 1.5
              : 3,
          pattern: selected
              ? const StrokePattern.solid()
              : impactPattern(hit?.level),
          hitValue: b.id,
        ),
      );
    }
    final point = b.centroid;
    if (point == null || !point.isValid) continue;
    final title = buildingShortName(b);
    final detail = hit?.shortText;
    final size = BuildingMarker.measure(
      title,
      detail,
      scaler,
      selected: selected,
    );
    markers.add(
      Marker(
        key: ValueKey('building-marker-${b.id}'),
        point: toLatLng(point),
        width: size.width,
        height: size.height,
        child: BuildingMarker(
          spec: spec,
          title: title,
          detail: detail,
          selected: selected,
          onTap: onBuildingTap == null ? null : () => onBuildingTap(b.id),
        ),
      ),
    );
  }
  for (final m in extraMarkers) {
    if (!m.point.isValid) continue;
    final size = BuildingMarker.measure(m.label, null, scaler);
    markers.add(
      Marker(
        key: ValueKey('extra-marker-${m.id}'),
        point: toLatLng(m.point),
        width: size.width,
        height: size.height,
        child: BuildingMarker(
          spec: StatusSpec(m.label, m.icon, Tone.info),
          title: m.label,
        ),
      ),
    );
  }
  return [
    PolygonLayer<String>(polygons: polygons, polygonLabels: false),
    MarkerLayer(markers: markers),
  ];
}
