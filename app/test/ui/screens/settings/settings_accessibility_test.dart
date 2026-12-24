import 'package:av_disaster_response/ui/screens/settings/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_harness.dart';

/// Shows [id] with its jump link, as a keyboard user would.
Future<void> jumpTo(WidgetTester tester, SettingsSectionId id) async {
  final link = find.widgetWithText(TextButton, id.title);
  await tester.ensureVisible(link);
  await tester.pump();
  await tester.tap(link);
  await settle(tester);
}

void main() {
  for (final size in desktopSizes) {
    for (final scale in textScales) {
      for (final theme in themeVariants) {
        final name =
            '${size.width.toInt()} px, ${(scale * 100).round()}% text, '
            '${theme.name}';
        testWidgets('Settings is accessible at $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await SettingsHarness.create();
          await h.pump(tester, size: size, textScale: scale, theme: theme);
          expect(tester.takeException(), isNull, reason: 'no overflow');
          await expectAccessible(tester);

          // Every section, with a pattern editor and tester open.
          await tapVisible(tester, find.text('Edit and test').first);
          expect(tester.takeException(), isNull);
          for (final id in SettingsSectionId.values) {
            await jumpTo(tester, id);
            expect(tester.takeException(), isNull, reason: id.title);
            await expectAccessible(tester);
          }
          semantics.dispose();
        });
      }
    }
  }

  testWidgets('the delete dialog is accessible at 800 px and 200% text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await SettingsHarness.create();
    await h.pump(tester, size: const Size(800, 600), textScale: 2);
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Delete all local data'),
    );
    expect(tester.takeException(), isNull);
    await expectAccessible(tester);
    semantics.dispose();
  });

  testWidgets('a source being edited is accessible at 800 px', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await SettingsHarness.create();
    await h.pump(tester, size: const Size(800, 600), textScale: 2);
    await tapVisible(tester, find.bySemanticsLabel('Edit GVE (test)'));
    expect(tester.takeException(), isNull);
    await expectAccessible(tester);
    semantics.dispose();
  });
}
