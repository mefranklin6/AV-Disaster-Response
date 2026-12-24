import 'package:av_disaster_response/ui/screens/settings/data_section.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_form.dart';

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_harness.dart';

/// The debug label of the node with keyboard focus.
String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

/// The announcements made since the last call.
List<String> spoken(WidgetTester tester) =>
    tester.takeAnnouncements().map((a) => a.message).toList();

void main() {
  group('saving with problems', () {
    testWidgets('a failed save is spoken and focuses the first problem', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      const n = 'Devices going offline (N)';
      await typeInto(tester, settingsField(n), '0');
      spoken(tester);

      await tapVisible(tester, saveButton('Incident detection'));
      expect(
        spoken(tester),
        contains('Incident detection not saved. 1 problem to fix.'),
      );
      final field = tester.widget<TextField>(settingsField(n));
      expect(FocusManager.instance.primaryFocus, field.focusNode);
    });

    testWidgets('a bad expression in a closed editor opens it on save', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Edit and test').first);
      await typeInto(tester, settingsField('Regular expression'), '([A-Z]+');
      await tapVisible(tester, find.text('Close editor'));
      expect(
        find.widgetWithText(SettingsTextField, 'Regular expression'),
        findsNothing,
      );

      await tapVisible(tester, saveButton('Room matching'));
      final regex = settingsField('Regular expression');
      expect(regex, findsOneWidget, reason: 'the editor opened again');
      expect(
        FocusManager.instance.primaryFocus,
        tester.widget<TextField>(regex).focusNode,
      );
    });

    testWidgets('a walking time without buildings focuses Building A', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.text('Add walking time'));
      await tapVisible(tester, saveButton('Travel and dispatch'));
      expect(
        focusedLabel(),
        matches(RegExp(r'^travel\.pairOverrides\.\d+\.from$')),
      );
    });
  });

  group('focus stays in the page', () {
    testWidgets('removing a device type row focuses Add device type', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final remove = find.descendant(
        of: find.bySemanticsLabel('Remove device type row 1'),
        matching: find.byIcon(Icons.delete_outline),
      );
      await tester.ensureVisible(remove);
      await tester.pump();
      Focus.of(tester.element(remove)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(focusedLabel(), 'Add device type');
    });

    testWidgets('moving a pattern to the top keeps focus on its buttons', (
      tester,
    ) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      final up = find.text('Move up').at(1);
      await tester.ensureVisible(up);
      await tester.pump();
      Focus.of(tester.element(up)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(focusedLabel(), 'down', reason: 'Move up is now off');
      expect(spoken(tester), contains('Pattern moved to position 1.'));
    });

    testWidgets('removing a source focuses Open setup wizard', (tester) async {
      final h = await SettingsHarness.create();
      await h.pump(tester);
      await tapVisible(tester, find.bySemanticsLabel('Remove GVE (test)'));
      await tester.tap(find.text('Remove source'));
      await settle(tester);
      expect(h.app.configState.config.sources, isEmpty);
      expect(focusedLabel(), 'Open setup wizard');
      expect(spoken(tester), contains('GVE (test) removed.'));
    });
  });

  testWidgets('result messages are spoken once, not as live regions', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await SettingsHarness.create();
    await h.pump(tester);
    await typeInto(tester, settingsField('Closed incidents'), '400');
    await tapVisible(tester, saveButton('Data and privacy'));
    expect(find.text('Saved.'), findsOneWidget);
    expect(
      spoken(tester).where((m) => m == 'Data and privacy saved.'),
      hasLength(1),
    );
    final node = tester.getSemantics(
      find.ancestor(
        of: find.text('Saved.'),
        matching: find.byType(SettingsMessage),
      ),
    );
    expect(node, isSemantics(isLiveRegion: false));
    semantics.dispose();
  });

  testWidgets('an unreadable file is reported and the buttons work again', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    h.files.openError = const FileSystemException('locked');
    await h.pump(tester);
    final import = find.widgetWithText(OutlinedButton, 'Import configuration');
    await tapVisible(tester, import);
    expect(find.text('Problem: The file could not be read.'), findsOneWidget);
    expect(spoken(tester), contains('The file could not be read.'));
    expect(tester.widget<OutlinedButton>(import).enabled, isTrue);
  });

  testWidgets('after deleting all local data only Quit is left', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Delete all local data'),
    );
    final field = find.descendant(
      of: find.byType(DeleteAllDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'DELETE');
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(DeleteAllDialog),
        matching: find.widgetWithText(FilledButton, 'Delete all local data'),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Close'));
    await settle(tester);

    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Export configuration'),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Delete all local data'),
          )
          .enabled,
      isFalse,
    );
    // The shell's panel covers the page and offers Quit.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Quit'));
    await settle(tester);
    expect(h.desktop.quitCalled, isTrue);
  });
}
