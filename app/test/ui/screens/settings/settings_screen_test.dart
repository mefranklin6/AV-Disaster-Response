import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/ui/screens/settings/data_section.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_harness.dart';

void main() {
  testWidgets('one level 1 heading and a level 2 heading per section', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);

    final level1 = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.headingLevel == 1,
    );
    expect(level1, findsOneWidget);
    expect(
      find.descendant(of: level1, matching: find.text('Settings')),
      findsOneWidget,
    );
    for (final s in SettingsSectionId.values) {
      final heading = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.headingLevel == 2 &&
            w.child is Text &&
            (w.child! as Text).data == s.title,
      );
      expect(heading, findsOneWidget, reason: s.title);
    }
  });

  group('validation', () {
    testWidgets('detection fields show the settings messages under them', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      const n = 'Devices going offline (N)';

      await typeInto(tester, settingsField(n), '0');
      expect(fieldError(tester, n), 'Must be at least 1.');

      await typeInto(tester, settingsField(n), 'six');
      expect(fieldError(tester, n), 'Enter a whole number.');

      const percent = 'Share of a building offline';
      await typeInto(tester, settingsField(percent), '150');
      expect(
        fieldError(tester, percent),
        'Must be more than 0 and at most 100.',
      );

      await tapVisible(tester, saveButton('Incident detection'));
      expect(
        find.text('Problem: Not saved. Fix the problems marked above.'),
        findsOneWidget,
      );
      expect(
        h.app.configState.config.settings.detection,
        const DetectionSettings(),
        reason: 'nothing is saved while a field has a problem',
      );
    });

    testWidgets('polling enforces the 5 second minimum', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);

      await typeInto(tester, settingsField('Normally'), '3');
      expect(fieldError(tester, 'Normally'), 'Must be at least 5 seconds.');
      await typeInto(tester, settingsField('During an incident'), '4');
      expect(
        fieldError(tester, 'During an incident'),
        'Must be at least 5 seconds.',
      );
      await typeInto(tester, settingsField('Normally'), '30');
      expect(fieldError(tester, 'Normally'), isNull);
    });

    testWidgets('monitoring can be paused and resumed in the window', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Pause monitoring'));
      expect(h.app.status.monitoringPaused, isTrue);
      expect(find.textContaining('Monitoring is paused'), findsOneWidget);
      expect(
        tester.takeAnnouncements().map((a) => a.message),
        contains('Monitoring paused.'),
      );
      await tapVisible(tester, find.text('Resume monitoring'));
      expect(h.app.status.monitoringPaused, isFalse);
      expect(find.text('Pause monitoring'), findsOneWidget);
    });

    testWidgets('a pattern with a bad expression shows the error', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Edit and test').first);

      await typeInto(tester, settingsField('Regular expression'), '([A-Z]+');
      expect(
        fieldError(tester, 'Regular expression'),
        'Not a valid regular expression.',
      );
      expect(
        find.textContaining('Problem: The expression is not valid'),
        findsOneWidget,
      );
    });

    testWidgets('a travel pair needs two different buildings', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Add walking time'));
      await tapVisible(tester, saveButton('Travel and dispatch'));
      expect(find.text('Choose a building.'), findsNWidgets(2));
      expect(h.app.configState.config.settings.travel.pairOverrides, isEmpty);
    });
  });

  group('save and reset', () {
    testWidgets('detection saves, then resets to the defaults', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      const n = 'Devices going offline (N)';

      await typeInto(tester, settingsField(n), '7');
      expect(find.text('Unsaved changes'), findsOneWidget);
      await tapVisible(tester, saveButton('Incident detection'));
      expect(h.app.configState.config.settings.detection.minNewOffline, 7);
      expect(find.text('Saved.'), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(
        tester.takeAnnouncements().map((a) => a.message),
        contains('Incident detection saved.'),
      );

      await tapVisible(tester, resetButton('Incident detection'));
      final defaults = const DetectionSettings().minNewOffline;
      expect(
        tester.widget<TextField>(settingsField(n)).controller!.text,
        '$defaults',
      );
      expect(find.textContaining('Defaults filled in.'), findsOneWidget);
      expect(
        h.app.configState.config.settings.detection.minNewOffline,
        7,
        reason: 'reset fills the form; Save keeps it',
      );
      await tapVisible(tester, saveButton('Incident detection'));
      expect(
        h.app.configState.config.settings.detection,
        const DetectionSettings(),
      );
    });

    testWidgets('turning automatic detection off is saved', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Detect incidents automatically'));
      expect(
        find.textContaining('Automatic detection is off.'),
        findsOneWidget,
      );
      await tapVisible(tester, saveButton('Incident detection'));
      expect(h.app.configState.config.settings.detection.enabled, isFalse);
    });

    testWidgets('priority rules follow the thresholds as they are typed', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      expect(
        find.text('In session, with more than 15 minutes left.'),
        findsOneWidget,
      );
      expect(find.text('Next class starts within 60 minutes.'), findsOneWidget);

      await typeInto(
        tester,
        settingsField('In session: minutes left for P1'),
        '20',
      );
      await typeInto(tester, settingsField('Starts within, for P3'), '45');
      expect(
        find.text('In session, with more than 20 minutes left.'),
        findsOneWidget,
      );
      expect(
        find.text('In session, with 20 minutes or less left.'),
        findsOneWidget,
      );
      expect(find.text('Next class starts within 45 minutes.'), findsOneWidget);

      await tapVisible(tester, saveButton('Schedule priority'));
      final saved = h.app.configState.config.settings.priority;
      expect(saved.inSessionRemainingMinutes, 20);
      expect(saved.startsWithinMinutes, 45);
    });

    testWidgets('service minutes per device type are edited as rows', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final before = h.app.configState.config.settings.travel;
      final rows = before.defaultServiceMinutes.length;

      await tapVisible(tester, find.text('Add device type'));
      await typeInto(
        tester,
        settingsField('Device type', index: rows),
        'Kiosk',
      );
      await typeInto(tester, settingsField('Minutes', index: rows), '12');
      await tapVisible(tester, saveButton('Travel and dispatch'));
      expect(
        h.app.configState.config.settings.travel.defaultServiceMinutes['Kiosk'],
        12,
      );
    });

    testWidgets('pair overrides save building A, building B and minutes', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Add walking time'));

      Future<void> choose(String label, String building) async {
        await tapVisible(
          tester,
          find.descendant(
            of: find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}')),
            matching: find.byType(DropdownButton<String>),
          ),
        );
        await tester.tap(find.text(building).last);
        await settle(tester);
      }

      await choose('Building A, walking time 1', 'Science Hall (SCI)');
      await choose('Building B, walking time 1', 'Library (LIB)');
      await typeInto(
        tester,
        find.descendant(
          of: find.bySemanticsLabel(RegExp('^Minutes, walking time 1')),
          matching: find.byType(TextField),
        ),
        '9',
      );
      await tapVisible(tester, saveButton('Travel and dispatch'));
      final pairs = h.app.configState.config.settings.travel.pairOverrides;
      expect(pairs, hasLength(1));
      expect(pairs.single.fromBuildingId, 'sci');
      expect(pairs.single.toBuildingId, 'lib');
      expect(pairs.single.minutes, 9);
    });

    testWidgets('retention days are saved', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await typeInto(tester, settingsField('Closed incidents'), '0');
      expect(fieldError(tester, 'Closed incidents'), isNotNull);
      await typeInto(tester, settingsField('Closed incidents'), '400');
      expect(fieldError(tester, 'Closed incidents'), isNull);
      await tapVisible(tester, saveButton('Data and privacy'));
      expect(h.app.configState.config.settings.retention.incidentDays, 400);
    });
  });

  group('room matching', () {
    testWidgets('the pattern tester runs on inventory names as you type', (
      tester,
    ) async {
      final h = await SettingsHarness.create(
        devices: {'g1': 'SCI 101', 'g2': 'LIB 104', 'g3': 'Annex Lobby'},
      );
      await h.pump(tester);
      await tapVisible(tester, find.text('Edit and test').first);

      expect(find.text('SCI 101'), findsWidgets);
      expect(find.text('Science Hall, room 101'), findsOneWidget);
      expect(find.text('Library, room 104'), findsOneWidget);
      expect(find.textContaining('Matched 2 of 3 samples.'), findsOneWidget);

      // The commander's own samples are tested too.
      await typeInto(
        tester,
        settingsField('Your own samples, one per line'),
        'SCI 105',
      );
      expect(find.text('Science Hall, room 105'), findsOneWidget);
      expect(find.textContaining('Matched 3 of 4 samples.'), findsOneWidget);

      // A pattern that reads nothing updates the results at once.
      await typeInto(
        tester,
        settingsField('Regular expression'),
        r'^ZZZ(\d)(\d)$',
      );
      expect(find.text('Science Hall, room 101'), findsNothing);
      expect(find.textContaining('Matched 0 of 4 samples.'), findsOneWidget);
      await h.close(tester);
    });

    testWidgets('inventory samples hold room hints, hostnames, locations', (
      tester,
    ) async {
      final config = AppConfig(
        rooms: [
          Room(id: 'r', buildingId: 'b', number: '1', aliases: const ['Aud']),
        ],
      );
      final samples = inventorySamples(
        config: config,
        entries: [
          ScheduleEntry(
            sourceId: 'astra',
            roomId: 'r',
            locationText: 'SCI 101',
            start: DateTime(2026, 3, 9, 9),
            end: DateTime(2026, 3, 9, 10),
          ),
        ],
      );
      expect(samples[MatchTarget.roomName], ['Aud']);
      expect(samples[MatchTarget.location], ['SCI 101']);
      expect(samples[MatchTarget.hostname], isEmpty);
    });

    testWidgets('patterns reorder, turn off and save', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final before = h.app.configState.config.settings.matching.patterns;

      await tapVisible(tester, find.text('Move down').first);
      await tapVisible(tester, find.text('Use this pattern').first);
      await tapVisible(tester, saveButton('Room matching'));
      final after = h.app.configState.config.settings.matching.patterns;
      expect(after[0].id, before[1].id);
      expect(after[1].id, before[0].id);
      expect(after[0].enabled, isFalse);
    });

    testWidgets('aliases and subnets need a building and a valid value', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Add subnet'));
      await typeInto(
        tester,
        find.descendant(
          of: find.bySemanticsLabel(RegExp(r'^Subnet \(CIDR\), subnet 1')),
          matching: find.byType(TextField),
        ),
        '10.0.0.0/99',
      );
      expect(find.text('Not a valid IPv4 CIDR.'), findsOneWidget);
      expect(find.text('Choose a building.'), findsOneWidget);
    });
  });

  group('data sources', () {
    testWidgets('turn off, edit and remove a source with its secret', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      expect(find.text('GVE (test)'), findsOneWidget);
      expect(find.textContaining(gveSecret), findsNothing);

      await tapVisible(tester, find.bySemanticsLabel('Use GVE (test)'));
      expect(h.app.configState.config.sources.single.enabled, isFalse);
      expect(find.text('Turned off'), findsWidgets);

      await tapVisible(tester, find.bySemanticsLabel('Edit GVE (test)'));
      expect(find.text('Edit GVE (test)'), findsOneWidget);
      expect(find.textContaining(gveSecret), findsNothing);
      await tapVisible(tester, find.text('Cancel'));
      expect(find.text('Edit GVE (test)'), findsNothing);

      await tapVisible(tester, find.bySemanticsLabel('Remove GVE (test)'));
      expect(find.text('Remove GVE (test)?'), findsOneWidget);
      await tester.tap(find.text('Remove source'));
      await settle(tester);
      expect(h.app.configState.config.sources, isEmpty);
      expect(
        await h.app.secrets.contains(SecretKeys.source('gve')),
        isFalse,
        reason: 'removing a source deletes its secret',
      );
      expect(find.text('No data sources yet'), findsOneWidget);
    });
  });

  group('data and privacy', () {
    testWidgets('export holds no secrets', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(
        tester,
        find.widgetWithText(OutlinedButton, 'Export configuration'),
      );
      expect(h.files.saved, hasLength(1));
      final text = h.files.saved.values.single;
      expect(text, contains('gve'));
      expect(text, isNot(contains(gveSecret)));
      expect(text.toLowerCase(), isNot(contains('password')));
      expect(
        find.text(r'Configuration exported to C:\Exports\config.json.'),
        findsOneWidget,
      );
    });

    testWidgets('import shows a preview and applies it', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final json =
          jsonDecode(h.app.configState.exportJson()) as Map<String, Object?>;
      final edited = AppConfig.fromJson(json).copyWith(
        settings: h.app.configState.config.settings.copyWith(
          detection: const DetectionSettings(minNewOffline: 9),
        ),
      );
      h.files.openAnswer = jsonEncode(edited.toJson());

      await tapVisible(
        tester,
        find.widgetWithText(OutlinedButton, 'Import configuration'),
      );
      expect(find.text('Import configuration?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await settle(tester);
      expect(h.app.configState.config.settings.detection.minNewOffline, 9);
      expect(find.textContaining('Configuration imported.'), findsOneWidget);
    });

    testWidgets('a file that is not a configuration is not imported', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      h.files.openAnswer = 'not json';
      await tapVisible(
        tester,
        find.widgetWithText(OutlinedButton, 'Import configuration'),
      );
      expect(find.text('Cannot import'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Import'), findsNothing);
      await tester.tap(find.text('Close'));
      await settle(tester);
      expect(h.app.configState.config.sources, hasLength(1));
    });

    testWidgets('deleting all local data needs DELETE typed', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final open = find.widgetWithText(FilledButton, 'Delete all local data');
      final confirm = find.descendant(
        of: find.byType(DeleteAllDialog),
        matching: find.widgetWithText(FilledButton, 'Delete all local data'),
      );
      bool enabled() => tester.widget<FilledButton>(confirm).enabled;

      // Escape closes the dialog without deleting.
      await tapVisible(tester, open);
      expect(find.byType(DeleteAllDialog), findsOneWidget);
      expect(find.textContaining('The database key.'), findsOneWidget);
      expect(
        find.textContaining('Every saved source password, key and token.'),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(DeleteAllDialog), findsNothing);
      expect(await h.app.secrets.contains(SecretKeys.source('gve')), isTrue);

      await tapVisible(tester, open);
      // The confirmation field has focus.
      final field = find.descendant(
        of: find.byType(DeleteAllDialog),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(enabled(), isFalse);
      await tester.enterText(field, 'delete');
      await settle(tester);
      expect(enabled(), isFalse);
      await tester.enterText(field, 'DELETE');
      await settle(tester);
      expect(enabled(), isTrue);
      await tester.tap(confirm);
      await settle(tester);

      expect(await h.app.secrets.contains(SecretKeys.source('gve')), isFalse);
      expect(find.text('Local data deleted'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(DeletedDialog),
          matching: find.text('Quit the app'),
        ),
      );
      await settle(tester);
      expect(h.desktop.quitCalled, isTrue);
    });
  });

  group('desktop and about', () {
    testWidgets('desktop switches apply at once', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      expect(h.app.desktopState.notificationsEnabled, isTrue);
      await tapVisible(tester, find.text('Desktop notifications'));
      expect(h.app.desktopState.notificationsEnabled, isFalse);
      await tapVisible(tester, find.text('Start with Windows'));
      expect(h.app.desktopState.launchAtLogin, isTrue);
      await tapVisible(
        tester,
        find.text('Keep running in the tray when closed'),
      );
      expect(h.app.desktopState.closeToTray, isFalse);
    });

    testWidgets('about shows version, license and network use', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      expect(find.text(adrVersion), findsOneWidget);
      expect(find.text('MIT License'), findsOneWidget);
      expect(find.textContaining('sends no telemetry'), findsOneWidget);
      await tapVisible(tester, find.text('View open-source licenses'));
      expect(find.byType(LicensePage), findsOneWidget);
    });
  });

  group('keyboard', () {
    /// Puts keyboard focus on the button labelled [text].
    Future<void> focusButton(WidgetTester tester, String text) async {
      final label = find.descendant(
        of: find.widgetWithText(TextButton, text),
        matching: find.text(text),
      );
      await tester.ensureVisible(label);
      await tester.pump();
      Focus.of(tester.element(label)).requestFocus();
      await tester.pump();
    }

    FocusNode focused() => FocusManager.instance.primaryFocus!;

    testWidgets('jump links move focus to their section', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await focusButton(tester, 'Data and privacy');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      // The next Tab lands on the first control of that section.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle(tester);
      final field = tester.widget<TextField>(settingsField('Closed incidents'));
      expect(focused(), field.focusNode);
    });

    testWidgets('Tab follows the page in order and Shift+Tab walks back', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await focusButton(tester, 'Data sources');
      final seen = <FocusNode>[focused()];
      for (var i = 0; i < 60; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        seen.add(focused());
      }
      expect(seen.toSet(), hasLength(seen.length), reason: 'no node twice');
      // Every link, then the first section, then the next sections.
      final priority = tester
          .widget<TextField>(settingsField('In session: minutes left for P1'))
          .focusNode!;
      final detection = tester
          .widget<TextField>(settingsField('Devices going offline (N)'))
          .focusNode!;
      expect(
        seen.indexOf(priority),
        greaterThan(SettingsSectionId.values.length),
      );
      expect(seen.indexOf(detection), greaterThan(seen.indexOf(priority)));
      for (var i = seen.length - 2; i >= 0; i--) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
        await tester.pump();
        expect(focused(), seen[i], reason: 'step $i');
      }
    });
  });
}
