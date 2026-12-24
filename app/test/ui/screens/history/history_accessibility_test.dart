// The History screen at desktop widths, at 100% and 200% text, in every
// theme: no overflow (an overflow fails the test), readable contrast,
// labelled 48 x 48 targets, headings, and keyboard operation (WCAG 1.3.1,
// 1.4.3, 1.4.4, 1.4.10, 2.1.1, 2.1.2, 2.4.3, 2.4.6, 2.5.8, 4.1.2).

import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'history_harness.dart';

const String oldOpened = '2 Mar 2026, 08:00';

/// Whether the focused control is [finder]'s widget, inside it (a button's
/// own focus node) or around it (a list tile's text).
///
/// A focus scope (such as a route's, when nothing in it has focus) or any
/// node with focusable children never counts: those sit around every
/// control, so they would make each check pass.
bool hasFocus(WidgetTester tester, Finder finder) {
  final node = FocusManager.instance.primaryFocus;
  final focused = node?.context;
  if (node == null || focused == null || node is FocusScopeNode) return false;
  final isLeaf = !node.descendants.any((d) => d.canRequestFocus);
  for (final element in finder.evaluate()) {
    if (element == focused) return true;
    var related = false;
    bool visit(Element ancestor, Element target) {
      if (ancestor == target) {
        related = true;
        return false;
      }
      return true;
    }

    // The focused control inside the target.
    focused.visitAncestorElements((a) => visit(a, element));
    // The target (a text) inside the focused control.
    if (!related && isLeaf) {
      element.visitAncestorElements((a) => visit(a, focused as Element));
    }
    if (related) return true;
  }
  return false;
}

/// Presses Tab until [target] has focus; fails after [limit] presses.
Future<int> tabTo(WidgetTester tester, Finder target, {int limit = 40}) async {
  for (var i = 1; i <= limit; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (hasFocus(tester, target)) return i;
  }
  fail('Tab never reached $target');
}

/// The page's vertical list (the tables' sideways scrollers come later).
Finder pageScrollable() => find
    .descendant(of: find.byType(ScreenBody), matching: find.byType(Scrollable))
    .first;

void expectHeadingSemantics(WidgetTester tester, Heading h) {
  final text = find.descendant(
    of: find.byWidget(h),
    matching: find.text(h.text),
  );
  final data = tester.getSemantics(text).getSemanticsData();
  expect(data.label, h.text, reason: h.text);
  expect(data.flagsCollection.isHeader, isTrue, reason: h.text);
  expect(data.headingLevel, h.level, reason: h.text);
}

void expectOnlyHistoryAtLevel1(WidgetTester tester) {
  final level1 = tester
      .widgetList<Heading>(find.byType(Heading))
      .where((h) => h.level == 1)
      .map((h) => h.text)
      .toSet();
  expect(level1.difference({'History'}), isEmpty);
}

/// One level 1 heading, "History", at the top, and each of [level2] as a
/// level 2 heading further down. The list builds lazily, so it scrolls.
Future<void> expectHeadings(WidgetTester tester, List<String> level2) async {
  final scrollable = pageScrollable();
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
  final h1 = find.widgetWithText(Heading, 'History');
  expect(h1, findsOneWidget);
  expect(tester.widget<Heading>(h1).level, 1);
  expectHeadingSemantics(tester, tester.widget<Heading>(h1));
  expectOnlyHistoryAtLevel1(tester);
  for (final title in level2) {
    final finder = find.widgetWithText(Heading, title);
    await tester.scrollUntilVisible(finder, 150, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(finder, findsOneWidget, reason: title);
    final heading = tester.widget<Heading>(finder);
    expect(heading.level, 2, reason: title);
    expectHeadingSemantics(tester, heading);
    expectOnlyHistoryAtLevel1(tester);
  }
}

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testWidgets('table, detail and export dialog: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await HistoryHarness.create();
          await h.pump(tester, size: size, textScale: scale, theme: theme);
          await expectHeadings(tester, ['Past incidents']);
          await expectAccessible(tester);

          final open = find.widgetWithText(TextButton, oldOpened);
          await tester.ensureVisible(open);
          await tester.pumpAndSettle();
          await tester.tap(open);
          await tester.pumpAndSettle();
          await expectHeadings(tester, [
            'Incident opened $oldOpened',
            'Room outcomes',
            'Final plan',
            'Timeline',
          ]);
          await expectAccessible(tester);
          // Scroll to the end so every section is laid out and checked.
          await tester.scrollUntilVisible(
            find.text('Incident closed.'),
            200,
            scrollable: pageScrollable(),
          );
          await tester.pumpAndSettle();
          await expectAccessible(tester);

          final export = find.widgetWithText(
            FilledButton,
            'Export after-action report',
          );
          await tester.ensureVisible(export);
          await tester.pumpAndSettle();
          await tester.tap(export);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          await expectAccessible(tester);
          semantics.dispose();
        });
      }
    }
  }

  testWidgets('keyboard: table to detail and back, no traps', (tester) async {
    final h = await HistoryHarness.create();
    await h.pump(tester);

    // Settings link, then the sortable headers, then the rows.
    await tabTo(tester, find.widgetWithText(TextButton, 'Open Settings'));
    final row = find.widgetWithText(TextButton, oldOpened);
    await tabTo(tester, row);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final back = find.widgetWithText(TextButton, 'Back to all incidents');
    expect(hasFocus(tester, back), isTrue, reason: 'focus moves to Back');

    await tabTo(
      tester,
      find.widgetWithText(FilledButton, 'Export after-action report'),
    );
    await tabTo(tester, find.widgetWithText(OutlinedButton, 'Delete incident'));

    // Keep tabbing: focus leaves the page and comes round to Back again.
    await tabTo(tester, back, limit: 80);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(hasFocus(tester, row), isTrue, reason: 'focus returns to the row');
  });

  testWidgets('keyboard: the export dialog starts on its first field', (
    tester,
  ) async {
    final h = await HistoryHarness.create();
    await h.pump(tester);
    final row = find.widgetWithText(TextButton, oldOpened);
    await tabTo(tester, row);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final export = find.widgetWithText(
      FilledButton,
      'Export after-action report',
    );
    await tabTo(tester, export);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      hasFocus(tester, find.text('Full report as Markdown (.md)')),
      isTrue,
    );
    // Tick "Include technician labels" from the keyboard.
    await tabTo(tester, find.text('Include technician labels'));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    // Escape closes it and focus returns to the Export button.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(hasFocus(tester, export), isTrue);
  });
}
