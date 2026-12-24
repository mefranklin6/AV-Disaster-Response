import 'dart:math' as math;

import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/announcer.dart';
import '../widgets/heading.dart';
import 'campus_area.dart';
import 'geo_utils.dart';
import 'kit_map.dart';

/// Picks the campus area: move and zoom the map until it shows the campus,
/// then choose "Use this view as the campus area". The four corner fields
/// below the map are the keyboard and screen reader alternative, and show
/// the chosen area as numbers.
///
/// Keyboard: with the map focused, arrow keys move it and plus and minus
/// zoom. The map is 360 pixels tall; place the picker in a scroll view.
class CampusAreaPicker extends StatefulWidget {
  /// Creates the picker.
  const CampusAreaPicker({
    super.key,
    this.initialCenter,
    this.initialZoom = 15,
    this.initialArea,
    required this.onChanged,
  });

  /// Where the map opens when there is no [initialArea].
  final GeoPoint? initialCenter;

  /// The opening zoom when there is no [initialArea].
  final double initialZoom;

  /// The area chosen before, drawn on the map and filled into the fields.
  final CampusArea? initialArea;

  /// Called with each area the user chooses.
  final ValueChanged<CampusArea> onChanged;

  /// Building import from OpenStreetMap takes at most this many degrees on
  /// each side.
  static const double maxImportSpanDegrees = 0.1;

  @override
  State<CampusAreaPicker> createState() => _CampusAreaPickerState();
}

class _CampusAreaPickerState extends State<CampusAreaPicker> {
  final MapController _controller = MapController();
  late CampusArea? _area = widget.initialArea;
  late final List<TextEditingController> _fields = List.generate(
    4,
    (_) => TextEditingController(),
  );
  List<String?> _problems = const [null, null, null, null];

  static const List<String> _labels = [
    'South-west latitude',
    'South-west longitude',
    'North-east latitude',
    'North-east longitude',
  ];

  @override
  void initState() {
    super.initState();
    _fill(_area);
  }

  @override
  void didUpdateWidget(CampusAreaPicker old) {
    super.didUpdateWidget(old);
    if (widget.initialArea != old.initialArea && widget.initialArea != _area) {
      setState(() => _area = widget.initialArea);
      _fill(_area);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  void _fill(CampusArea? area) {
    if (area == null) return;
    _fields[0].text = formatCoordinate(area.southWest.lat);
    _fields[1].text = formatCoordinate(area.southWest.lon);
    _fields[2].text = formatCoordinate(area.northEast.lat);
    _fields[3].text = formatCoordinate(area.northEast.lon);
  }

  void _choose(CampusArea area) {
    setState(() {
      _area = area;
      _problems = const [null, null, null, null];
    });
    _fill(area);
    widget.onChanged(area);
    Announcer.announceNow(context, 'Campus area set. ${_describe(area)}');
  }

  void _useView() {
    final MapCamera camera;
    try {
      camera = _controller.camera;
    } on Object {
      return;
    }
    final b = camera.visibleBounds;
    _choose(
      CampusArea(
        southWest: GeoPoint(b.south, b.west),
        northEast: GeoPoint(b.north, b.east),
      ),
    );
  }

  void _useFields() {
    final texts = [for (final f in _fields) f.text];
    final problems = <String?>[
      latitudeProblem(texts[0]),
      longitudeProblem(texts[1]),
      latitudeProblem(texts[2]),
      longitudeProblem(texts[3]),
    ];
    if (problems.every((p) => p == null)) {
      final v = [for (final t in texts) parseCoordinate(t)!];
      if (v[2] <= v[0]) {
        problems[2] =
            'North-east latitude must be greater than south-west latitude.';
      }
      if (v[3] <= v[1]) {
        problems[3] =
            'North-east longitude must be greater than south-west longitude.';
      }
    }
    if (problems.any((p) => p != null)) {
      setState(() => _problems = problems);
      final count = problems.where((p) => p != null).length;
      Announcer.announceNow(
        context,
        'Campus area not set. ${count == 1 ? 'One field needs' : '$count fields need'} '
        'a change.',
      );
      return;
    }
    final v = [for (final t in texts) parseCoordinate(t)!];
    final area = CampusArea(
      southWest: GeoPoint(v[0], v[1]),
      northEast: GeoPoint(v[2], v[3]),
    );
    _choose(area);
    try {
      _controller.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds(
            toLatLng(area.southWest),
            toLatLng(area.northEast),
          ),
          padding: const EdgeInsets.all(24),
        ),
      );
    } on Object {
      // The map is not laid out yet; it opens on the area next time.
    }
  }

  static String _describe(CampusArea a) {
    final height = a.southWest.distanceTo(
      GeoPoint(a.northEast.lat, a.southWest.lon),
    );
    final width = a.southWest.distanceTo(
      GeoPoint(a.southWest.lat, a.northEast.lon),
    );
    String km(double m) =>
        m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${m.round()} m';
    return 'From ${formatPoint(a.southWest)} to ${formatPoint(a.northEast)}, '
        'about ${km(width)} wide and ${km(height)} tall.';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final area = _area;
    final center = area?.center ?? widget.initialCenter ?? const GeoPoint(0, 0);
    final fit = area == null
        ? null
        : CameraFit.bounds(
            bounds: LatLngBounds(
              toLatLng(area.southWest),
              toLatLng(area.northEast),
            ),
            padding: const EdgeInsets.all(24),
          );
    final tooBig =
        area != null &&
        (area.latSpan > CampusAreaPicker.maxImportSpanDegrees ||
            area.lonSpan > CampusAreaPicker.maxImportSpanDegrees);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Move and zoom the map until it shows the whole campus, then choose '
          '"Use this view as the campus area". Or type the corners below.',
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 360,
          child: KitMap(
            controller: _controller,
            initialCenter: center,
            initialZoom: widget.initialCenter == null && area == null
                ? 3
                : widget.initialZoom,
            initialFit: fit,
            semanticLabel: area == null
                ? 'Map for choosing the campus area. No area chosen yet.'
                : 'Map for choosing the campus area. ${_describe(area)}',
            layers: [
              if (area != null)
                PolygonLayer(
                  polygons: [
                    Polygon(
                      points: [
                        toLatLng(area.southWest),
                        toLatLng(
                          GeoPoint(area.northEast.lat, area.southWest.lon),
                        ),
                        toLatLng(area.northEast),
                        toLatLng(
                          GeoPoint(area.southWest.lat, area.northEast.lon),
                        ),
                      ],
                      color: cs.primary.withValues(alpha: 0.08),
                      borderColor: cs.primary,
                      borderStrokeWidth: 3,
                      pattern: StrokePattern.dashed(segments: const [12, 6]),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _useView,
              icon: const Icon(Icons.crop_free),
              label: const Text('Use this view as the campus area'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          area == null
              ? 'No campus area chosen yet.'
              : 'Campus area: ${_describe(area)}',
        ),
        if (tooBig) ...[
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber, size: 20, color: cs.onSurface),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Warning: this area is more than 0.1 degrees across. '
                  'Building import from OpenStreetMap needs a smaller area; '
                  'zoom in and choose again.',
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        const Heading('Campus area as coordinates', level: 3),
        const SizedBox(height: 4),
        Text(
          'Decimal degrees. South and west are negative.',
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            final width = math.min(constraints.maxWidth, 260 * scale);
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < 4; i++)
                  SizedBox(
                    width: width,
                    child: TextField(
                      controller: _fields[i],
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: _labels[i],
                        errorText: _problems[i],
                        errorMaxLines: 3,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _useFields(),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: _useFields,
            child: const Text('Use these coordinates'),
          ),
        ),
      ],
    );
  }
}
