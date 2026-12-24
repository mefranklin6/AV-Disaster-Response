import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/osm/overpass_client.dart';
import '../../map/building_editor.dart';
import '../../map/building_impact.dart';
import '../../map/campus_area.dart';
import '../../map/campus_area_picker.dart';
import '../../map/campus_map_view.dart';
import 'setup_map_kit.dart';

/// The map widgets the wizard uses outside tests: the shared campus area
/// picker, building editor and campus map from `lib/ui/map/`.
const SetupMapKit standardSetupMapKit = SetupMapKit(
  areaPicker: _areaPicker,
  buildingEditor: _buildingEditor,
  campusMap: _campusMap,
);

Widget _areaPicker(
  BuildContext context, {
  GeoPoint? initialCenter,
  double initialZoom = 15,
  GeoBounds? initialArea,
  required ValueChanged<GeoBounds> onChanged,
}) {
  return CampusAreaPicker(
    initialCenter: initialCenter,
    initialZoom: initialZoom,
    initialArea: initialArea == null ? null : campusAreaOf(initialArea),
    onChanged: (area) => onChanged(geoBoundsOf(area)),
  );
}

Widget _buildingEditor(
  BuildContext context, {
  required List<Building> buildings,
  required ValueChanged<List<Building>> onChanged,
  GeoPoint? center,
}) {
  return BuildingEditor(
    buildings: buildings,
    onChanged: onChanged,
    center: center,
  );
}

Widget _campusMap(
  BuildContext context, {
  required List<Building> buildings,
  GeoPoint? center,
  ValueChanged<String>? onBuildingTap,
  ValueChanged<GeoPoint>? onMapTap,
  List<SetupMarker> markers = const [],
}) {
  return SizedBox(
    height: 360,
    child: CampusMapView(
      buildings: buildings,
      center: center,
      onBuildingTap: onBuildingTap,
      onMapTap: onMapTap,
      centerPickLabel: 'Put the shop under the crosshair',
      extraMarkers: [
        for (final m in markers)
          MapMarkerData(
            id: m.id,
            point: m.point,
            label: m.label.isEmpty ? 'AV shop' : m.label,
            icon: Icons.home_repair_service_outlined,
          ),
      ],
    ),
  );
}

/// [area] as the map kit's [CampusArea].
CampusArea campusAreaOf(GeoBounds area) => CampusArea(
  southWest: GeoPoint(area.south, area.west),
  northEast: GeoPoint(area.north, area.east),
);

/// [area] as the [GeoBounds] the building import takes.
GeoBounds geoBoundsOf(CampusArea area) => GeoBounds(
  south: area.southWest.lat,
  west: area.southWest.lon,
  north: area.northEast.lat,
  east: area.northEast.lon,
);

/// Asks for a schedule file with the Windows file dialog. Returns its
/// path, or null when the commander cancels.
Future<String?> pickScheduleFileWithDialog() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Schedule files', extensions: ['csv', 'ics']),
      XTypeGroup(label: 'CSV files', extensions: ['csv']),
      XTypeGroup(label: 'iCalendar files', extensions: ['ics']),
    ],
    confirmButtonText: 'Choose',
  );
  return file?.path;
}
