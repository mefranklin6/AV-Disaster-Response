// The Map page over the mock servers in demo mode: real HTTP, real
// adapters, the fictional campus's outlines and a building outage.

import 'dart:io';

import 'package:av_disaster_response/app.dart' show AdrApp;
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/map/campus_map_view.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/screens/map/building_list.dart';
import 'package:av_disaster_response/ui/screens/map/map_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_servers/mock_servers.dart';
import 'package:provider/provider.dart';

import 'map_harness.dart';

Future<void> _tick(WidgetTester tester, [int ms = 100]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  // flutter_test answers every HttpClient request with 400. The mock
  // servers are real loopback servers, so let requests through.
  setUpAll(() => HttpOverrides.global = null);

  testWidgets('demo campus: the building that went dark leads the list', (
    tester,
  ) async {
    setSize(tester, const Size(1280, 800));
    late MockServersHandle mocks;
    late Directory oui;
    late AppServices app;
    await tester.runAsync(() async {
      mocks = await startMockServers(scenario: 'building-power');
      mocks.sim.advance(const Duration(minutes: 3));
      oui = await Directory.systemTemp.createTemp('adr-map-demo-oui-');
      app = await AppServices.openDemo(
        baseUrl: mocks.baseUri,
        ouiDirectory: oui,
        clock: Clock(() => mocks.sim.now),
      );
      await app.start();
    });
    // Never ask a real tile server from a test.
    final tiles = testTiles();
    final prefs = UiPrefs();
    final navigation = ShellNavigation(AppDestination.map);
    try {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<UiPrefs>.value(value: prefs),
            ...app.providers(),
            // After the app's providers, so it replaces the services' kit.
            Provider<MapTiles>.value(value: tiles),
          ],
          child: AdrApp(
            prefs: prefs,
            status: app.status,
            navigation: navigation,
            announcementSink: (_) {},
            pages: {
              for (final d in AppDestination.values)
                d: (_) => ScreenBody(title: d.label, children: const []),
              AppDestination.map: (_) => const MapScreen(),
            },
          ),
        ),
      );
      final end = DateTime.now().add(const Duration(seconds: 45));
      while (app.status.lastUpdated == null ||
          app.status.countsFor('sci').offline == 0) {
        if (DateTime.now().isAfter(end)) fail('Timed out waiting for polls.');
        await _tick(tester);
      }
      for (var i = 0; i < 20; i++) {
        await _tick(tester);
      }

      final config = app.configState.config;
      expect(config.buildings, isNotEmpty);
      final map = tester.widget<CampusMapView>(find.byType(CampusMapView));
      expect(map.buildings, hasLength(config.buildings.length));
      expect(map.impact['sci']!.offline, app.status.countsFor('sci').offline);

      // Science Hall, which lost power, is first in the text equivalent,
      // with its impact as a word and an icon.
      final tilesInList = tester
          .widgetList<MapBuildingTile>(find.byType(MapBuildingTile))
          .toList();
      expect(tilesInList, hasLength(config.buildings.length));
      expect(tilesInList.first.row.id, 'sci');
      expect(
        find.descendant(
          of: find.byWidget(tilesInList.first),
          matching: find.byType(StatusChip),
        ),
        findsWidgets,
      );

      // Selecting it lists its affected rooms, most urgent first.
      await tester.tap(find.text(tilesInList.first.row.name));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final rooms = tilesInList.first.row.rooms;
      expect(rooms, isNotEmpty);
      for (var i = 1; i < rooms.length; i++) {
        expect(
          rooms[i - 1].priority.compareTo(rooms[i].priority),
          lessThanOrEqualTo(0),
        );
      }
      expect(find.text(rooms.first.label), findsWidgets);
      expect(find.text('Open in Rooms & devices'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await app.dispose();
        await tiles.dispose();
        await mocks.close();
        await oui.delete(recursive: true);
      });
    }
  });
}
