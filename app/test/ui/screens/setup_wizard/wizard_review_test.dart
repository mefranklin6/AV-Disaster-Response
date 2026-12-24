import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'wizard_harness.dart';

/// A campus with one GVE source whose password is saved.
WizardWorld _gveWorld() => WizardWorld(
  config: smallCampus(
    sources: [
      SourceConfig(
        id: 'gve',
        kind: SourceKind.gve,
        label: 'GVE (test)',
        baseUrl: Uri.parse('https://gve.example.edu'),
        secretRef: SecretKeys.source('gve'),
        options: const {'username': 'svc-readonly'},
      ),
    ],
  ),
);

void main() {
  testWidgets('a server address with a user name, password or token is '
      'refused', (tester) async {
    final w = await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.sources,
    );
    await tapButton(tester, 'Add AV-System-Metrics');
    await enterField(tester, 'API token', 'avsm-token-1');
    await enterField(
      tester,
      'Server address (required)',
      'https://admin:hunter2@avsm.example.edu',
    );
    await tapButton(tester, 'Save source');
    expect(
      find.textContaining('Leave the user name and password out'),
      findsOneWidget,
    );
    await enterField(
      tester,
      'Server address (required)',
      'https://avsm.example.edu/?token=abc',
    );
    await tapButton(tester, 'Save source');
    expect(find.textContaining('Leave out anything after'), findsOneWidget);
    expect(w.app.configState.config.sources, isEmpty);
    expect(w.app.configState.exportJson(), isNot(contains('hunter2')));
  });

  testWidgets('a rejected GVE sign-in blocks tests from the card and the '
      'edit form until the password changes', (tester) async {
    final world = _gveWorld();
    await world.secrets.write(SecretKeys.source('gve'), 'old-pass');
    world.health['gve'] = SourceHealth(
      sourceId: 'gve',
      status: SourceStatus.authFailed,
    );
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.sources,
    );
    await tapButton(tester, 'Test GVE (test)');
    expect(world.tests, 1);
    expect(find.text('Sign-in rejected'), findsOneWidget);
    expect(buttonEnabled(tester, 'Test GVE (test)'), isFalse);

    // The edit form remembers the rejection.
    await tapButton(tester, 'Edit GVE (test)');
    expect(buttonEnabled(tester, 'Test connection'), isFalse);
    // Saving other settings keeps the card's test off.
    await enterField(tester, 'Device types to include', 'Video_Projector');
    await tapButton(tester, 'Save source');
    expect(buttonEnabled(tester, 'Test GVE (test)'), isFalse);

    // A new password, kept exactly as typed, allows one more test.
    await tapButton(tester, 'Edit GVE (test)');
    await enterField(tester, 'GVE password', ' new pass ');
    expect(buttonEnabled(tester, 'Test connection'), isTrue);
    await tapButton(tester, 'Save source');
    expect(await world.secrets.read(SecretKeys.source('gve')), ' new pass ');
    // The rejection belonged to the old password, so it is gone.
    expect(find.text('Sign-in rejected'), findsNothing);
    expect(find.text('Not tested'), findsWidgets);
    expect(buttonEnabled(tester, 'Test GVE (test)'), isTrue);
    expect(world.tests, 1);
    world.health.remove('gve');
    await tapButton(tester, 'Test GVE (test)');
    expect(world.tests, 2);
    expect(world.testedSecrets.last, ' new pass ');
    expect(find.text('Connected'), findsOneWidget);
    expect(w.app.configState.exportJson(), isNot(contains('new pass')));
  });

  testWidgets('a failed save keeps the form open and says so', (tester) async {
    final world = WizardWorld(config: smallCampus());
    final said = captureAnnouncements(tester);
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.sources,
    );
    world.secrets.failWrites = true;
    await tapButton(tester, 'Add AV-System-Metrics');
    await enterField(
      tester,
      'Server address (required)',
      'https://avsm.example.edu',
    );
    await enterField(tester, 'API token', 'avsm-token-1');
    await tapButton(tester, 'Save source');
    expect(tester.takeException(), isNull);
    const error =
        'The source could not be saved. Nothing was changed. Try again.';
    expect(find.text(error), findsOneWidget);
    expect(said, contains(error));
    expect(w.app.configState.config.sources, isEmpty);
    expect(buttonEnabled(tester, 'Save source'), isTrue);

    world.secrets.failWrites = false;
    await tapButton(tester, 'Save source');
    expect(w.app.configState.config.sources.single.id, 'avsm');
    expect(find.text(error), findsNothing);
  });

  testWidgets('moving focus through a source form does not block leaving; '
      'typing does', (tester) async {
    final said = captureAnnouncements(tester);
    await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.sources,
    );
    await tapButton(tester, 'Add Extron GVE');
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tapButton(tester, 'Next');
    expect(stepLine(5, 'Rooms'), findsOneWidget);

    await tapButton(tester, 'Back');
    await tapButton(tester, 'Add Extron GVE');
    await enterField(tester, 'GVE user name (required)', 'svc');
    await tapButton(tester, 'Next');
    expect(stepLine(4, 'Data sources'), findsOneWidget);
    const error = 'Save or cancel the source you are editing before you go on.';
    expect(find.text(error), findsOneWidget);
    expect(said, contains(error));
  });

  testWidgets('a certificate error opens the collapsed certificate section', (
    tester,
  ) async {
    await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.sources,
    );
    await tapButton(tester, 'Add Extron GVE');
    await tapButton(tester, 'Certificate settings (optional)');
    await enterField(
      tester,
      'Campus certificate authority (PEM)',
      'not a certificate',
    );
    // Collapse the section again, then save.
    await tapButton(tester, 'Certificate settings (optional)');
    expect(find.text('Campus certificate authority (PEM)'), findsNothing);
    await enterField(
      tester,
      'Server address (required)',
      'https://gve.example.edu',
    );
    await enterField(tester, 'GVE user name (required)', 'svc');
    await enterField(tester, 'GVE password', 'pw');
    await tapButton(tester, 'Save source');
    expect(find.textContaining('-----BEGIN CERTIFICATE-----.'), findsOneWidget);
    final pem = find.widgetWithText(
      TextField,
      'Campus certificate authority (PEM)',
    );
    bool pemFocused() => tester
        .widget<EditableText>(
          find.descendant(of: pem, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus;
    expect(pemFocused(), isTrue);

    // Typing in the field keeps focus there (the section is not rebuilt).
    await tester.enterText(pem, '-----BEGIN CERTIFICATE-----');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump();
    expect(pemFocused(), isTrue);
  });

  testWidgets('a schedule file that is not a CSV is reported in words', (
    tester,
  ) async {
    await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.sources,
      pickFile: () async => r'C:\Schedules\today.csv',
      readFile: (_) async => throw const FormatException('bad bytes'),
    );
    await tapButton(tester, 'Add Schedule file');
    await tapButton(tester, 'Choose file');
    expect(tester.takeException(), isNull);
    expect(
      find.textContaining('could not be read as a CSV schedule'),
      findsOneWidget,
    );
  });

  testWidgets('closing setup keeps valid campus edits', (tester) async {
    final w = await pumpWizard(tester, initialStep: SetupStep.campus);
    await enterField(tester, 'Campus name (required)', 'Tallowmere');
    await tapButton(tester, 'Use test area');
    await tapButton(tester, 'Close setup');
    expect(w.closed, 1);
    expect(w.app.configState.config.campus?.name, 'Tallowmere');
  });

  testWidgets('the campus area problem is spoken when Next is refused', (
    tester,
  ) async {
    final said = captureAnnouncements(tester);
    await pumpWizard(tester, initialStep: SetupStep.campus);
    await enterField(tester, 'Campus name (required)', 'Tallowmere');
    await tapButton(tester, 'Next');
    expect(stepLine(2, 'Campus'), findsOneWidget);
    expect(
      said,
      contains('Choose the campus area on the map, or type its corners.'),
    );
  });

  testWidgets('building edits are saved when the wizard goes away before '
      'the save delay', (tester) async {
    final w = await pumpWizard(
      tester,
      world: WizardWorld(config: smallCampus()),
      initialStep: SetupStep.buildings,
    );
    await tapButton(tester, 'Add test building');
    expect(w.app.configState.config.buildings, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(w.app.configState.config.buildings, hasLength(2));
  });

  testWidgets('the building import result is spoken', (tester) async {
    final said = captureAnnouncements(tester);
    final world = WizardWorld(config: smallCampus())
      ..overpass = {
        'elements': [
          osmWay(1, {'building': 'yes', 'name': 'Library'}),
          osmWay(2, {'building': 'yes', 'name': 'Gym'}),
        ],
      };
    await pumpWizard(tester, world: world, initialStep: SetupStep.buildings);
    await tapButton(tester, 'Import buildings from OpenStreetMap');
    expect(said, contains('Found 2 buildings.'));
  });
}
