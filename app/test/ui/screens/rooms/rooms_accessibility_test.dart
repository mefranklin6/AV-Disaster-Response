// Rooms & devices at 800 and 1,280 px, 100% and 200% text, in every theme:
// no overflow (an overflow fails the test), readable contrast, labelled
// 48 x 48 targets, one level 1 heading and level 2 section headings, and
// keyboard operation (WCAG 1.3.1, 1.4.3, 1.4.4, 1.4.10, 2.1.1, 2.1.2,
// 2.4.3, 2.4.6, 2.5.8, 4.1.2).

import 'package:av_disaster_response/ui/screens/rooms/devices_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_tab.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rooms_harness.dart';

/// The headings on screen, as "level text".
Set<String> headings(WidgetTester tester) => {
  for (final h in tester.widgetList<Heading>(find.byType(Heading)))
    '${h.level} ${h.text}',
};

/// Checks every scrollable pane of the page from top to bottom, because
/// lists build lazily, and returns the headings seen.
Future<Set<String>> checkWholePage(WidgetTester tester) async {
  final seen = <String>{...headings(tester)};
  await expectAccessible(tester);
  final lists = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  final count = lists.evaluate().length;
  for (var i = 0; i < count; i++) {
    final position = tester.state<ScrollableState>(lists.at(i)).position;
    if (position.maxScrollExtent <= 0) continue;
    while (position.pixels < position.maxScrollExtent) {
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.8).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
      await settle(tester);
      await expectAccessible(tester);
      seen.addAll(headings(tester));
    }
    position.jumpTo(0);
    await settle(tester);
  }
  return seen;
}

/// The text of the focused control: the text inside it or, for a text
/// field, its label.
String focusedText(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return '';
  List<String> textsIn(Element root) {
    final texts = <String>[];
    void visit(Element e) {
      final w = e.widget;
      if (w is Text) texts.add(w.data ?? w.textSpan?.toPlainText() ?? '');
      if (w is InputDecorator) texts.add(w.decoration.labelText ?? '');
      e.visitChildren(visit);
    }

    visit(root);
    return [
      for (final t in texts)
        if (t.trim().isNotEmpty) t,
    ];
  }

  Element? e = context as Element;
  for (var depth = 0; e != null && depth < 40; depth++) {
    final texts = textsIn(e);
    if (texts.isNotEmpty) return texts.join(' ');
    Element? parent;
    e.visitAncestorElements((a) {
      parent = a;
      return false;
    });
    e = parent;
  }
  return '';
}

/// Presses Tab until [matches] holds for the focused control's text or
/// focus node label. Returns the number of presses.
Future<int> tabTo(
  WidgetTester tester,
  bool Function(String text) matches, {
  int max = 120,
}) async {
  final seen = <String>[];
  for (var i = 0; i < max; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final text = focusedText(tester);
    final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
    seen.add(text.isEmpty ? label : text);
    if (matches(text) || matches(label)) return i + 1;
  }
  fail('Tab never reached the control. Focus went to: ${seen.join(' | ')}');
}

/// Opens a row of the visible table, scrolling it into view first.
Future<void> openRow(WidgetTester tester, Type master, String label) async {
  final row = find.descendant(
    of: find.byType(master),
    matching: find.widgetWithText(RowOpenButton, label),
  );
  await reveal(tester, row, inside: master);
  tester.widget<RowOpenButton>(row).onPressed();
  await settle(tester);
}

/// Presses the button with [label] inside the widget of type [inside].
Future<void> pressIn(WidgetTester tester, Type inside, String label) async {
  final f = find.descendant(
    of: find.byType(inside),
    matching: find.text(label),
  );
  await reveal(tester, f, inside: inside);
  await tester.tap(f.first);
  await settle(tester);
}

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testRooms('every tab and detail: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpRooms(tester, size: size, textScale: scale, theme: theme);
          // Rooms list.
          var seen = await checkWholePage(tester);
          expect(seen.where((h) => h.startsWith('1 ')), {'1 Rooms & devices'});
          expect(seen, contains('2 Rooms'));

          // Room detail (the PDU note, schedule and settings).
          await openRow(tester, RoomsMaster, 'SCI 101');
          seen = await checkWholePage(tester);
          expect(seen, containsAll(['2 SCI 101', "3 Today's schedule"]));

          // Devices list and a device detail.
          await openTab(tester, 'Devices');
          seen = await checkWholePage(tester);
          expect(seen, contains('2 Devices'));
          await openRow(tester, DevicesMaster, 'SCI 101 Projector');
          seen = await checkWholePage(tester);
          expect(seen, contains('2 SCI 101 Projector'));
          expect(seen, contains('4 GVE (test)'));

          // Review queue with a selection, so every bulk button is on.
          await openTab(tester, 'Review queue');
          final selectAll = find.textContaining('Select all');
          await revealInQueue(tester, selectAll);
          await tester.tap(selectAll);
          await settle(tester);
          seen = await checkWholePage(tester);
          expect(seen, contains('2 Review queue'));
          expect(seen.where((h) => h.startsWith('1 ')), {'1 Rooms & devices'});
          semantics.dispose();
        });
      }
    }
  }

  testRooms('the edit dialog and room picker at 200% text, 800 px', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpRooms(tester, size: const Size(800, 600), textScale: 2);
    await openRow(tester, RoomsMaster, 'SCI 101');
    await pressIn(tester, RoomDetail, 'Edit room');
    expect(find.byType(EditRoomDialog), findsOneWidget);
    await checkWholePage(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    await openTab(tester, 'Devices');
    await openRow(tester, DevicesMaster, 'Annex Display');
    await pressIn(tester, DeviceDetail, 'Assign room');
    await checkWholePage(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    semantics.dispose();
  });

  testRooms('keyboard: tabs, filters, rows and detail actions', (tester) async {
    await pumpRooms(tester);
    // The tabs are reached with Tab and chosen with Enter.
    await tabTo(tester, (t) => t.startsWith('Devices ('));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(DevicesMaster), findsOneWidget);

    await tabTo(tester, (t) => t.startsWith('Review queue ('));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(ReviewQueue), findsOneWidget);

    await tabTo(tester, (t) => t.startsWith('Rooms ('));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(RoomsMaster), findsOneWidget);

    // Then the search field, the filters and a row's open button.
    // From the Rooms tab: the other two tabs, then the search field, so
    // focus never jumps between the tabs and the list.
    expect(await tabTo(tester, (t) => t.contains('Search rooms')), 3);
    await tabTo(tester, (t) => t.contains('All buildings'));
    await tabTo(tester, (t) => t == 'room lib-102');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(RoomDetail), findsOneWidget);

    // On into the detail: Edit room opens the dialog, Escape closes it.
    await tabTo(tester, (t) => t.contains('Edit room'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(EditRoomDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(EditRoomDialog), findsNothing);

    // Sorting from the keyboard: a column header is a button.
    await tabTo(tester, (t) => t.contains('Priority'), max: 200);
    // A full cycle visits the page's tabs, list and detail in order, then
    // leaves the page: no trap.
    final order = <String>[];
    for (var i = 0; i < 80; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      order.add(focusedText(tester));
    }
    final firstRow = order.indexOf('LIB 101');
    final edit = order.indexOf('Edit room');
    final devicesTab = order.indexWhere((t) => t.startsWith('Devices ('));
    expect(firstRow, greaterThanOrEqualTo(0), reason: order.join(' | '));
    expect(edit, greaterThan(firstRow), reason: order.join(' | '));
    expect(
      order.indexWhere((t) => t.startsWith('Devices (')),
      isNot(inExclusiveRange(firstRow, edit)),
      reason: order.join(' | '),
    );
    expect(devicesTab, greaterThanOrEqualTo(0), reason: order.join(' | '));
  });
}
