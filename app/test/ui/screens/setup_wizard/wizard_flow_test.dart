import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'wizard_harness.dart';

/// The focus node of the button that shows [label].
FocusNode buttonFocus(WidgetTester tester, String label) =>
    Focus.of(tester.element(find.text(label).first));

/// Presses Tab until [node] has focus. Fails after [max] presses.
Future<void> tabTo(WidgetTester tester, FocusNode node, {int max = 60}) async {
  for (var i = 0; i < max; i++) {
    if (node.hasPrimaryFocus) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('Tab never reached ${node.debugLabel ?? node}');
}

void main() {
  testWidgets('one level 1 heading and the progress text', (tester) async {
    await pumpWizard(tester);
    final level1 = find.byWidgetPredicate((w) => w is Heading && w.level == 1);
    expect(level1, findsOneWidget);
    expect(tester.widget<Heading>(level1).text, 'Setup');
    expect(stepLine(1, 'Welcome'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Heading && w.level == 2 && w.text == 'Welcome',
      ),
      findsOneWidget,
    );
    expect(find.text('Read-only'), findsOneWidget);
    expect(find.text('Private'), findsOneWidget);
    expect(find.textContaining('on this PC only'), findsOneWidget);
  });

  testWidgets('keyboard: Tab to Next and Enter moves on and focuses the '
      'step heading', (tester) async {
    await pumpWizard(tester);
    await tabTo(tester, buttonFocus(tester, 'Next'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(stepLine(2, 'Campus'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'setup step heading',
    );

    // Tab from the heading reaches Back, and Space activates it.
    await tabTo(tester, buttonFocus(tester, 'Back'));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(stepLine(1, 'Welcome'), findsOneWidget);
  });

  testWidgets('keyboard: Tab cycles through the campus step without a trap', (
    tester,
  ) async {
    final w = await pumpWizard(tester, initialStep: SetupStep.campus);
    final seen = <FocusNode>{};
    for (var i = 0; i < 80; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final f = FocusManager.instance.primaryFocus;
      if (f != null) seen.add(f);
    }
    // Every main control is reached: the name field, the shop fields and
    // the button bar.
    for (final label in ['Back', 'Next', 'Close setup', 'Use test area']) {
      expect(seen, contains(buttonFocus(tester, label)), reason: label);
    }
    expect(seen.length, greaterThan(8));
    expect(w.closed, 0);
  });

  testWidgets('campus: validation messages next to the fields', (tester) async {
    final w = await pumpWizard(tester, initialStep: SetupStep.campus);
    await tapButton(tester, 'Next');
    expect(stepLine(2, 'Campus'), findsOneWidget);
    expect(find.text('Enter the campus name.'), findsOneWidget);
    expect(
      find.text('Choose the campus area on the map, or type its corners.'),
      findsOneWidget,
    );

    await enterField(tester, 'Campus name (required)', 'Tallowmere');
    await tapButton(tester, 'Use test area');
    await enterField(tester, 'Shop latitude', '95');
    await enterField(tester, 'Shop longitude', 'east');
    await tapButton(tester, 'Next');
    expect(find.text('Latitude must be from -90 to 90.'), findsOneWidget);
    expect(find.text('Enter a longitude, such as -120.0034.'), findsOneWidget);
    expect(w.app.configState.config.campus, isNull);

    await tapButton(tester, 'Use the centre of the campus area');
    await tapButton(tester, 'Next');
    expect(stepLine(3, 'Buildings'), findsOneWidget);
    final campus = w.app.configState.config.campus!;
    expect(campus.name, 'Tallowmere');
    expect(campus.defaultShop!.point.lat, closeTo(45.005, 1e-9));
  });

  testWidgets('buildings: OpenStreetMap preview, uncheck, import', (
    tester,
  ) async {
    final world =
        WizardWorld(
            config: AppConfig(
              campus: Campus(
                name: 'Tallowmere',
                center: const GeoPoint(45.005, -120.005),
              ),
            ),
          )
          ..overpass = {
            'elements': [
              osmWay(1, {
                'building': 'university',
                'name': 'Science Hall',
                'ref': 'SCI',
              }),
              osmWay(2, {'building': 'university', 'name': 'Library'}),
            ],
          };
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.buildings,
    );
    expect(find.textContaining('public Overpass service'), findsOneWidget);
    await tapButton(tester, 'Import buildings from OpenStreetMap');
    expect(world.overpassRequests.single.method, 'GET');
    expect(find.text('Found 2 buildings'), findsOneWidget);
    expect(find.text('Short code (ref): SCI'), findsOneWidget);
    expect(find.text('No short code'), findsOneWidget);
    expect(find.text('2 buildings selected.'), findsOneWidget);

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Library'));
    await settle(tester);
    expect(find.text('1 building selected.'), findsOneWidget);
    await tapButton(tester, 'Add 1 selected building');
    final buildings = w.app.configState.config.buildings;
    expect(buildings.map((b) => b.name), ['Science Hall']);
    expect(buildings.single.acronym, 'SCI');
    expect(find.text('Added 1 building.'), findsOneWidget);

    // The editor's changes are saved when the step is left.
    await tapButton(tester, 'Add test building');
    await tapButton(tester, 'Next');
    expect(stepLine(4, 'Data sources'), findsOneWidget);
    expect(w.app.configState.config.buildings, hasLength(2));
  });

  testWidgets('skip marks a step skipped and moves on', (tester) async {
    await pumpWizard(tester, initialStep: SetupStep.buildings);
    await tapButton(tester, 'Skip this step');
    expect(stepLine(4, 'Data sources'), findsOneWidget);
    expect(find.text('Skipped'), findsOneWidget);
  });

  testWidgets('rooms: fetch now, bulk select and accept, review count', (
    tester,
  ) async {
    final world = WizardWorld(
      config: smallCampus(
        sources: [
          SourceConfig(
            id: 'gve',
            kind: SourceKind.gve,
            label: 'GVE (test)',
            baseUrl: Uri.parse('https://gve.example.edu'),
          ),
        ],
      ),
    );
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.rooms,
      start: true,
    );
    expect(find.text('New rooms: none found'), findsOneWidget);
    world.roomHints = ['SCI 101', 'SCI 103', 'SCI 104'];
    await pumpUntilFound(tester, find.text('Fetch now'));
    await tapButton(tester, 'Fetch now');
    await settle(tester);
    expect(find.text('New rooms: 2 found'), findsOneWidget);
    expect(find.text('2 rooms selected.'), findsOneWidget);

    await tapButton(tester, 'Select no rooms');
    expect(find.text('0 rooms selected.'), findsOneWidget);
    expect(buttonEnabled(tester, 'Add 0 selected rooms'), isFalse);

    await tapButton(tester, 'Select all rooms');
    await tapButton(tester, 'Add 2 selected rooms');
    expect(w.app.configState.config.rooms, hasLength(4));
    expect(find.text('Added 2 rooms.'), findsOneWidget);

    await tapButton(tester, 'Open Rooms & devices');
    expect(w.opened, [AppDestination.rooms]);
  });

  testWidgets('network: sign-off warning and a link to the Network screen', (
    tester,
  ) async {
    final w = await pumpWizard(tester, initialStep: SetupStep.network);
    expect(find.text('Get sign-off first'), findsOneWidget);
    await tapButton(tester, 'Open the Network screen');
    expect(w.opened, [AppDestination.network]);
  });

  testWidgets('finish: summary, desktop options and start monitoring', (
    tester,
  ) async {
    final w = await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.finish,
    );
    expect(find.text('Tallowmere University'), findsOneWidget);
    expect(
      find.textContaining('Without a schedule, room priorities read Unknown'),
      findsOneWidget,
    );

    expect(w.app.desktopState.launchAtLogin, isFalse);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Start with Windows'));
    await settle(tester);
    expect(w.app.desktopState.launchAtLogin, isTrue);

    final tray = find.widgetWithText(
      SwitchListTile,
      'Keep running in the tray when closed',
    );
    final before = w.app.desktopState.closeToTray;
    await tester.ensureVisible(tray);
    await tester.tap(tray);
    await settle(tester);
    expect(w.app.desktopState.closeToTray, !before);

    await tapButton(tester, 'Start monitoring');
    expect(w.closed, 1);
  });

  testWidgets('finish: start monitoring waits for the campus', (tester) async {
    await pumpWizard(tester, initialStep: SetupStep.finish);
    expect(buttonEnabled(tester, 'Start monitoring'), isFalse);
    expect(find.textContaining('The campus is not set.'), findsOneWidget);
  });

  testWidgets('welcome: try demo mode explains and asks to restart', (
    tester,
  ) async {
    final w = await pumpWizard(tester);
    expect(
      find.textContaining('Demo mode shows a fictional campus'),
      findsOneWidget,
    );
    await tapButton(tester, 'Try demo mode');
    expect(w.demoRequests, 1);
  });

  testWidgets('close setup closes the wizard', (tester) async {
    final w = await pumpWizard(tester);
    await tapButton(tester, 'Close setup');
    expect(w.closed, 1);
  });
}
