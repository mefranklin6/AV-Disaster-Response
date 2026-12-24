import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/wizard_defaults.dart';
import 'package:av_disaster_response/ui/startup/startup_controller.dart';
import 'package:av_disaster_response/ui/startup/startup_options.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'wizard_harness.dart';

/// A start-up controller that records switches instead of reopening.
class RecordingStartup extends StartupController {
  RecordingStartup({bool demo = false})
    : super(
        options: StartupOptions(demo: demo),
        openReal: () => throw StateError('Not opened in these tests.'),
        openDemo: (_) => throw StateError('Not opened in these tests.'),
      );

  /// Times [switchToDemo] was called.
  int demoSwitches = 0;

  @override
  Future<void> switchToDemo() async => demoSwitches++;
}

Widget Function(Widget) _withStartup(StartupController startup) =>
    (wizard) => ChangeNotifierProvider<StartupController>.value(
      value: startup,
      child: wizard,
    );

Widget _offline(Widget wizard) => MapTilesScope(
  tiles: MapTiles.memory(
    initial: const MapTileSettings(enabled: false),
    client: MockClient((_) async => throw const SocketException('offline')),
  ),
  child: wizard,
);

void main() {
  group('Try demo mode', () {
    testWidgets('is hidden when the app is already in demo mode', (
      tester,
    ) async {
      final startup = RecordingStartup(demo: true);
      addTearDown(startup.dispose);
      // As the app builds it in demo mode: no onTryDemo.
      await pumpWizard(tester, withDemo: false, wrap: _withStartup(startup));
      expect(find.text('Try demo mode'), findsNothing);
      expect(find.text('Demo mode is on'), findsOneWidget);
      expect(find.text('Set up my campus'), findsOneWidget);
    });

    testWidgets('outside demo mode it switches through start-up', (
      tester,
    ) async {
      final startup = RecordingStartup();
      addTearDown(startup.dispose);
      await pumpWizard(tester, withDemo: false, wrap: _withStartup(startup));
      expect(find.text('Demo mode is on'), findsNothing);
      await tapButton(tester, 'Try demo mode');
      expect(startup.demoSwitches, 1);
    });
  });

  testWidgets('a GVE test that did not complete does not keep an older '
      'rejection once the new password is saved', (tester) async {
    final world = WizardWorld(config: smallCampus());
    await pumpWizard(tester, world: world, initialStep: SetupStep.sources);
    await tapButton(tester, 'Add Extron GVE');
    await enterField(
      tester,
      'Server address (required)',
      'https://gve.example.edu',
    );
    await enterField(tester, 'GVE user name (required)', 'svc-readonly');
    await enterField(tester, 'GVE password', 'first-try');
    world.health['gve'] = SourceHealth(
      sourceId: 'gve',
      status: SourceStatus.authFailed,
      message: 'HTTP 401.',
    );
    await tapButton(tester, 'Test connection');
    expect(find.text('Sign-in rejected'), findsOneWidget);

    // A new password; its test stops with an error and records nothing.
    world.health.remove('gve');
    world.testErrors['gve'] = StateError('test stopped');
    await enterField(tester, 'GVE password', 'second-try');
    await tapButton(tester, 'Test connection');
    expect(world.tests, 2);
    expect(find.textContaining('The test did not complete.'), findsWidgets);

    await tapButton(tester, 'Save source');
    expect(find.text('Saved Extron GVE.'), findsOneWidget);
    // The first password's rejection is not shown for the second one, and
    // the saved source can be tested.
    expect(find.text('Sign-in rejected'), findsNothing);
    expect(buttonEnabled(tester, 'Test Extron GVE'), isTrue);
  });

  group('shop location', () {
    testWidgets('a click anywhere on the map places the shop', (tester) async {
      final w = await pumpWizard(tester, initialStep: SetupStep.campus);
      await enterField(tester, 'Campus name (required)', 'Tallowmere');
      // No buildings yet: the map still opens once the area is chosen.
      expect(find.text('Map: test point'), findsNothing);
      await tapButton(tester, 'Use test area');
      await tapButton(tester, 'Map: test point');
      expect(fieldNamed(tester, 'Shop latitude').controller!.text, '45.004200');
      expect(
        fieldNamed(tester, 'Shop longitude').controller!.text,
        '-120.007100',
      );
      expect(find.text('Shop location: 45.004200, -120.007100.'), findsOne);
      // The fields changed elsewhere on the page, so it is said too.
      expect(
        tester.takeAnnouncements().map((a) => a.message),
        contains('Shop location: 45.004200, -120.007100.'),
      );
      await tapButton(tester, 'Next');
      expect(stepLine(3, 'Buildings'), findsOneWidget);
      final shop = w.app.configState.config.campus!.defaultShop!;
      expect(shop.point.lat, closeTo(testMapPoint.lat, 1e-9));
      expect(shop.point.lon, closeTo(testMapPoint.lon, 1e-9));
    });

    testWidgets('buildings still place the shop at their entrance', (
      tester,
    ) async {
      await pumpWizard(
        tester,
        world: WizardWorld(config: smallCampus()),
        initialStep: SetupStep.campus,
      );
      await tapButton(tester, 'Map: test point');
      await tapButton(tester, 'Map: Science Hall');
      expect(find.text('Shop location: 45.001000, -120.001000.'), findsOne);
    });

    testWidgets('keyboard: the shared map puts the shop under the crosshair', (
      tester,
    ) async {
      await pumpWizard(
        tester,
        world: WizardWorld(config: smallCampus()),
        initialStep: SetupStep.campus,
        mapKit: standardSetupMapKit,
        wrap: _offline,
      );
      final pick = find.text('Put the shop under the crosshair');
      expect(pick, findsOneWidget);
      await tapButton(tester, 'Put the shop under the crosshair');
      // The shop map is the second map on the step, after the area picker.
      final map = tester
          .widgetList<FlutterMap>(find.byType(FlutterMap))
          .last
          .mapController!;
      final center = map.camera.center;
      expect(
        fieldNamed(tester, 'Shop latitude').controller!.text,
        center.latitude.toStringAsFixed(6),
      );
      expect(
        fieldNamed(tester, 'Shop longitude').controller!.text,
        center.longitude.toStringAsFixed(6),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
