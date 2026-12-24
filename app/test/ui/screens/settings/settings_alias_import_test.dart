// Importing building acronyms and aliases from CSV in Settings, Room
// matching: preview, Apply, Cancel, errors, focus, announcements and the
// accessibility matrix.
import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/settings/alias_import.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_files.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_form.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_harness.dart';

/// A file for the test campus (Science Hall `sci`/`SCI`, Library
/// `lib`/`LIB`): two buildings gain aliases, one row names a building that
/// is not set up, one alias already names another building.
const String aliasCsv =
    'Building,Acronym,Aliases,Contact\n'
    'Science Hall,SCI,Science; SCNC,Pat Example\n'
    'Library,LIB,Alder Library | Stacks,Pat Example\n'
    'Kestrel Business Building,KBB,Kestrel,Pat Example\n'
    'lib,,Science,Pat Example\n';

/// The announcements made since the last call.
List<String> spoken(WidgetTester tester) =>
    tester.takeAnnouncements().map((a) => a.message).toList();

/// The debug label of the node with keyboard focus.
String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

/// Answers "Open CSV" only when [gate] completes, like a dialog left open.
class GatedSettingsFiles extends FakeSettingsFiles {
  /// Completes with the file text, or `null` for Cancel.
  final Completer<String?> gate = Completer<String?>();

  @override
  Future<String?> openCsvText() {
    csvOpened++;
    return gate.future;
  }
}

final Finder importButton = find.widgetWithText(
  OutlinedButton,
  'Import aliases from CSV',
);

/// Picks [csv] with the import button.
Future<void> openPreview(
  WidgetTester tester,
  SettingsHarness h, [
  String csv = aliasCsv,
]) async {
  h.files.csvAnswer = csv;
  await tapVisible(tester, importButton);
}

void main() {
  testWidgets('the preview shows what is added, unmatched rows and problems', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    final before = h.app.configState.config;
    spoken(tester);

    await openPreview(tester, h);
    expect(h.files.csvOpened, 1);
    expect(find.text('Alias import preview'), findsOneWidget);
    expect(focusedLabel(), 'Alias import preview', reason: 'focus moves in');

    const summary =
        'Adds 4 aliases to 2 buildings. 1 row matches no building. '
        '1 problem skipped. 2 spellings are already known.';
    expect(find.text(summary), findsOneWidget);
    expect(spoken(tester), [
      'Alias import preview. $summary Select Apply to add them, or Cancel.',
    ]);

    // What is added to which building.
    expect(find.text('To add'), findsOneWidget);
    expect(find.text('Science, SCNC'), findsOneWidget);
    expect(find.text('Alder Library, Stacks'), findsOneWidget);
    // Rows that match nothing, with an icon and a word.
    expect(find.text('Rows that match no building'), findsOneWidget);
    expect(find.text('Kestrel Business Building'), findsOneWidget);
    expect(find.text('No match'), findsOneWidget);
    expect(find.byIcon(Icons.remove_circle_outline), findsWidgets);
    // Problems, with an icon and a word.
    expect(find.text('Skipped'), findsOneWidget);
    expect(find.byIcon(Icons.block), findsOneWidget);
    expect(
      find.text(
        '"Science" already names Science Hall; it was not added to Library.',
      ),
      findsOneWidget,
    );
    // The ignored column is named, its values never shown.
    expect(find.text('Columns not read: Contact.'), findsOneWidget);
    expect(find.textContaining('Pat Example'), findsNothing);

    // Nothing is saved until Apply.
    expect(h.app.configState.config, before);
  });

  testWidgets('Apply saves the buildings and is announced once', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    await openPreview(tester, h);
    spoken(tester);

    await tapVisible(tester, find.bySemanticsLabel('Apply alias import'));
    final buildings = h.app.configState.config.buildings;
    expect(buildings, hasLength(2), reason: 'no building is created');
    expect(buildings[0].aliases, ['Science', 'SCNC']);
    expect(buildings[0].acronym, 'SCI');
    expect(buildings[1].aliases, ['Alder Library', 'Stacks']);
    expect(buildings[1].entrance, const GeoPoint(45.0, -120.002));

    const done = 'Added 4 aliases to 2 buildings.';
    expect(spoken(tester), [done]);
    expect(find.text('Alias import preview'), findsNothing);
    expect(find.text(done), findsOneWidget);
    expect(focusedLabel(), 'Import aliases from CSV', reason: 'focus returns');

    // The saved aliases are in use: importing the same file adds nothing.
    await openPreview(tester, h);
    expect(find.bySemanticsLabel('Apply alias import'), findsNothing);
    expect(find.textContaining('Nothing to add.'), findsOneWidget);
  });

  testWidgets('Cancel changes nothing', (tester) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    final before = h.app.configState.config;
    await openPreview(tester, h);
    spoken(tester);

    await tapVisible(tester, find.bySemanticsLabel('Cancel alias import'));
    expect(h.app.configState.config, before);
    expect(find.text('Alias import preview'), findsNothing);
    expect(spoken(tester), ['Alias import cancelled. Nothing was changed.']);
    expect(focusedLabel(), 'Import aliases from CSV');
  });

  testWidgets('applying keeps an unsaved Room matching draft', (tester) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    final toggle = find.bySemanticsLabel(RegExp('^Use this pattern: '));
    await tapVisible(tester, toggle.first);
    expect(find.text('Unsaved changes'), findsOneWidget);

    await openPreview(tester, h);
    await tapVisible(tester, find.bySemanticsLabel('Apply alias import'));
    expect(h.app.configState.config.buildings[0].aliases, isNotEmpty);
    expect(find.text('Unsaved changes'), findsOneWidget);
  });

  testWidgets('a file that cannot be imported offers only Close', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    final before = h.app.configState.config;
    spoken(tester);
    await openPreview(tester, h, 'Building,Notes\nsci,something\n');

    const error =
        'The file cannot be imported. No column holds acronyms or aliases. '
        'Add a header with an Acronym or Aliases column.';
    expect(find.text('Problem: $error'), findsOneWidget);
    expect(spoken(tester), [error]);
    expect(find.bySemanticsLabel('Apply alias import'), findsNothing);
    await tapVisible(
      tester,
      find.bySemanticsLabel('Close alias import preview'),
    );
    expect(find.text('Alias import preview'), findsNothing);
    expect(h.app.configState.config, before);
  });

  testWidgets('cancelling the file dialog does nothing', (tester) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    spoken(tester);
    h.files.csvAnswer = null;
    await tapVisible(tester, importButton);
    expect(h.files.csvOpened, 1);
    expect(find.text('Alias import preview'), findsNothing);
    expect(spoken(tester), isEmpty);
    expect(tester.widget<OutlinedButton>(importButton).enabled, isTrue);
  });

  testWidgets('cancelling the file dialog from the keyboard keeps focus', (
    tester,
  ) async {
    final files = GatedSettingsFiles();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AliasCsvImport(
            config: AppConfig(
              buildings: [Building(id: 'qry', name: 'Quarry Hall')],
            ),
            files: files,
          ),
        ),
      ),
    );
    Focus.of(
      tester.element(
        find.descendant(
          of: importButton,
          matching: find.text('Import aliases from CSV'),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    expect(focusedLabel(), 'Import aliases from CSV');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(files.csvOpened, 1);
    expect(
      tester.widget<OutlinedButton>(importButton).enabled,
      isFalse,
      reason: 'turned off while the dialog is open',
    );

    files.gate.complete(null);
    await settle(tester);
    expect(tester.widget<OutlinedButton>(importButton).enabled, isTrue);
    expect(focusedLabel(), 'Import aliases from CSV', reason: 'focus returns');
    expect(spoken(tester), isEmpty);
  });

  testWidgets('files that cannot be read are reported and spoken', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    spoken(tester);

    h.files.csvError = const SettingsFileTooLarge();
    await tapVisible(tester, importButton);
    const tooLarge = 'The file is too large. Use a file of at most 4 MB.';
    expect(find.text('Problem: $tooLarge'), findsOneWidget);
    expect(spoken(tester), [tooLarge]);

    h.files.csvError = const FileSystemException('locked', r'C:\x.csv');
    await tapVisible(tester, importButton);
    expect(find.text('Problem: The file could not be read.'), findsOneWidget);
    expect(find.textContaining('locked'), findsNothing);
    expect(spoken(tester), ['The file could not be read.']);
  });

  testWidgets('without buildings the import is turned off', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AliasCsvImport(config: AppConfig(), files: FakeSettingsFiles()),
        ),
      ),
    );
    final button = find.widgetWithText(
      OutlinedButton,
      'Import aliases from CSV',
    );
    expect(tester.widget<OutlinedButton>(button).enabled, isFalse);
    expect(
      find.text('Add buildings in setup to import aliases.'),
      findsOneWidget,
    );
  });

  test('CSV bytes are read as UTF-8, else as Windows-1252', () {
    expect(decodeCsvBytes([0x43, 0x61, 0x66, 0xC3, 0xA9]), 'Caf\u00e9');
    expect(decodeCsvBytes([0x43, 0x61, 0x66, 0xE9]), 'Caf\u00e9');
    // Curly apostrophe, en dash and euro sign from the Windows code page.
    expect(
      decodeCsvBytes([0x4F, 0x92, 0x4B, 0x20, 0x96, 0x20, 0x80]),
      'O\u2019K \u2013 \u20ac',
    );
    // A byte Windows-1252 leaves undefined keeps its Latin-1 value.
    expect(decodeCsvBytes([0x41, 0x81]), 'A\u0081');
  });

  test('CSV bytes with a UTF-16 byte order mark are read as UTF-16', () {
    // Excel's "Unicode Text": UTF-16 little-endian, tab-separated.
    final le = [0xFF, 0xFE];
    for (final unit
        in 'Bldg\tAKA\nqry\tCaf\u00e9\u2019s \u{1F3DB}\n'.codeUnits) {
      le.addAll([unit & 0xFF, unit >> 8]);
    }
    expect(decodeCsvBytes(le), 'Bldg\tAKA\nqry\tCaf\u00e9\u2019s \u{1F3DB}\n');
    expect(
      decodeCsvBytes([0xFE, 0xFF, 0x00, 0x41, 0x00, 0xE9, 0x00]),
      'A\u00e9',
    );

    final preview = BuildingAliasCsv.preview(
      decodeCsvBytes(le),
      buildings: [Building(id: 'qry', name: 'Quarry Hall')],
    );
    expect(preview.error, isNull);
    expect(preview.changes.single.aliases, ['Caf\u00e9\u2019s \u{1F3DB}']);
  });

  test('issue words and icons', () {
    expect(aliasIssueSpec(AliasCsvIssueKind.problem).label, 'Skipped');
    expect(aliasIssueSpec(AliasCsvIssueKind.note).label, 'Note');
    expect(noBuildingSpec.label, 'No match');
  });

  group('accessibility', () {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        for (final theme in themeVariants) {
          final name =
              '${size.width.toInt()} px, ${(scale * 100).round()}% text, '
              '${theme.name}';
          testWidgets('the alias import preview is accessible at $name', (
            tester,
          ) async {
            final semantics = tester.ensureSemantics();
            final h = await SettingsHarness.create();
            await h.pump(tester, size: size, textScale: scale, theme: theme);
            await openPreview(tester, h);
            expect(tester.takeException(), isNull, reason: 'no overflow');
            // Mid-window, so no check samples a node half scrolled away.
            for (final label in ['Alias import preview', 'Apply']) {
              await Scrollable.ensureVisible(
                tester.element(find.text(label)),
                alignment: 0.5,
              );
              await settle(tester);
              await expectAccessible(tester);
            }
            semantics.dispose();
          });
        }
      }
    }

    testWidgets('the error preview is accessible at 800 px and 200% text', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final h = await SettingsHarness.create();
      await h.pump(tester, size: const Size(800, 600), textScale: 2);
      await openPreview(tester, h, 'Aliases\nQuarry\n');
      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsMessage), findsWidgets);
      await expectAccessible(tester);
      semantics.dispose();
    });

    testWidgets('the preview heading is a level 4 heading', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await openPreview(tester, h);
      final heading = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.headingLevel == 4 &&
            w.properties.header == true,
      );
      expect(
        find.descendant(
          of: heading,
          matching: find.text('Alias import preview'),
        ),
        findsOneWidget,
      );
    });
  });
}
