import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:av_disaster_response/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// Sets the test window to [size] logical pixels.
void setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps a few frames without waiting for endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Readable contrast and labelled, large enough tap targets.
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
}

/// A tile kit whose server never answers, with tiles [enabled] or off.
MapTiles offlineTiles({bool enabled = false}) => MapTiles.memory(
  initial: MapTileSettings(enabled: enabled),
  client: MockClient((_) async => throw const SocketException('offline')),
);

/// A square outline of about 50 m around [lat], [lon].
List<GeoPoint> square(double lat, double lon, [double d = 0.0003]) => [
  GeoPoint(lat - d, lon - d),
  GeoPoint(lat - d, lon + d),
  GeoPoint(lat + d, lon + d),
  GeoPoint(lat + d, lon - d),
];

/// Two buildings of the fictional campus.
List<Building> twoBuildings() => [
  Building(
    id: 'sci',
    name: 'Science Hall',
    acronym: 'SCI',
    outline: square(45.002, -120.0),
  ),
  Building(
    id: 'lib',
    name: 'Library',
    acronym: 'LIB',
    outline: square(45.0, -120.003),
  ),
];

/// Pumps [child] in a scrolling page with the app theme and [tiles]:
/// light or [dark], and high contrast when [highContrast].
Future<void> pumpKit(
  WidgetTester tester,
  Widget child, {
  required MapTiles tiles,
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  bool dark = false,
  bool highContrast = false,
  bool scroll = true,
}) async {
  setSize(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(highContrast: highContrast),
      darkTheme: AppTheme.dark(highContrast: highContrast),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: MapTilesScope(
          tiles: tiles,
          child: Scaffold(
            body: scroll
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: child,
                  )
                : Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    ),
  );
  await settle(tester);
}
