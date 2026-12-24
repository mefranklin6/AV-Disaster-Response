import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:av_disaster_response/ui/map/campus_map_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'map_kit_harness.dart';

MapController _controller(WidgetTester tester) =>
    tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;

/// Taps the map at [point] (in the map's own coordinates) and returns
/// where on the map that is.
Future<LatLng> _tapMapAt(WidgetTester tester, Offset point) async {
  final origin = tester.getTopLeft(find.byType(FlutterMap));
  final at = _controller(tester).camera.screenOffsetToLatLng(point);
  await tester.tapAt(origin + point);
  await settle(tester);
  return at;
}

Offset _onScreen(WidgetTester tester, GeoPoint point) =>
    _controller(tester).camera
        .latLngToScreenOffset(LatLng(point.lat, point.lon));

void main() {
  group('CampusMapView.onMapTap', () {
    testWidgets('a click away from buildings reports the point', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final points = <GeoPoint>[];
      final buildings = <String>[];
      await pumpKit(
        tester,
        SizedBox(
          height: 500,
          child: CampusMapView(
            buildings: twoBuildings(),
            onBuildingTap: buildings.add,
            onMapTap: points.add,
          ),
        ),
        tiles: tiles,
        scroll: false,
      );
      final size = tester.getSize(find.byType(FlutterMap));
      final at = await _tapMapAt(
        tester,
        Offset(size.width * 0.2, size.height * 0.8),
      );
      expect(buildings, isEmpty);
      expect(points, hasLength(1));
      expect(points.single.lat, closeTo(at.latitude, 1e-6));
      expect(points.single.lon, closeTo(at.longitude, 1e-6));
      await tiles.dispose();
    });

    testWidgets('a click on a building still picks the building', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final points = <GeoPoint>[];
      final buildings = <String>[];
      await pumpKit(
        tester,
        SizedBox(
          height: 500,
          child: CampusMapView(
            buildings: twoBuildings(),
            onBuildingTap: buildings.add,
            onMapTap: points.add,
          ),
        ),
        tiles: tiles,
        scroll: false,
      );
      // Inside the Science Hall outline, away from its label marker.
      final corner = _onScreen(tester, const GeoPoint(45.0018, -120.0002));
      await _tapMapAt(tester, corner);
      expect(buildings, ['sci']);
      expect(points, isEmpty);
      await tiles.dispose();
    });

    testWidgets('without onBuildingTap a click on a building is a point', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final points = <GeoPoint>[];
      await pumpKit(
        tester,
        SizedBox(
          height: 500,
          child: CampusMapView(buildings: twoBuildings(), onMapTap: points.add),
        ),
        tiles: tiles,
        scroll: false,
      );
      final corner = _onScreen(tester, const GeoPoint(45.0018, -120.0002));
      await _tapMapAt(tester, corner);
      expect(points, hasLength(1));
      expect(points.single.lat, closeTo(45.0018, 1e-5));
      await tiles.dispose();
    });

    testWidgets('keyboard: move the map, then pick the crosshair point', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final points = <GeoPoint>[];
      await pumpKit(
        tester,
        SizedBox(
          height: 500,
          child: CampusMapView(
            buildings: twoBuildings(),
            onMapTap: points.add,
            centerPickLabel: 'Put the shop under the crosshair',
          ),
        ),
        tiles: tiles,
        scroll: false,
      );
      final controller = _controller(tester);
      final start = controller.camera.center;
      // Focus the map from the keyboard and pan north.
      final mapFocus = tester
          .widget<Focus>(
            find.byWidgetPredicate(
              (w) => w is Focus && w.focusNode?.debugLabel == 'Campus map',
            ),
          )
          .focusNode!;
      mapFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final moved = controller.camera.center;
      expect(moved.latitude, greaterThan(start.latitude));

      // Tab reaches the pick button; Enter presses it.
      final button = find.widgetWithText(
        FilledButton,
        'Put the shop under the crosshair',
      );
      expect(button, findsOneWidget);
      for (var i = 0; i < 10; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused != null &&
            find
                .descendant(
                  of: button,
                  matching: find.byElementPredicate((e) => e == focused),
                )
                .evaluate()
                .isNotEmpty) {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(points, hasLength(1));
      expect(points.single.lat, closeTo(moved.latitude, 1e-9));
      expect(points.single.lon, closeTo(moved.longitude, 1e-9));
      // The map says how to pick a point without a mouse.
      expect(
        find.bySemanticsLabel(RegExp('Campus map with 2 buildings')),
        findsOneWidget,
      );
      final semantics = tester.getSemantics(
        find.bySemanticsLabel(RegExp('Campus map with 2 buildings')),
      );
      expect(
        semantics.hint,
        contains('move the map and use "Put the shop under the crosshair"'),
      );
      await tiles.dispose();
    });

    testWidgets('no pick button or crosshair without onMapTap', (tester) async {
      final tiles = offlineTiles();
      await pumpKit(
        tester,
        SizedBox(height: 400, child: CampusMapView(buildings: twoBuildings())),
        tiles: tiles,
        scroll: false,
      );
      expect(find.text('Use the point under the crosshair'), findsNothing);
      expect(find.byKey(const ValueKey('map-crosshair')), findsNothing);
      await tiles.dispose();
    });

    testWidgets('the pick button meets contrast and target guidelines', (
      tester,
    ) async {
      final tiles = offlineTiles();
      for (final dark in [false, true]) {
        await pumpKit(
          tester,
          SizedBox(
            height: 400,
            child: CampusMapView(buildings: twoBuildings(), onMapTap: (_) {}),
          ),
          tiles: tiles,
          dark: dark,
          scroll: false,
        );
        expect(find.text('Use the point under the crosshair'), findsOneWidget);
        // Let the theme change finish before reading colours.
        await tester.pump(const Duration(seconds: 1));
        await expectAccessible(tester);
      }
      await tiles.dispose();
    });
  });
}
