// Keyboard focus is never lost on the Incident screen: when the control
// the commander used goes away, focus moves to its section's heading, and
// pickers and room actions keep focus after a choice (WCAG 2.1.1, 2.4.3,
// 3.2.2). Also: room work records the technician, and smaller fixes found
// in review.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_header.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_logic.dart';
import 'package:av_disaster_response/ui/widgets/fact_row.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'incident_harness.dart';

/// Whether keyboard focus is on the section heading reading [text] (its
/// focus node sits inside that heading).
bool headingHasFocus(String text) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null || !ctx.mounted) return false;
  if (ctx.findAncestorWidgetOfExactType<Heading>()?.text == text) return true;
  var found = false;
  void visit(Element e) {
    final w = e.widget;
    if (w is Heading && w.text == text) found = true;
    if (!found) e.visitChildElements(visit);
  }

  (ctx as Element).visitChildElements(visit);
  return found;
}

/// Declares an incident, sets [techs] technicians and plans, by mouse.
Future<void> openWithPlan(WidgetTester tester, int techs) async {
  await tapIn(tester, find.text('Declare incident'));
  await setTechnicians(tester, techs);
  await tapIn(tester, button('Plan'));
}

void toTop(WidgetTester tester) =>
    tester.state<ScrollableState>(pageScrollable()).position.jumpTo(0);

void main() {
  testWidgets('declare from the keyboard: focus moves to the status heading', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpIncident(tester);
    await tabTo(tester, button('Declare incident'), limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(h.app.incident.hasOpenIncident, isTrue);
    expect(headingHasFocus('Incident status'), isTrue);
    // Screen readers follow: the heading's own node is focused.
    expect(
      tester.getSemantics(find.text('Incident status')),
      isSemantics(
        label: 'Incident status',
        isHeader: true,
        isFocusable: true,
        isFocused: true,
      ),
    );
    expect(
      tester
          .getSemantics(find.text('Incident status'))
          .getSemanticsData()
          .headingLevel,
      2,
    );
    // Tab carries on inside the header, not from the top of the window.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(hasFocus(tester, find.byType(IncidentHeader)), isTrue);
    await h.close(tester);
    semantics.dispose();
  });

  testWidgets('state changes from the keyboard keep focus in the header', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    toTop(tester);
    await settle(tester);
    await tabTo(tester, button('Mark recovering'), limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(state.current!.state, IncidentState.recovering);
    // Focus stays in the header (on the button in the same place, or on
    // the heading), never back in the navigation.
    expect(hasFocus(tester, find.byType(IncidentHeader)), isTrue);

    // Close, confirming in the dialog from the keyboard: focus moves to
    // the declare section that replaces the incident.
    await tabTo(tester, button('Close incident'), limit: 40);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    final confirm = find.descendant(
      of: find.byType(Dialog),
      matching: button('Close incident'),
    );
    await tabTo(tester, confirm, limit: 10);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(state.hasOpenIncident, isFalse);
    expect(headingHasFocus('Declare an incident'), isTrue);
    await h.close(tester);
  });

  testWidgets('the kind picker keeps focus after a keyboard choice', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    final picker = find.widgetWithText(
      DropdownButtonFormField<IncidentKind>,
      'Kind of incident',
    );
    toTop(tester);
    await settle(tester);
    await tabTo(tester, picker, limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(h.app.incident.current!.kind, IncidentKind.other);
    expect(hasFocus(tester, picker), isTrue);
    await h.close(tester);
  });

  testWidgets('the template picker keeps focus after a keyboard choice', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    final picker = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Template',
    );
    await reveal(tester, picker);
    await tester.tap(picker);
    await settle(tester);
    await tester.tap(find.text('Faculty notice').last);
    await settle(tester);
    // The mouse put focus on the picker; now the keyboard.
    expect(hasFocus(tester, picker), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    final leadership = MessageTemplate.defaults.firstWhere(
      (t) => t.name == 'Leadership update',
    );
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Message text'))
          .controller!
          .text,
      leadership.body,
    );
    expect(hasFocus(tester, picker), isTrue);
    await h.close(tester);
  });

  testWidgets('Done from the keyboard keeps focus and records the technician', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await openWithPlan(tester, 2);
    final route = orderedRoutes(state.plans!.current.routes)
        .firstWhere((r) => r.rooms.isNotEmpty);
    final roomId = route.rooms.first.roomId;

    final done = button('Done').first;
    await tabTo(tester, done, limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    final work = state.current!.roomWork[roomId]!;
    expect(work.state, RoomWorkState.done);
    expect(work.technicianId, route.technicianId);
    // The technician is now at that building, so a replan starts there.
    final tech = state.current!.technicians.firstWhere(
      (t) => t.id == route.technicianId,
    );
    expect(tech.currentBuildingId, isNotNull);

    // The button stays, has focus, and reads as selected.
    expect(hasFocus(tester, button('Done').first), isTrue);
    expect(
      tester.getSemantics(button('Done').first),
      isSemantics(isSelected: true),
    );
    // Pressing it again changes nothing.
    final entries = state.current!.timeline.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(state.current!.timeline, hasLength(entries));
    await h.close(tester);
    semantics.dispose();
  });

  testWidgets('Replan from the prompt moves focus to the board heading', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await openWithPlan(tester, 2);
    await tapIn(tester, button('Done'));
    final prompt = find.ancestor(
      of: find.text('Plan is out of date - Replan'),
      matching: find.byType(Column),
    );
    final replan = find.descendant(
      of: prompt.first,
      matching: button('Replan'),
    );
    toTop(tester);
    await settle(tester);
    await tabTo(tester, replan, limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Plan is out of date - Replan'), findsNothing);
    expect(headingHasFocus('Plan board'), isTrue);
    await h.close(tester);
  });

  testWidgets('removing a technician moves focus to the Technicians heading', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    toTop(tester);
    await settle(tester);
    await tabTo(tester, button('Remove Tech 2'), limit: 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(h.app.incident.current!.technicians, hasLength(1));
    expect(headingHasFocus('Technicians'), isTrue);
    await h.close(tester);
  });

  testWidgets('Blocked again edits the saved note', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await openWithPlan(tester, 1);
    final roomId = state.plans!.current.routes.single.rooms.first.roomId;
    await tapIn(tester, button('Blocked'));
    await tester.enterText(find.byType(TextField).last, 'Room locked');
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: button('Mark blocked'),
      ),
    );
    await settle(tester);
    expect(state.current!.roomWork[roomId]?.note, 'Room locked');

    await tapIn(tester, button('Blocked'));
    final field = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).controller!.text, 'Room locked');
    await tester.enterText(field, 'Room locked, key requested');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(state.current!.roomWork[roomId]?.note, 'Room locked, key requested');
    expect(state.current!.roomWork[roomId]?.state, RoomWorkState.blocked);
    await h.close(tester);
  });

  testWidgets('the opening time shows its date', (tester) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    final opened = tester
        .widgetList<FactRow>(find.byType(FactRow))
        .firstWhere((r) => r.label == 'Opened');
    expect(opened.value, 'Dec 23, 10:00');
    await h.close(tester);
  });

  testWidgets('One fewer at zero technicians does nothing', (tester) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await tapIn(tester, button('One fewer'));
    expect(find.textContaining('Enter a whole number'), findsNothing);
    expect(h.app.incident.current!.technicians, isEmpty);
    await h.close(tester);
  });

  testWidgets('each Available switch names its technician', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    final switches = find.byType(SwitchListTile);
    await reveal(tester, switches.first);
    expect(
      tester.getSemantics(switches.first).label,
      contains('Available, Tech 1'),
    );
    expect(
      tester.getSemantics(switches.last).label,
      contains('Available, Tech 2'),
    );
    await h.close(tester);
    semantics.dispose();
  });

  testWidgets('Why this order reads as collapsed or expanded', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpIncident(tester);
    await openWithPlan(tester, 1);
    final why = button('Why this order').first;
    await reveal(tester, why);
    expect(
      tester.getSemantics(why),
      isSemantics(
        label: 'Why this order, stop 1',
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );
    await tapIn(tester, why);
    expect(
      tester.getSemantics(why),
      isSemantics(hasExpandedState: true, isExpanded: true),
    );
    await h.close(tester);
    semantics.dispose();
  });
}
