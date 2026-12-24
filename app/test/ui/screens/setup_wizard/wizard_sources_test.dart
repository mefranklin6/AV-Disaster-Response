import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_servers/mock_servers.dart'
    show startMockServers, writeSampleCsv;

import 'wizard_harness.dart';

/// Every string shown in a [Text] or [EditableText] on screen.
Iterable<String> shownText(WidgetTester tester) sync* {
  for (final t in tester.widgetList<Text>(find.byType(Text))) {
    if (t.data case final data?) yield data;
    if (t.textSpan case final span?) yield span.toPlainText();
  }
  for (final e in tester.widgetList<EditableText>(find.byType(EditableText))) {
    yield e.controller.text;
  }
}

void main() {
  const password = 'Tr0ub4dor-and-3';

  testWidgets('GVE: validation, obscured password, one test per sign-in, '
      'secret only in the secret store', (tester) async {
    final world = WizardWorld(config: smallCampus());
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.sources,
    );
    expect(
      find.text('Available for live testing; verification in progress'),
      findsNWidgets(2),
    );
    expect(
      find.text('Built from vendor docs; tested against mock servers only'),
      findsNWidgets(2),
    );
    expect(find.textContaining('Tested against live'), findsNothing);

    await tapButton(tester, 'Add Extron GVE');
    expect(find.text('Add Extron GVE'), findsWidgets);
    await tapButton(tester, 'Save source');
    expect(find.text('Enter the server address.'), findsOneWidget);
    expect(find.text('Enter the GVE user name.'), findsOneWidget);
    expect(w.app.configState.config.sources, isEmpty);

    await enterField(
      tester,
      'Server address (required)',
      'http://gve.example.edu',
    );
    await enterField(tester, 'GVE user name (required)', 'svc-readonly');
    await tapButton(tester, 'Save source');
    expect(find.text('Use an https:// address.'), findsOneWidget);

    await enterField(
      tester,
      'Server address (required)',
      'https://gve.example.edu',
    );
    await tapButton(tester, 'Save source');
    expect(find.text('Enter the password.'), findsOneWidget);

    // Certificate fields: PEM text and SHA-256 fingerprints are checked.
    await tapButton(tester, 'Certificate settings (optional)');
    await enterField(
      tester,
      'Campus certificate authority (PEM)',
      'not a certificate',
    );
    await enterField(
      tester,
      'Pinned certificate fingerprints (SHA-256), one per line',
      'abc',
    );
    await tapButton(tester, 'Save source');
    expect(find.textContaining('-----BEGIN CERTIFICATE-----.'), findsOneWidget);
    expect(
      find.textContaining('Line 1 is not a SHA-256 fingerprint'),
      findsOneWidget,
    );
    await enterField(tester, 'Campus certificate authority (PEM)', '');
    await enterField(
      tester,
      'Pinned certificate fingerprints (SHA-256), one per line',
      List.filled(32, 'ab').join(':'),
    );

    final secretField = fieldNamed(tester, 'GVE password');
    expect(secretField.obscureText, isTrue);
    expect(secretField.enableSuggestions, isFalse);
    await enterField(tester, 'GVE password', password);

    // A rejected sign-in is reported in words and not tried again.
    world.health['gve'] = SourceHealth(
      sourceId: 'gve',
      status: SourceStatus.authFailed,
      message: 'HTTP 401.',
    );
    await tapButton(tester, 'Test connection');
    expect(world.tests, 1);
    expect(world.testedSecrets, [password]);
    expect(find.text('Sign-in rejected'), findsOneWidget);
    expect(
      find.textContaining('The server rejected the sign-in.'),
      findsOneWidget,
    );
    expect(buttonEnabled(tester, 'Test connection'), isFalse);
    await tester.pump(const Duration(minutes: 2));
    expect(world.tests, 1);
    expect(w.app.secrets, isA<FlakySecretStore>());
    expect(await w.app.secrets.read(SecretKeys.source('gve')), isNull);

    // Changing the password allows one more test.
    world.health.remove('gve');
    await enterField(tester, 'GVE password', '$password!');
    expect(buttonEnabled(tester, 'Test connection'), isTrue);
    await tapButton(tester, 'Test connection');
    expect(world.tests, 2);
    expect(find.text('Connected'), findsOneWidget);

    await tapButton(tester, 'Save source');
    expect(find.text('Saved Extron GVE.'), findsOneWidget);
    final saved = w.app.configState.config.sourceById('gve')!;
    expect(saved.baseUrl, Uri.parse('https://gve.example.edu'));
    expect(saved.options['username'], 'svc-readonly');
    expect(saved.secretRef, SecretKeys.source('gve'));
    expect(await w.app.secrets.read(SecretKeys.source('gve')), '$password!');

    // The secret is in no export, no option and nowhere on screen.
    expect(w.app.configState.exportJson(), isNot(contains(password)));
    expect(saved.toJson().toString(), isNot(contains(password)));
    expect(shownText(tester).any((t) => t.contains(password)), isFalse);

    // Editing keeps the saved password unless a new one is typed.
    await tapButton(tester, 'Edit Extron GVE');
    expect(
      find.text('Saved. Leave blank to keep the saved password.'),
      findsOneWidget,
    );
    expect(fieldNamed(tester, 'GVE password').controller!.text, isEmpty);
  });

  testWidgets('AV-System-Metrics token and NetDisco sign-in are obscured '
      'and kept out of the export', (tester) async {
    final world = WizardWorld(config: smallCampus());
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.sources,
    );

    await tapButton(tester, 'Add AV-System-Metrics');
    expect(fieldNamed(tester, 'API token').obscureText, isTrue);
    await enterField(
      tester,
      'Server address (required)',
      'https://avsm.example.edu',
    );
    await enterField(tester, 'API token', 'avsm-token-123456');
    await tapButton(tester, 'Save source');
    expect(
      await w.app.secrets.read(SecretKeys.source('avsm')),
      'avsm-token-123456',
    );

    await tapButton(tester, 'Add NetDisco');
    await enterField(
      tester,
      'Server address (required)',
      'https://netdisco.example.edu',
    );
    await tapButton(tester, 'User name and password');
    expect(fieldNamed(tester, 'NetDisco password').obscureText, isTrue);
    await enterField(tester, 'NetDisco user name', 'nd-reader');
    await enterField(tester, 'NetDisco password', 'nd-pass-987');
    await enterField(tester, 'Subnets to read', '10.0.0.0/8');
    await tapButton(tester, 'Save source');
    expect(find.textContaining('is larger than a /16'), findsOneWidget);
    await enterField(tester, 'Subnets to read', '10.40.11.0/24');
    await tapButton(tester, 'Save source');
    final nd = w.app.configState.config.sourceById('netdisco')!;
    expect(nd.options['authMode'], 'login');
    expect(
      await w.app.secrets.read(SecretKeys.source('netdisco')),
      contains('nd-pass-987'),
    );

    final export = w.app.configState.exportJson();
    for (final secret in ['avsm-token-123456', 'nd-pass-987', 'nd-reader']) {
      expect(export, isNot(contains(secret)), reason: secret);
      expect(shownText(tester).any((t) => t.contains(secret)), isFalse);
    }
  });

  testWidgets('Remove asks first and deletes the saved secret', (tester) async {
    final world = WizardWorld(
      config: smallCampus(
        sources: [
          SourceConfig(
            id: 'gve',
            kind: SourceKind.gve,
            label: 'GVE (test)',
            baseUrl: Uri.parse('https://gve.example.edu'),
            secretRef: SecretKeys.source('gve'),
          ),
        ],
      ),
    );
    await world.secrets.write(SecretKeys.source('gve'), password);
    final w = await pumpWizard(
      tester,
      world: world,
      initialStep: SetupStep.sources,
    );
    await tapButton(tester, 'Remove GVE (test)');
    await tapButton(tester, 'Remove source');
    expect(w.app.configState.config.sources, isEmpty);
    expect(await world.secrets.read(SecretKeys.source('gve')), isNull);
  });

  group('schedule file CSV mapping', () {
    late String csvPath;
    late List<int> csvBytes;
    late List<String> personText;
    late int events;

    setUpAll(() async {
      final mock = await startMockServers();
      final dir = await Directory.systemTemp.createTemp('adr-wizard-csv');
      try {
        final file = await writeSampleCsv(mock.sim, dir);
        csvPath = file.path;
        csvBytes = await file.readAsBytes();
        final schedule = mock.sim.campus.schedule;
        events = schedule.length;
        personText = {
          for (final e in schedule) ...[e.instructorName, e.title],
        }.toList();
      } finally {
        await mock.close();
        await dir.delete(recursive: true);
      }
    });

    testWidgets('header sniffing, preview without names, saved mapping', (
      tester,
    ) async {
      final world = WizardWorld(config: smallCampus());
      final read = <String>[];
      final w = await pumpWizard(
        tester,
        world: world,
        initialStep: SetupStep.sources,
        pickFile: () async => csvPath,
        readFile: (path) async {
          read.add(path);
          return csvBytes;
        },
      );
      await tapButton(tester, 'Add Schedule file');
      await tapButton(tester, 'Save source');
      expect(find.text('Enter or choose the file.'), findsOneWidget);

      await tapButton(tester, 'Choose file');
      expect(read, [csvPath]);
      expect(find.text('Columns'), findsOneWidget);
      expect(find.textContaining('The file has 8 columns.'), findsOneWidget);
      expect(
        find.textContaining('may contain names and will not be imported'),
        findsOneWidget,
      );
      expect(find.text('Preview'), findsOneWidget);
      expect(find.textContaining('Read $events rows'), findsOneWidget);
      for (final header in ['Location', 'Start', 'End', 'Headcount']) {
        expect(find.text(header), findsWidgets, reason: header);
      }
      // No instructor or event name reaches the screen.
      final shown = shownText(tester).toList();
      for (final text in personText) {
        expect(
          shown.any((s) => s.contains(text)),
          isFalse,
          reason: 'shown: $text',
        );
      }

      // Clearing the start column is reported next to the mapping.
      final start = find.widgetWithText(
        DropdownButtonFormField<String>,
        'Start column (required)',
      );
      void pick(String value) => tester
          .widget<DropdownButtonFormField<String>>(start)
          .onChanged!(value);
      pick('');
      await settle(tester);
      expect(find.text('Choose the start column.'), findsOneWidget);
      expect(find.text('Preview'), findsNothing);
      await tapButton(tester, 'Save source');
      expect(w.app.configState.config.sources, isEmpty);

      pick('Start Time');
      await settle(tester);
      expect(find.text('Preview'), findsOneWidget);
      await tapButton(tester, 'Save source');
      final source = w.app.configState.config.sources.single;
      expect(source.kind, SourceKind.scheduleFile);
      expect(source.options['path'], csvPath);
      expect(source.options['csvMapping'], isNotNull);
      expect(source.options.toString(), isNot(contains('Instructor')));
      expect(source.secretRef, isNull);
    });
  });
}
