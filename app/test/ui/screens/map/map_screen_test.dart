import 'dart:math' as math;

import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:av_disaster_response/ui/map/campus_map_view.dart';
import 'package:av_disaster_response/ui/map/cached_tile_provider.dart';
import 'package:av_disaster_response/ui/screens/map/building_list.dart';
import 'package:av_disaster_response/ui/screens/map/map_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';

import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/map/tile_cache.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:http/testing.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/fakes.dart' show gveConfig;
import 'map_harness.dart';

/// The building tile for [name].
Finder tile(String name) => onMap(
  find.ancestor(of: find.text(name), matching: find.byType(MapBuildingTile)),
);

/// The button at the top of the building tile for [name].
Finder header(String name) => onMap(
  find.descendant(of: find.byType(MapBuildingList), matching: find.text(name)),
);

/// The building whose tile is open, or null.
String? selectedOnMap(WidgetTester tester) =>
    tester.widget<CampusMapView>(find.byType(CampusMapView)).selectedBuildingId;

/// Scrolls the page (without dragging, which would move the map) until
/// [finder] is built, then brings it on screen.
Future<void> scrollToBuilt(WidgetTester tester, Finder finder) async {
  final position = tester.state<ScrollableState>(pageScrollable()).position;
  while (finder.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent) {
    position.jumpTo(math.min(position.pixels + 300, position.maxScrollExtent));
    await tester.pump();
  }
  expect(finder, findsWidgets);
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final center = tester.getCenter(finder.first, warnIfMissed: false);
  if (!(Offset.zero & size).contains(center)) {
    await Scrollable.ensureVisible(tester.element(finder.first));
  }
  await settle(tester);
}

/// Taps [finder], first scrolling the page until it is built and on
/// screen.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await scrollToBuilt(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

/// A point inside [finder] that a click would actually reach: at large
/// text sizes neighbouring markers overlap, so the centre may belong to
/// another marker.
Offset visiblePointOf(WidgetTester tester, Finder finder) {
  final target = tester.renderObject(finder);
  final rect = tester.getRect(finder);
  for (var y = 0.1; y < 1; y += 0.2) {
    for (var x = 0.05; x < 1; x += 0.1) {
      final p = rect.topLeft + Offset(rect.width * x, rect.height * y);
      final path = tester.hitTestOnBinding(p).path;
      if (path.any((e) => e.target == target)) return p;
    }
  }
  fail('No visible point of $finder');
}

void main() {
  testWidgets('lists every building by impact as text', (tester) async {
    final h = await pumpMap(tester);
    final headings = tester.widgetList<Heading>(find.byType(Heading)).toList();
    expect(headings.where((x) => x.level == 1).map((x) => x.text), ['Map']);
    expect(
      headings.where((x) => x.level == 2).map((x) => x.text),
      containsAll(<String>['Campus map', 'Buildings by impact']),
    );
    expect(
      onMap(
        find.text(
          'No building has devices offline (3 buildings, 10 '
          'tracked devices).',
        ),
      ),
      findsOneWidget,
    );

    await h.set(['g101', 'g102', 'g103'], ObservedState.offline);
    await h.set(['l101', 'l102', 'l103', 'l104'], ObservedState.offline);
    expect(
      onMap(
        find.text(
          '2 of 3 buildings have devices offline. 7 of 10 tracked devices '
          'are offline.',
        ),
      ),
      findsOneWidget,
    );
    // Library (4 offline) before Science Hall (3), then Arts Annex.
    final lib = tester.getTopLeft(tile('Library (LIB)')).dy;
    final sci = tester.getTopLeft(tile('Science Hall (SCI)')).dy;
    final art = tester.getTopLeft(tile('Arts Annex (ART)')).dy;
    expect(lib, lessThan(sci));
    expect(sci, lessThan(art));
    expect(onMap(find.text('4 of 4 devices offline.')), findsOneWidget);
    expect(onMap(find.text('3 of 6 devices offline.')), findsOneWidget);
    expect(onMap(find.text('No devices tracked.')), findsOneWidget);
    // State in words and icons, never colour alone.
    for (final label in ['All offline', 'Some offline', 'No devices']) {
      expect(
        find.descendant(
          of: find.byType(MapBuildingList),
          matching: find.widgetWithText(StatusChip, label),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    // Each tile reads as one phrase.
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Science Hall \(SCI\)\. Some offline\. 3 of 6 devices '),
      ),
      findsOneWidget,
    );
    // The map shows the same counts on its markers.
    expect(
      find.descendant(
        of: find.byType(CampusMapView),
        matching: find.text('3 offline'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('selecting in the list and on the map stay in step', (
    tester,
  ) async {
    final h = await pumpMap(
      tester,
      schedule: {
        '2026-03-09': [
          ScheduleEntry(
            sourceId: 'astra',
            locationText: 'SCI 102',
            roomId: 'sci-102',
            start: DateTime(2026, 3, 9, 9, 30),
            end: DateTime(2026, 3, 9, 11),
          ),
        ],
      },
    );
    await h.set(['g101', 'g102'], ObservedState.offline);
    expect(selectedOnMap(tester), isNull);

    // From the list.
    await tapVisible(tester, header('Science Hall (SCI)'));
    expect(selectedOnMap(tester), 'sci');
    expect(onMap(find.text('Affected rooms in SCI (2)')), findsOneWidget);
    // The room in session (P1) first, with its offline device by name.
    final r102 = tester.getTopLeft(onMap(find.text('SCI 102'))).dy;
    final r101 = tester.getTopLeft(onMap(find.text('SCI 101'))).dy;
    expect(r102, lessThan(r101));
    expect(onMap(find.text('Offline: SCI 102 g102.')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Top priority P1')), findsOneWidget);

    // Choosing it again closes it.
    await tapVisible(tester, header('Science Hall (SCI)'));
    expect(selectedOnMap(tester), isNull);
    expect(onMap(find.textContaining('Affected rooms')), findsNothing);

    // From the map: the Library's marker.
    final marker = find.byKey(const ValueKey('building-marker-lib'));
    await tester.tap(marker);
    await settle(tester);
    expect(selectedOnMap(tester), 'lib');
    expect(onMap(find.text('Affected rooms in LIB')), findsOneWidget);
    expect(
      onMap(find.text('No room in this building has offline devices.')),
      findsOneWidget,
    );
    expect(
      tester.takeAnnouncements().map((a) => a.message).join(' '),
      contains('Selected Library (LIB). None offline.'),
    );
    await h.close();
  });

  testWidgets('narrow page: a map click offers a way to its rooms', (
    tester,
  ) async {
    final h = await pumpMap(tester, size: const Size(800, 600), textScale: 2);
    await h.set(['g101'], ObservedState.offline);
    final marker = find.byKey(const ValueKey('building-marker-sci'));
    await scrollToBuilt(tester, marker);
    await tester.tapAt(visiblePointOf(tester, marker));
    await settle(tester);
    expect(selectedOnMap(tester), 'sci');
    expect(
      onMap(find.text('Selected: Science Hall (SCI). 1 of 6 devices offline.')),
      findsOneWidget,
    );
    await tester.tap(onMap(find.text('Show its rooms')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final focused = FocusManager.instance.primaryFocus;
    expect(focused?.debugLabel, 'building sci');
    expect(onMap(find.text('Affected rooms in SCI (1)')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('opens a building in Rooms & devices', (tester) async {
    final h = await pumpMap(tester);
    await h.set(['g101'], ObservedState.offline);
    await tapVisible(tester, header('Science Hall (SCI)'));
    await tapVisible(tester, onMap(find.text('Open in Rooms & devices')));
    expect(h.navigation.current, AppDestination.rooms);
    expect(h.navigation.targetFor(AppDestination.rooms)?.buildingId, 'sci');
    await h.close();
  });

  testWidgets('selects the building another page asks for', (tester) async {
    final h = await pumpMap(tester);
    h.navigation.go(AppDestination.status);
    await settle(tester);
    h.navigation.goTo(AppDestination.map, buildingId: 'lib');
    await settle(tester);
    expect(selectedOnMap(tester), 'lib');
    expect(h.navigation.targetFor(AppDestination.map), isNull);
    await h.close();
  });

  testWidgets('without tiles the map still draws buildings, with a note', (
    tester,
  ) async {
    final tiles = testTiles(enabled: true);
    final h = await pumpMap(tester, tiles: tiles);
    await h.set(['g101'], ObservedState.offline);
    // Every tile request fails: the outlines and markers stay.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tiles.health.status, TileStatus.unavailable);
    expect(
      onMap(
        find.text(
          'Map tiles could not be loaded. Building outlines still show.',
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(PolygonLayer<String>), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CampusMapView),
        matching: find.text('SCI'),
      ),
      findsOneWidget,
    );
    // The credit stays visible and is a link.
    expect(onMap(find.text('© OpenStreetMap contributors')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await h.close();
  });

  testWidgets('the tile dialog validates the address', (tester) async {
    final h = await pumpMap(tester);
    await tapVisible(tester, onMap(find.text('Map tiles')));
    expect(find.byType(AlertDialog), findsOneWidget);
    // The first field has focus.
    final field = find.widgetWithText(TextField, 'Tile address');
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(field, 'http://tiles.example.org/{z}/{x}/{y}.png');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(
      find.text('Use an address that starts with https://.'),
      findsOneWidget,
    );
    expect(h.tiles.settings.settings.urlTemplate, isNot(contains('http:')));
    await tester.enterText(field, 'https://tiles.example.org/{z}/{x}/{y}.png');
    await tester.enterText(
      find.widgetWithText(TextField, 'Credit shown on the map'),
      '© Example Tiles',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      h.tiles.settings.settings.urlTemplate,
      'https://tiles.example.org/{z}/{x}/{y}.png',
    );
    expect(h.tiles.settings.settings.attribution, '© Example Tiles');

    // Escape closes without saving.
    await tapVisible(tester, onMap(find.text('Map tiles')));
    await tester.enterText(field, 'nonsense');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      h.tiles.settings.settings.urlTemplate,
      'https://tiles.example.org/{z}/{x}/{y}.png',
    );
    await h.close();
  });

  testWidgets('keyboard: the list and the map work without a mouse', (
    tester,
  ) async {
    final h = await pumpMap(tester);
    await h.set(['g101'], ObservedState.offline);
    final controller = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!;

    // Tab from the top of the page reaches the map tiles button, the map,
    // then the building list.
    final visited = <String>[];
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
      visited.add(label);
      if (label == 'building sci') break;
    }
    expect(visited, contains('Campus map'));
    expect(visited.last, 'building sci');
    expect(
      visited.indexOf('Campus map'),
      lessThan(visited.indexOf('building sci')),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(selectedOnMap(tester), 'sci');

    // The map: arrows move it and plus zooms in.
    final map = tester
        .widget<Focus>(
          find.byWidgetPredicate(
            (w) => w is Focus && w.focusNode?.debugLabel == 'Campus map',
          ),
        )
        .focusNode!;
    map.requestFocus();
    await tester.pump();
    final before = controller.camera;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      controller.camera.center.longitude,
      greaterThan(before.center.longitude),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pump();
    expect(controller.camera.zoom, greaterThan(before.zoom));
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pump();
    expect(controller.camera.zoom, lessThan(before.zoom));
    // Tab leaves the map: no trap.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(map.hasFocus, isFalse);
    await h.close();
  });

  testWidgets('"Pause updates" freezes the counts; nothing is announced', (
    tester,
  ) async {
    final h = await pumpMap(tester);
    await h.set(['g101'], ObservedState.offline);
    h.announcements.clear();
    tester.takeAnnouncements();
    h.app.status.pause();
    await h.set(['g102', 'g103', 'l101'], ObservedState.offline);
    expect(h.app.status.hasPendingUpdate, isTrue);
    expect(onMap(find.text('1 of 6 devices offline.')), findsOneWidget);
    expect(
      tester
          .widget<CampusMapView>(find.byType(CampusMapView))
          .impact['sci']!
          .offline,
      1,
    );
    expect(tester.takeAnnouncements(), isEmpty);
    expect(h.announcements, isEmpty);
    h.app.status.resume();
    await settle(tester);
    expect(onMap(find.text('3 of 6 devices offline.')), findsOneWidget);
    await h.close();
  });

  testWidgets('screen readers can press and focus each building', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpMap(tester);
    await h.set(['g101'], ObservedState.offline);
    for (final name in ['Science Hall', 'Library', 'Arts Annex']) {
      final data = tester
          .getSemantics(find.bySemanticsLabel(RegExp('^$name ')))
          .getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: name);
      expect(data.hasAction(SemanticsAction.focus), isTrue, reason: name);
      expect(data.flagsCollection.isButton, isTrue, reason: name);
      expect(
        data.flagsCollection.isFocused,
        isNot(Tristate.none),
        reason: '$name is focusable',
      );
    }
    // Pressing through semantics opens the building's rooms.
    final sci = tester.getSemantics(
      find.bySemanticsLabel(RegExp('^Science Hall ')),
    );
    sci.owner!.performAction(sci.id, SemanticsAction.tap);
    await settle(tester);
    expect(selectedOnMap(tester), 'sci');
    semantics.dispose();
    await h.close();
  });

  testWidgets('the tile dialog moves focus to the first field to fix', (
    tester,
  ) async {
    final h = await pumpMap(tester);
    await tapVisible(tester, onMap(find.text('Map tiles')));
    final credit = find.widgetWithText(TextField, 'Credit shown on the map');
    await tester.enterText(credit, '');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Enter the credit'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Map credit');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await h.close();
  });

  for (final theme in [themeVariants.first, themeVariants.last]) {
    testWidgets('the tile dialog at 800 px and 200% text, ${theme.name}', (
      tester,
    ) async {
      final h = await pumpMap(
        tester,
        size: const Size(800, 600),
        textScale: 2,
        theme: theme,
      );
      await tapVisible(tester, onMap(find.text('Map tiles')));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectAccessible(tester);
      // Errors show by their fields without overflowing.
      await tester.enterText(
        find.widgetWithText(TextField, 'Tile address'),
        'http://x',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Credit link (optional)'),
        'not a link',
      );
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Tile address');
      await expectAccessible(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await h.close();
    });
  }

  testWidgets('the tile dialog refuses an address with a key', (tester) async {
    final h = await pumpMap(tester);
    await tapVisible(tester, onMap(find.text('Map tiles')));
    await tester.enterText(
      find.widgetWithText(TextField, 'Tile address'),
      'https://tiles.example.org/{z}/{x}/{y}.png?apikey=abc123',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(find.textContaining('Remove "apikey" from the address.'), findsOne);
    expect(h.tiles.settings.settings.urlTemplate, isNot(contains('abc123')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await h.close();
  });

  testWidgets('a tile setting that cannot be stored is reported', (
    tester,
  ) async {
    final tiles = MapTiles(
      settings: MapTileSettingsStore(
        load: () async => null,
        save: (_) async => throw StateError('disk full'),
        initial: const MapTileSettings(enabled: false),
      ),
      cache: MemoryTileCache(),
      client: MockClient((_) async => throw const SocketException('offline')),
    );
    final h = await pumpMap(tester, tiles: tiles);
    await tapVisible(tester, onMap(find.text('Map tiles')));
    await tester.enterText(
      find.widgetWithText(TextField, 'Credit shown on the map'),
      'Tiles © OpenStreetMap contributors',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text(
        'The map tile settings could not be saved. They apply until the '
        'app closes.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('disk full'), findsNothing);
    await h.close();
  });

  testWidgets('with no buildings the page says how to add them', (
    tester,
  ) async {
    final h = await pumpMap(
      tester,
      config: AppConfig(campus: mapCampus().campus, sources: [gveConfig()]),
    );
    expect(onMap(find.text('No buildings yet')), findsOneWidget);
    expect(find.byType(CampusMapView), findsNothing);
    await h.close();
  });

  group('accessibility', () {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        for (final theme in themeVariants) {
          final name =
              '${size.width.toInt()} px, ${(scale * 100).toInt()}% text, '
              '${theme.name}';
          testWidgets(name, (tester) async {
            final h = await pumpMap(
              tester,
              size: size,
              textScale: scale,
              theme: theme,
            );
            await h.set(['g101', 'g102'], ObservedState.offline);
            final h1 = tester
                .widgetList<Heading>(find.byType(Heading))
                .where((x) => x.level == 1);
            expect(h1.map((x) => x.text), [MapScreen.title]);
            await expectAccessible(tester);
            await tapVisible(tester, header('Science Hall (SCI)'));
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            // Scroll to the end: nothing overflows on the way.
            await scrollToBuilt(tester, onMap(find.text('Arts Annex (ART)')));
            await settle(tester);
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            await h.close();
          });
        }
      }
    }
  });
}
