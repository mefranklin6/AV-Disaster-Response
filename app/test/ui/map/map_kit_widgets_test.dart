import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:av_disaster_response/ui/map/building_editor.dart';
import 'package:av_disaster_response/ui/map/building_impact.dart';
import 'package:av_disaster_response/ui/map/cached_tile_provider.dart';
import 'package:av_disaster_response/ui/map/campus_area.dart';
import 'package:av_disaster_response/ui/map/campus_area_picker.dart';
import 'package:av_disaster_response/ui/map/campus_map_view.dart';
import 'package:av_disaster_response/ui/map/geo_utils.dart';
import 'package:av_disaster_response/ui/map/map_links.dart';
import 'package:av_disaster_response/ui/map/map_markers.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'map_kit_harness.dart';

MapController controllerOf(WidgetTester tester, [int index = 0]) => tester
    .widgetList<FlutterMap>(find.byType(FlutterMap))
    .elementAt(index)
    .mapController!;

FocusNode mapFocus(WidgetTester tester) => tester
    .widget<Focus>(
      find.byWidgetPredicate(
        (w) => w is Focus && w.focusNode?.debugLabel == 'Campus map',
      ),
    )
    .focusNode!;

void main() {
  group('geo helpers', () {
    test('point in polygon', () {
      final ring = square(45, -120);
      expect(pointInPolygon(const GeoPoint(45, -120), ring), isTrue);
      expect(pointInPolygon(const GeoPoint(45.001, -120), ring), isFalse);
      expect(
        pointInPolygon(const GeoPoint(45, -120), ring.take(2).toList()),
        isFalse,
      );
      // A closed ring works the same.
      expect(
        pointInPolygon(const GeoPoint(45, -120), [...ring, ring.first]),
        isTrue,
      );
    });

    test('coordinates in and out of text', () {
      expect(formatCoordinate(45.0), '45.0');
      expect(formatCoordinate(-120.12345678), '-120.123457');
      expect(parseCoordinate(' 45.5 '), 45.5);
      expect(parseCoordinate('north'), isNull);
      expect(latitudeProblem('91'), 'Latitude must be between -90 and 90.');
      expect(longitudeProblem(''), 'Enter a longitude.');
      expect(longitudeProblem('-120.1'), isNull);
    });

    test('impact levels and words', () {
      const some = BuildingImpact(offline: 3, total: 6);
      expect(some.level, ImpactLevel.some);
      expect(some.countText, '3 of 6 devices offline');
      expect(some.shortText, '3 offline');
      expect(const BuildingImpact(offline: 2, total: 2).level, ImpactLevel.all);
      expect(
        const BuildingImpact(offline: 0, total: 4).countText,
        'None of 4 devices offline',
      );
      expect(
        const BuildingImpact(offline: 0, total: 0).countText,
        'No devices tracked',
      );
      expect(impactLegendEntries().map((e) => e.label), [
        'All offline',
        'Some offline',
        'None offline',
        'No devices',
      ]);
    });

    test('campus area', () {
      const area = CampusArea(
        southWest: GeoPoint(44.99, -120.01),
        northEast: GeoPoint(45.01, -119.99),
      );
      expect(area.center, const GeoPoint(45.0, -120.0));
      expect(area.isValid, isTrue);
      expect(area.contains(const GeoPoint(45, -120)), isTrue);
      expect(
        const CampusArea(
          southWest: GeoPoint(45.01, -120),
          northEast: GeoPoint(45, -119.9),
        ).isValid,
        isFalse,
      );
    });
  });

  group('CampusMapView', () {
    testWidgets('a label-only marker lets clicks reach the marker below', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 120,
              height: 50,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: BuildingMarker(
                      key: const ValueKey('building'),
                      spec: const StatusSpec(
                        'Offline',
                        Icons.remove_circle_outline,
                        Tone.alert,
                      ),
                      title: 'SCI',
                      onTap: () => taps++,
                    ),
                  ),
                  const Positioned.fill(
                    child: BuildingMarker(
                      spec: StatusSpec(
                        'AV shop',
                        Icons.home_repair_service_outlined,
                        Tone.info,
                      ),
                      title: 'AV shop',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('building')));
      expect(taps, 1);
    });

    testWidgets('draws buildings with labels and counts, never colour alone', (
      tester,
    ) async {
      final tiles = offlineTiles();
      String? tapped;
      await pumpKit(
        tester,
        SizedBox(
          height: 500,
          child: CampusMapView(
            buildings: twoBuildings(),
            impact: const {
              'sci': BuildingImpact(
                offline: 3,
                total: 6,
                topPriority: Priority.p1,
              ),
              'lib': BuildingImpact(offline: 0, total: 4),
            },
            onBuildingTap: (id) => tapped = id,
            extraMarkers: const [
              MapMarkerData(
                id: 'shop',
                point: GeoPoint(45.001, -120.001),
                label: 'AV shop',
                icon: Icons.home_repair_service_outlined,
              ),
            ],
          ),
        ),
        tiles: tiles,
        scroll: false,
      );
      expect(find.text('SCI'), findsOneWidget);
      expect(find.text('3 offline'), findsOneWidget);
      expect(find.text('LIB'), findsOneWidget);
      expect(find.text('0 offline'), findsOneWidget);
      expect(find.text('AV shop'), findsOneWidget);
      expect(find.byIcon(Icons.remove_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      // The drawing is summarized for screen readers.
      expect(
        find.bySemanticsLabel(RegExp(r'^Campus map with 2 buildings; 1 with')),
        findsOneWidget,
      );
      // Tiles off: a plain background with a note, no tile layer.
      expect(find.byType(TileLayer), findsNothing);
      expect(
        find.text('Map tiles are off. The map shows building outlines only.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('building-marker-sci')));
      await settle(tester);
      expect(tapped, 'sci');
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('failing tiles fall back to outlines with a note', (
      tester,
    ) async {
      final tiles = offlineTiles(enabled: true);
      await pumpKit(
        tester,
        SizedBox(height: 400, child: CampusMapView(buildings: twoBuildings())),
        tiles: tiles,
        scroll: false,
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(TileLayer), findsOneWidget);
      expect(tiles.health.status, TileStatus.unavailable);
      expect(
        find.text(
          'Map tiles could not be loaded. Building outlines still show.',
        ),
        findsOneWidget,
      );
      expect(find.byType(PolygonLayer<String>), findsOneWidget);
      expect(find.text('SCI'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('the tile credit is visible and opens its page', (
      tester,
    ) async {
      final tiles = offlineTiles(enabled: true);
      final opened = <Uri>[];
      final saved = MapLinks.opener;
      MapLinks.opener = (uri) async {
        opened.add(uri);
        return true;
      };
      addTearDown(() => MapLinks.opener = saved);
      await pumpKit(
        tester,
        SizedBox(height: 400, child: CampusMapView(buildings: twoBuildings())),
        tiles: tiles,
        scroll: false,
      );
      final credit = find.text('© OpenStreetMap contributors');
      expect(credit, findsOneWidget);
      await tester.tap(credit);
      await settle(tester);
      expect(
        opened.single.toString(),
        'https://www.openstreetmap.org/copyright',
      );
      await tiles.dispose();
    });

    testWidgets('keyboard: arrows pan, plus and minus zoom, Tab leaves', (
      tester,
    ) async {
      final tiles = offlineTiles();
      await pumpKit(
        tester,
        SizedBox(height: 400, child: CampusMapView(buildings: twoBuildings())),
        tiles: tiles,
        scroll: false,
      );
      final controller = controllerOf(tester);
      final focus = mapFocus(tester);
      focus.requestFocus();
      await tester.pump();
      final start = controller.camera;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(
        controller.camera.center.latitude,
        greaterThan(start.center.latitude),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        controller.camera.center.longitude,
        lessThan(start.center.longitude),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
      await tester.pump();
      expect(controller.camera.zoom, greaterThan(start.zoom));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(controller.camera.zoom, closeTo(start.zoom, 0.01));
      // The zoom buttons work too, and Tab moves on to them.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focus.hasFocus, isFalse);
      await tester.tap(find.byTooltip('Zoom out'));
      await tester.pump();
      expect(controller.camera.zoom, lessThan(start.zoom));
      await tiles.dispose();
    });

    testWidgets('meets contrast and target guidelines', (tester) async {
      final tiles = offlineTiles();
      for (final dark in [false, true]) {
        await pumpKit(
          tester,
          SizedBox(
            height: 400,
            child: CampusMapView(
              buildings: twoBuildings(),
              impact: const {'sci': BuildingImpact(offline: 6, total: 6)},
            ),
          ),
          tiles: tiles,
          dark: dark,
          scroll: false,
        );
        await expectAccessible(tester);
      }
      await tiles.dispose();
    });
  });

  group('CampusAreaPicker', () {
    testWidgets('typed corners set the area; mistakes show by the field', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final chosen = <CampusArea>[];
      await pumpKit(
        tester,
        CampusAreaPicker(
          initialCenter: const GeoPoint(45, -120),
          onChanged: chosen.add,
        ),
        tiles: tiles,
      );
      Finder field(String label) => find.widgetWithText(TextField, label);
      await tester.enterText(field('South-west latitude'), '45.01');
      await tester.enterText(field('South-west longitude'), 'west');
      await tester.enterText(field('North-east latitude'), '45.0');
      await tester.enterText(field('North-east longitude'), '-119.99');
      await tester.ensureVisible(find.text('Use these coordinates'));
      await tester.tap(find.text('Use these coordinates'));
      await settle(tester);
      expect(chosen, isEmpty);
      expect(find.text('Enter a number, such as -120.0034.'), findsOneWidget);

      await tester.enterText(field('South-west longitude'), '-120.01');
      await tester.tap(find.text('Use these coordinates'));
      await settle(tester);
      expect(
        find.text(
          'North-east latitude must be greater than south-west latitude.',
        ),
        findsOneWidget,
      );
      await tester.enterText(field('South-west latitude'), '44.99');
      await tester.tap(find.text('Use these coordinates'));
      await settle(tester);
      expect(chosen.single.southWest, const GeoPoint(44.99, -120.01));
      expect(chosen.single.northEast, const GeoPoint(45.0, -119.99));
      expect(
        find.textContaining('Campus area: From 44.99, -120.01'),
        findsOneWidget,
      );
      await tiles.dispose();
    });

    testWidgets('"Use this view" takes the map view', (tester) async {
      final tiles = offlineTiles();
      final chosen = <CampusArea>[];
      await pumpKit(
        tester,
        CampusAreaPicker(
          initialCenter: const GeoPoint(45, -120),
          initialZoom: 15,
          onChanged: chosen.add,
        ),
        tiles: tiles,
      );
      await tester.tap(find.text('Use this view as the campus area'));
      await settle(tester);
      final area = chosen.single;
      expect(area.isValid, isTrue);
      expect(area.contains(const GeoPoint(45, -120)), isTrue);
      // The fields show the chosen corners.
      expect(
        find.widgetWithText(TextField, formatCoordinate(area.southWest.lat)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await expectAccessible(tester);
      await tiles.dispose();
    });
  });

  group('BuildingEditor', () {
    testWidgets('adds a building from typed coordinates', (tester) async {
      final tiles = offlineTiles();
      var buildings = twoBuildings();
      await pumpKit(
        tester,
        StatefulBuilder(
          builder: (context, setState) => BuildingEditor(
            buildings: buildings,
            onChanged: (next) => setState(() => buildings = next),
          ),
        ),
        tiles: tiles,
      );
      // The text list matches the map.
      expect(find.text('Buildings (2)'), findsOneWidget);
      expect(find.text('Science Hall (SCI)'), findsOneWidget);

      await tester.tap(find.text('Add building'));
      await settle(tester);
      final name = find.widgetWithText(TextField, 'Name');
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: name, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
        reason: 'the form opens with focus on its first field',
      );
      // Saving with nothing typed says what is missing, by the fields.
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(find.text('Enter the building name.'), findsOneWidget);
      expect(find.textContaining('Enter the entrance'), findsOneWidget);

      await tester.enterText(name, 'Arts Annex');
      await tester.enterText(
        find.widgetWithText(TextField, 'Acronym (optional)'),
        'sci',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Entrance latitude'),
        '44.998',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Entrance longitude'),
        '-119.997',
      );
      await settle(tester);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(
        find.text('Another building already uses this acronym.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Acronym (optional)'),
        'ART',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Other names (optional)'),
        'Annex, Art Bldg',
      );
      await settle(tester);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(buildings, hasLength(3));
      final added = buildings.last;
      expect(added.id, 'art');
      expect(added.name, 'Arts Annex');
      expect(added.acronym, 'ART');
      expect(added.aliases, ['Annex', 'Art Bldg']);
      expect(added.entrance, const GeoPoint(44.998, -119.997));
      expect(find.text('Buildings (3)'), findsOneWidget);
      expect(find.text('Arts Annex (ART)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('edits and deletes from the list', (tester) async {
      final tiles = offlineTiles();
      var buildings = twoBuildings();
      await pumpKit(
        tester,
        StatefulBuilder(
          builder: (context, setState) => BuildingEditor(
            buildings: buildings,
            onChanged: (next) => setState(() => buildings = next),
          ),
        ),
        tiles: tiles,
      );
      final editLib = find.bySemanticsLabel('Edit Library');
      await tester.ensureVisible(editLib);
      await tester.tap(editLib);
      await settle(tester);
      expect(find.text('Edit Library'), findsWidgets);
      await tester.enterText(
        find.widgetWithText(TextField, 'Name'),
        'Main Library',
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester);
      expect(buildings.last.name, 'Main Library');
      expect(buildings.last.outline, isNotEmpty, reason: 'outline kept');

      final delete = find.bySemanticsLabel('Delete Science Hall');
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await settle(tester);
      expect(find.text('Delete Science Hall?'), findsOneWidget);
      await tester.tap(find.text('Delete building'));
      await settle(tester);
      expect(buildings.map((b) => b.id), ['lib']);
      expect(find.text('Buildings (1)'), findsOneWidget);
      // The Delete button is gone; focus moves to "Add building".
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add building');
      await tiles.dispose();
    });

    testWidgets('clicking the map adds a building there', (tester) async {
      final tiles = offlineTiles();
      var buildings = twoBuildings();
      await pumpKit(
        tester,
        StatefulBuilder(
          builder: (context, setState) => BuildingEditor(
            buildings: buildings,
            onChanged: (next) => setState(() => buildings = next),
          ),
        ),
        tiles: tiles,
      );
      // An empty corner of the map, away from the buildings and controls.
      final map = tester.getRect(find.byType(FlutterMap));
      await tester.tapAt(map.bottomLeft + const Offset(40, -60));
      await settle(tester);
      expect(find.text('Add building'), findsWidgets);
      final lat = tester
          .widget<TextField>(
            find.widgetWithText(TextField, 'Entrance latitude'),
          )
          .controller!
          .text;
      expect(parseCoordinate(lat), isNotNull);
      await tiles.dispose();
    });

    testWidgets('meets guidelines at 200% text', (tester) async {
      final tiles = offlineTiles();
      await pumpKit(
        tester,
        BuildingEditor(buildings: twoBuildings(), onChanged: (_) {}),
        tiles: tiles,
        size: const Size(800, 600),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await expectAccessible(tester);
      // The open form fits too.
      await tester.ensureVisible(find.text('Add building'));
      await tester.tap(find.text('Add building'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await expectAccessible(tester);
      await tiles.dispose();
    });

    testWidgets('the form fits a narrow column at 200% text', (tester) async {
      final tiles = offlineTiles();
      await pumpKit(
        tester,
        BuildingEditor(buildings: twoBuildings(), onChanged: (_) {}),
        tiles: tiles,
        size: const Size(480, 800),
        textScale: 2,
      );
      await tester.ensureVisible(find.text('Add building'));
      await tester.tap(find.text('Add building'));
      await settle(tester);
      expect(find.widgetWithText(TextField, 'Entrance latitude'), findsOne);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });
  });
}
