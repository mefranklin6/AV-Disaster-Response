import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/osm/overpass_client.dart';

/// Builds the campus area picker: a map with keyboard panning and zooming
/// plus numeric fields. Calls [onChanged] with the chosen area.
typedef AreaPickerBuilder = Widget Function(
  BuildContext context, {
  GeoPoint? initialCenter,
  double initialZoom,
  GeoBounds? initialArea,
  required ValueChanged<GeoBounds> onChanged,
});

/// Builds the building editor: add by map or coordinates, edit names,
/// short codes, aliases and entrances, delete, with a text list of every
/// building.
typedef BuildingEditorBuilder = Widget Function(
  BuildContext context, {
  required List<Building> buildings,
  required ValueChanged<List<Building>> onChanged,
  GeoPoint? center,
});

/// A labelled point drawn on the [CampusMapBuilder] map.
typedef SetupMarker = ({String id, GeoPoint point, String label});

/// Builds a read-only campus map with [markers]. Tapping a building calls
/// [onBuildingTap] with its ID; tapping anywhere else calls [onMapTap]
/// with the point. A map with [onMapTap] must also offer it from the
/// keyboard.
typedef CampusMapBuilder = Widget Function(
  BuildContext context, {
  required List<Building> buildings,
  GeoPoint? center,
  ValueChanged<String>? onBuildingTap,
  ValueChanged<GeoPoint>? onMapTap,
  List<SetupMarker> markers,
});

/// The map widgets the setup wizard uses.
///
/// The wizard reaches the map only through this seam, so tests can swap
/// the tile-loading maps for plain widgets. The default kit wraps the
/// shared map widgets in `lib/ui/map/`.
@immutable
class SetupMapKit {
  /// Creates a kit.
  const SetupMapKit({
    required this.areaPicker,
    required this.buildingEditor,
    required this.campusMap,
  });

  /// The campus area picker.
  final AreaPickerBuilder areaPicker;

  /// The building editor.
  final BuildingEditorBuilder buildingEditor;

  /// The read-only campus map, used to place the shop.
  final CampusMapBuilder campusMap;
}

/// Provides a [SetupMapKit] to the setup wizard below it. Without one the
/// wizard uses the shared map widgets.
class SetupMapKitScope extends InheritedWidget {
  /// Creates the scope.
  const SetupMapKitScope({super.key, required this.kit, required super.child});

  /// The kit the wizard uses.
  final SetupMapKit kit;

  /// The nearest kit, or null.
  static SetupMapKit? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SetupMapKitScope>()?.kit;

  @override
  bool updateShouldNotify(SetupMapKitScope oldWidget) => kit != oldWidget.kit;
}
