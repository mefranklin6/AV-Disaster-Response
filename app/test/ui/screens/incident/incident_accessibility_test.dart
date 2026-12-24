// The Incident screen at desktop widths, at 100% and 200% text, in every
// theme: no overflow (an overflow fails the test), readable contrast,
// labelled 48 x 48 targets, headings, and keyboard operation (WCAG 1.3.1,
// 1.3.2, 1.4.3, 1.4.4, 1.4.10, 2.1.1, 2.1.2, 2.4.3, 2.4.6, 2.5.8, 4.1.2).

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_logic.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'incident_harness.dart';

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

void expectOnlyIncidentAtLevel1(WidgetTester tester) {
  final level1 = tester
      .widgetList<Heading>(find.byType(Heading))
      .where((h) => h.level == 1)
      .map((h) => h.text)
      .toList();
  expect(level1, ['Incident']);
}

/// One level 1 heading, "Incident", at the top, and each of [level2] as a
/// level 2 heading further down, checking accessibility at each stop. The
/// page builds lazily, so it scrolls.
Future<void> walkSections(WidgetTester tester, List<String> level2) async {
  final scrollable = pageScrollable();
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await settle(tester);
  final h1 = find.widgetWithText(Heading, 'Incident');
  expect(h1, findsOneWidget);
  expect(tester.widget<Heading>(h1).level, 1);
  expectHeadingSemantics(tester, tester.widget<Heading>(h1));
  expectOnlyIncidentAtLevel1(tester);
  await expectAccessible(tester);
  for (final title in level2) {
    final finder = find.byWidgetPredicate(
      (w) => w is Heading && w.text == title && w.level == 2,
    );
    await reveal(tester, finder);
    await settle(tester);
    expect(finder, findsOneWidget, reason: title);
    expectHeadingSemantics(tester, tester.widget<Heading>(finder));
    await expectAccessible(tester);
  }
  // The end of the page.
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.maxScrollExtent);
  await settle(tester);
  await expectAccessible(tester);
}

const List<String> openSections = [
  'Incident status',
  'Technicians',
  'Plan board',
  'Run sheets',
  'Messages',
  'Timeline',
];

/// The route index of the plan board room button that has focus, or
/// `null` when focus is elsewhere.
int? focusedRoute(Map<String, int> routeOfLabel) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  int? found;
  void visit(Element e) {
    final w = e.widget;
    if (w is Text) {
      final label = w.semanticsLabel;
      if (label != null) {
        final room = label.split(', ').last;
        if (routeOfLabel.containsKey(room)) found = routeOfLabel[room];
      }
    }
    if (found == null) e.visitChildElements(visit);
  }

  (ctx as Element).visitChildElements(visit);
  return found;
}

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testWidgets('no incident, with a suggestion: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await pumpIncident(
            tester,
            size: size,
            textScale: scale,
            theme: theme,
            offline: const {},
          );
          for (final id in ['s101', 's102', 's103', 's104', 's105', 'l101']) {
            h.gve.states[id] = ObservedState.offline;
          }
          await waitForSuggestion(tester, h);
          expect(h.app.incident.suggestion, isNotNull);
          const level2 = ['Suggested incident', 'Declare an incident'];
          await walkSections(tester, level2);
          await h.close(tester);
          semantics.dispose();
        });

        testWidgets('open incident with a plan: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await pumpIncident(
            tester,
            size: size,
            textScale: scale,
            theme: theme,
          );
          await tapIn(tester, find.text('Declare incident'));
          await setTechnicians(tester, 3);
          await tapIn(tester, button('Plan'));
          await tapIn(tester, button('Done'));
          expect(find.text('Plan is out of date - Replan'), findsOneWidget);
          await tapIn(tester, button('Why this order'));
          await walkSections(tester, openSections);

          // The dialogs.
          await tapIn(tester, button('Blocked'));
          expect(find.byType(Dialog), findsOneWidget);
          await expectAccessible(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          await tapIn(tester, button('Reassign'));
          expect(find.byType(Dialog), findsOneWidget);
          await expectAccessible(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          await tapIn(tester, button('Close incident'));
          expect(find.byType(Dialog), findsOneWidget);
          await expectAccessible(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          expect(find.byType(Dialog), findsNothing);

          // Paused.
          h.app.status.pause();
          await settle(tester);
          tester.state<ScrollableState>(pageScrollable()).position.jumpTo(0);
          await settle(tester);
          await expectAccessible(tester);
          await h.close(tester);
          semantics.dispose();
        });
      }
    }
  }

  testWidgets('keyboard: declare, count, plan and the board in order', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;

    // Choose the kind and declare without the mouse. The kinds are one
    // radio group: Tab reaches the chosen one, arrows move the choice.
    final notSure = find.ancestor(
      of: find.text('Not sure'),
      matching: find.byType(RadioListTile<IncidentKind>),
    );
    await tabTo(tester, notSure, limit: 200);
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    final declare = button('Declare incident');
    await tabTo(tester, declare);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(state.hasOpenIncident, isTrue);
    expect(state.current!.kind, IncidentKind.power);

    // The count field takes Up and Down.
    final count = find.widgetWithText(TextField, 'Technicians on duty');
    await tabTo(tester, count, limit: 200);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await settle(tester);
    }
    expect(state.current!.technicians, hasLength(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(state.current!.technicians, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);

    final plan = button('Plan');
    await tabTo(tester, plan, limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(state.plans, isNotNull);

    // Tab through the board: technician by technician.
    final config = h.app.configState.config;
    final names = PlaceNames(config);
    final routeOfLabel = <String, int>{
      for (final (i, r) in state.plans!.current.routes.indexed)
        for (final room in r.rooms) names.room(room.roomId): i,
    };
    final seen = <int>[];
    final first = button('Replan');
    await tabTo(tester, first, limit: 200);
    for (var i = 0; i < 120; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final route = focusedRoute(routeOfLabel);
      if (route != null && (seen.isEmpty || seen.last != route)) {
        seen.add(route);
      }
      if (hasFocus(tester, button('Copy all run sheets'))) break;
    }
    final routesWithRooms = [
      for (final (i, r) in state.plans!.current.routes.indexed)
        if (r.rooms.isNotEmpty) i,
    ];
    expect(seen, routesWithRooms);

    // Mark a room done from the keyboard; focus stays on the page.
    final done = button('Done').first;
    await tabTo(tester, done, limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(
      state.current!.roomWork.values.where(
        (w) => w.state == RoomWorkState.done,
      ),
      hasLength(1),
    );
    expect(find.text('Plan is out of date - Replan'), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('keyboard: no trap, Tab comes back round', (tester) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));
    tester.state<ScrollableState>(pageScrollable()).position.jumpTo(0);
    await settle(tester);
    final target = button('Mark recovering');
    await tabTo(tester, target, limit: 400);
    // Keep tabbing through the whole page and the shell back to it.
    await tabTo(tester, target, limit: 400);
    await h.close(tester);
  });

  testWidgets('keyboard: dialogs focus their first field and close on Escape', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));

    await tapIn(tester, button('Blocked'));
    final note = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(hasFocus(tester, note), isTrue);
    expect(find.textContaining('Do not enter names'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(
      state.current!.roomWork.values.where(
        (w) => w.state == RoomWorkState.blocked,
      ),
      isEmpty,
    );

    await tapIn(tester, button('Reassign'));
    final radio = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(RadioListTile<String>),
    );
    expect(hasFocus(tester, radio.first), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    await h.close(tester);
  });

  testWidgets('screen readers read the board technician by technician', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // A tall window, so the whole board is in the semantics tree.
    final h = await pumpIncident(tester, size: const Size(1280, 4000));
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 3);
    await tapIn(tester, button('Plan'));
    tester.state<ScrollableState>(pageScrollable()).position.jumpTo(0);
    await settle(tester);

    final names = PlaceNames(h.app.configState.config);
    final routeOfLabel = <String, int>{
      for (final (i, r) in orderedRoutes(state.plans!.current.routes).indexed)
        for (final room in r.rooms) names.room(room.roomId): i,
    };
    final order = <int>[];
    void walk(SemanticsNode node) {
      final label = node.label;
      if (label.startsWith('Done, ')) {
        final route = routeOfLabel[label.substring(6)];
        if (route != null) order.add(route);
      }
      for (final child in node.debugListChildrenInOrder(
        DebugSemanticsDumpOrder.traversalOrder,
      )) {
        walk(child);
      }
    }

    walk(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    expect(order, hasLength(routeOfLabel.length));
    final sorted = [...order]..sort();
    expect(order, sorted, reason: 'technician by technician');
    await h.close(tester);
    semantics.dispose();
  });
}
