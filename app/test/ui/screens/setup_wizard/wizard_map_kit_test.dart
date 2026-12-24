import 'dart:io';

import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/wizard_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'wizard_harness.dart';

/// The wizard with the shared map widgets, over a tile server that never
/// answers.
void main() {
  Widget offline(Widget wizard) => MapTilesScope(
    tiles: MapTiles.memory(
      initial: const MapTileSettings(enabled: false),
      client: MockClient((_) async => throw const SocketException('offline')),
    ),
    child: wizard,
  );

  testWidgets('campus area from the shared picker is saved', (tester) async {
    final w = await pumpWizard(
      tester,
      initialStep: SetupStep.campus,
      mapKit: standardSetupMapKit,
      wrap: offline,
    );
    await enterField(tester, 'Campus name (required)', 'Tallowmere');
    await tapButton(tester, 'Use this view as the campus area');
    expect(find.textContaining('Campus area: South-west corner'), findsOne);

    // The typed corners are the keyboard alternative to the map.
    await enterField(tester, 'South-west latitude', '45.0');
    await enterField(tester, 'South-west longitude', '-120.01');
    await enterField(tester, 'North-east latitude', '45.01');
    await enterField(tester, 'North-east longitude', '-120.0');
    await tapButton(tester, 'Use these coordinates');
    expect(
      find.text(
        'Campus area: South-west corner 45.000000, -120.010000; '
        'north-east corner 45.010000, -120.000000.',
      ),
      findsOneWidget,
    );
    await tapButton(tester, 'Next');
    expect(stepLine(3, 'Buildings'), findsOneWidget);
    expect(w.app.configState.config.campus!.name, 'Tallowmere');
    expect(tester.takeException(), isNull);
  });

  for (final size in desktopSizes) {
    testWidgets('campus and buildings steps with the shared map widgets at '
        '${size.width.toInt()} px, 200% text', (tester) async {
      await pumpWizard(
        tester,
        world: WizardWorld(config: smallCampus()),
        initialStep: SetupStep.campus,
        mapKit: standardSetupMapKit,
        wrap: offline,
        size: size,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await tapButton(tester, 'Next');
      expect(stepLine(3, 'Buildings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
