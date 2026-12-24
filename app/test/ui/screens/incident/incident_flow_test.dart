import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_logic.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'incident_harness.dart';

void main() {
  testWidgets('the page opens with the declare section', (tester) async {
    final h = await pumpIncident(tester);
    expect(find.widgetWithText(Heading, 'Incident'), findsOneWidget);
    expect(find.text('Declare an incident'), findsOneWidget);
    expect(find.text('6 devices in 6 rooms'), findsOneWidget);
    for (final kind in [
      'Power',
      'Network',
      'Firmware',
      'Data source',
      'Other',
      'Not sure',
    ]) {
      expect(onPage(find.text(kind)), findsOneWidget, reason: kind);
    }
    await tapIn(tester, find.text('Declare incident'));
    expect(h.app.incident.hasOpenIncident, isTrue);
    expect(find.text('Incident status'), findsOneWidget);
    expect(h.app.incident.current!.kind, IncidentKind.unspecified);
    expect(h.app.incident.current!.affectedDeviceIds, hasLength(6));
    await h.close(tester);
  });

  testWidgets('declare, plan for 3, done, replan, copy, message, close', (
    tester,
  ) async {
    final h = await pumpIncident(tester);

    // Declare a power incident.
    await tapIn(tester, onPage(find.text('Power')));
    await tapIn(tester, find.text('Declare incident'));
    final state = h.app.incident;
    expect(state.current!.kind, IncidentKind.power);
    expect(state.current!.state, IncidentState.active);
    expect(find.widgetWithText(StatusChip, 'Active'), findsOneWidget);
    expect(find.text('6 rooms'), findsWidgets);

    // Three technicians through the count field.
    await setTechnicians(tester, 3);
    expect(state.current!.technicians.map((t) => t.label), [
      'Tech 1',
      'Tech 2',
      'Tech 3',
    ]);
    expect(
      find.textContaining('Labels appear in run sheets and exports'),
      findsOneWidget,
    );

    // Plan.
    await tapIn(tester, button('Plan'));
    final plan = state.plans!.current;
    expect(plan.routes, hasLength(3));
    final planned = plan.routes.fold(0, (n, r) => n + r.rooms.length);
    expect(planned + plan.unassigned.length, 6);
    expect(find.text('Plan is out of date - Replan'), findsNothing);
    for (final label in ['Tech 1', 'Tech 2', 'Tech 3']) {
      expect(
        find.byWidgetPredicate(
          (w) => w is Heading && w.text == label && w.level == 3,
        ),
        findsNWidgets(2), // the technician card and the board column
        reason: label,
      );
    }
    expect(button('Replan'), findsOneWidget);

    // Mark the first planned room done.
    final first = orderedRoutes(plan.routes)
        .expand((r) => r.rooms)
        .map((r) => r.roomId)
        .first;
    await tapIn(tester, button('Done'));
    expect(state.current!.roomWork[first]?.state, RoomWorkState.done);
    expect(find.text('Plan is out of date - Replan'), findsOneWidget);
    expect(find.text('1 room marked done.'), findsOneWidget);
    // The plan itself is not rebuilt without the commander.
    expect(identical(state.plans!.current, plan), isTrue);

    // Replan from the prompt.
    final stalePrompt = find.ancestor(
      of: find.text('Plan is out of date - Replan'),
      matching: find.byType(Column),
    );
    await tapIn(
      tester,
      find.descendant(of: stalePrompt.first, matching: button('Replan')),
    );
    expect(identical(state.plans!.current, plan), isFalse);
    expect(find.text('Plan is out of date - Replan'), findsNothing);
    final replanned = state.plans!.current.routes.expand((r) => r.rooms);
    expect(replanned.map((r) => r.roomId), isNot(contains(first)));

    // Copy one run sheet and all of them.
    await tapIn(tester, button('Copy run sheet for Tech 1'));
    expect(h.clipboard, hasLength(1));
    expect(h.clipboard.single, state.runSheets['tech-1']);
    expect(h.clipboard.single, contains('Tech 1'));
    await tapIn(tester, button('Copy all run sheets'));
    expect(h.clipboard, hasLength(2));
    for (final label in ['Tech 1', 'Tech 2', 'Tech 3']) {
      expect(h.clipboard.last, contains(label));
    }
    for (final text in h.clipboard) {
      expectNoSecretsOrNames(text, techLabels: {'Tech 1', 'Tech 2', 'Tech 3'});
    }

    // Messages: the default template's preview, then copy it.
    await reveal(tester, find.text('Preview'));
    expect(find.text('Campus status update'), findsWidgets);
    final drafts = await tester.runAsync(state.drafts);
    final campus = drafts!.firstWhere((d) => d.template.id == 'campus-status');
    expect(find.text(campus.message.body), findsOneWidget);
    await tapIn(tester, button('Copy message'));
    expect(h.clipboard.last, campus.message.text);
    expectNoSecretsOrNames(h.clipboard.last, techLabels: const {});
    await settle(tester);
    expect(
      state.current!.timeline.where((e) => e.kind == TimelineKind.message),
      isNotEmpty,
    );

    // Close, with confirmation.
    await tapIn(tester, button('Close incident'));
    expect(find.text('Close the incident?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: button('Close incident'),
      ),
    );
    await settle(tester);
    expect(state.hasOpenIncident, isFalse);
    expect(state.history.first.state, IncidentState.closed);
    expect(find.text('Declare an incident'), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('cancelling the close dialog keeps the incident open', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await tapIn(tester, button('Close incident'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Close the incident?'), findsNothing);
    expect(h.app.incident.hasOpenIncident, isTrue);
    await h.close(tester);
  });

  group('transitions', () {
    testWidgets('an active incident offers Mark recovering and Close', (
      tester,
    ) async {
      final h = await pumpIncident(tester);
      await tapIn(tester, find.text('Declare incident'));
      expect(transitionButtons(), ['Mark recovering', 'Close incident']);

      await tapIn(tester, button('Mark recovering'));
      expect(h.app.incident.current!.state, IncidentState.recovering);
      expect(find.widgetWithText(StatusChip, 'Recovering'), findsOneWidget);
      expect(transitionButtons(), ['Mark active again', 'Close incident']);

      await tapIn(tester, button('Mark active again'));
      expect(h.app.incident.current!.state, IncidentState.active);
      await h.close(tester);
    });

    testWidgets('confirming a suggestion opens an Active incident', (
      tester,
    ) async {
      final h = await pumpIncident(tester, offline: const {});
      final state = h.app.incident;
      for (final id in ['s101', 's102', 's103', 's104', 's105', 'l101']) {
        h.gve.states[id] = ObservedState.offline;
      }
      await waitForSuggestion(tester, h);
      expect(state.suggestion, isNotNull);
      await reveal(tester, find.text('Suggested incident'));
      expect(
        find.textContaining('went offline in the last 10 minutes'),
        findsWidgets,
      );
      await tapIn(tester, button('Confirm as incident'));
      expect(state.current!.state, IncidentState.active);
      expect(find.widgetWithText(StatusChip, 'Active'), findsOneWidget);
      expect(transitionButtons(), ['Mark recovering', 'Close incident']);
      await h.close(tester);
    });

    testWidgets('a dismissed suggestion goes away', (tester) async {
      final h = await pumpIncident(tester, offline: const {});
      for (final id in ['s101', 's102', 's103', 's104', 's105', 'l101']) {
        h.gve.states[id] = ObservedState.offline;
      }
      await waitForSuggestion(tester, h);
      await tapIn(tester, button('Dismiss suggestion'));
      expect(h.app.incident.suggestion, isNull);
      expect(find.text('Suggested incident'), findsNothing);
      expect(h.app.incident.hasOpenIncident, isFalse);
      await h.close(tester);
    });

    test('allowed transitions follow the life cycle', () {
      expect(transitionLabelsFor(IncidentState.suspected), [
        'Confirm incident',
        'Close incident',
      ]);
      expect(transitionLabelsFor(IncidentState.active), [
        'Mark recovering',
        'Close incident',
      ]);
      expect(transitionLabelsFor(IncidentState.recovering), [
        'Mark active again',
        'Close incident',
      ]);
      expect(transitionLabelsFor(IncidentState.closed), isEmpty);
    });
  });

  testWidgets('blocked with a note, and reassign', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));
    final route = orderedRoutes(state.plans!.current.routes)
        .firstWhere((r) => r.rooms.isNotEmpty);
    final roomId = route.rooms.first.roomId;

    await tapIn(tester, button('Blocked'));
    expect(find.byType(Dialog), findsOneWidget);
    // The note field has focus.
    await tester.enterText(find.byType(TextField).last, 'Room locked');
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: button('Mark blocked'),
      ),
    );
    await settle(tester);
    expect(state.current!.roomWork[roomId]?.state, RoomWorkState.blocked);
    expect(state.current!.roomWork[roomId]?.note, 'Room locked');
    expect(find.text('Note: Room locked'), findsOneWidget);
    expect(find.text('Plan is out of date - Replan'), findsOneWidget);

    await tapIn(tester, button('Replan'));
    final next = orderedRoutes(state.plans!.current.routes)
        .firstWhere((r) => r.rooms.isNotEmpty);
    final other = state.current!.technicians
        .firstWhere((t) => t.id != next.technicianId)
        .id;
    final moving = next.rooms.first.roomId;
    await tapIn(tester, button('Reassign'));
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: button('Reassign')),
    );
    await settle(tester);
    expect(state.current!.roomWork[moving]?.technicianId, other);
    expect(find.text('Plan is out of date - Replan'), findsOneWidget);
    expect(find.text('1 room reassigned.'), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('why this order expands and collapses', (tester) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 1);
    await tapIn(tester, button('Plan'));
    final stop = h.app.incident.plans!.current.routes.single.stops.first;
    expect(stop.reasons, isNotEmpty);
    expect(find.text('- ${stop.reasons.first}'), findsNothing);
    await tapIn(tester, button('Why this order'));
    expect(find.text('- ${stop.reasons.first}'), findsWidgets);
    await tapIn(tester, button('Why this order'));
    expect(find.text('- ${stop.reasons.first}'), findsNothing);
    await h.close(tester);
  });

  testWidgets('technician label, availability and start place', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));

    final label = find.widgetWithText(TextField, 'Label').first;
    await reveal(tester, label);
    await tester.enterText(label, 'Lead');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    Technician tech(String id) =>
        state.current!.technicians.firstWhere((t) => t.id == id);
    expect(tech('tech-1').label, 'Lead');
    // The card stays first.
    expect(tester.widget<TextField>(label).controller!.text, 'Lead');
    expect(find.text('A technician label changed.'), findsOneWidget);

    await tapIn(tester, find.byType(Switch));
    expect(tech('tech-1').available, isFalse);
    expect(find.text('Technicians on duty changed.'), findsOneWidget);
    expect(find.textContaining('1 technician available'), findsOneWidget);

    // An empty label is refused with a message by the field.
    await reveal(tester, label);
    await tester.enterText(label, '  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Enter a label, such as Tech 1.'), findsOneWidget);
    expect(tech('tech-1').label, 'Lead');

    // One fewer removes the last card shown, not the edited one.
    await tapIn(tester, button('One fewer'));
    expect(state.current!.technicians.map((t) => t.id), ['tech-1']);
    await h.close(tester);
  });

  testWidgets('an out-of-range technician count shows an error', (
    tester,
  ) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    final field = find.widgetWithText(TextField, 'Technicians on duty');
    await reveal(tester, field);
    await tester.enterText(field, '99');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Enter a whole number from 0 to 50.'), findsOneWidget);
    expect(h.app.incident.current!.technicians, isEmpty);
    await h.close(tester);
  });

  testWidgets('message templates: validation, save and custom', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));

    final body = find.widgetWithText(TextField, 'Message text');
    await reveal(tester, body);
    await tester.enterText(body, 'Offline: {{deviceOfflineCount');
    await settle(tester);
    expect(find.textContaining('Fix this before saving or copying'), findsOne);
    expect(button('Copy message'), findsNothing);
    expect(button('Save template'), findsNothing);
    expect(
      find.text('The preview shows once the template is fixed.'),
      findsOneWidget,
    );

    await tester.enterText(body, 'Offline: {{deviceOfflineCount}} devices.');
    await settle(tester);
    expect(find.text('Offline: 6 devices.'), findsOneWidget);
    await tapIn(tester, button('Save template'));
    final saved = await tester.runAsync(state.templates);
    expect(
      saved!.firstWhere((t) => t.id == 'campus-status').body,
      'Offline: {{deviceOfflineCount}} devices.',
    );
    expect(button('Restore default text'), findsOneWidget);

    // Pick each of the other templates.
    final templatePicker = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Template',
    );
    for (final name in ['Faculty notice', 'Leadership update']) {
      await tapIn(tester, templatePicker);
      await tester.tap(find.text(name).last);
      await settle(tester);
      final t = MessageTemplate.defaults.firstWhere((t) => t.name == name);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Message text'))
            .controller!
            .text,
        t.body,
      );
    }

    // A new custom message.
    await tapIn(tester, templatePicker);
    await tester.tap(find.text('New custom message').last);
    await settle(tester);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Template name'))
          .controller!
          .text,
      'Custom message',
    );
    await tapIn(tester, button('Save template'));
    final withCustom = await tester.runAsync(state.templates);
    expect(withCustom!.map((t) => t.name), contains('Custom message'));

    // An unsaved edit asks before switching; cancelling keeps the picker
    // on the template being edited.
    await tester.enterText(
      find.widgetWithText(TextField, 'Message text'),
      'Rooms: {{roomCount}}.',
    );
    await settle(tester);
    await tapIn(tester, templatePicker);
    await tester.tap(find.text('Faculty notice').last);
    await settle(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(templatePicker)
          .initialValue,
      isNot('faculty-notice'),
    );
    expect(
      find.descendant(
        of: templatePicker,
        matching: find.text('Custom message'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Message text'))
          .controller!
          .text,
      'Rooms: {{roomCount}}.',
    );
    await h.close(tester);
  });

  testWidgets('add a note to the timeline', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    await reveal(tester, find.text('Timeline'));
    expect(find.text('Timeline'), findsOneWidget);
    expect(find.textContaining('Do not enter names'), findsWidgets);

    await tapIn(tester, button('Add note'));
    expect(find.text('Enter a note first.'), findsOneWidget);

    final field = find.widgetWithText(TextField, 'Note');
    await reveal(tester, field);
    await tester.enterText(field, 'Facilities called about SCI.');
    await tapIn(tester, button('Add note'));
    expect(
      state.current!.timeline.map((e) => e.text),
      contains('Facilities called about SCI.'),
    );
    expect(find.text('Facilities called about SCI.'), findsOneWidget);
    expect(find.text('Enter a note first.'), findsNothing);
    await h.close(tester);
  });

  testWidgets('while paused, incident commands still work', (tester) async {
    final h = await pumpIncident(tester);
    final state = h.app.incident;
    h.app.status.pause();
    await settle(tester);
    expect(find.textContaining('Incident commands still work'), findsWidgets);
    expect(find.widgetWithText(StatusChip, 'Paused'), findsWidgets);

    await tapIn(tester, find.text('Declare incident'));
    expect(state.hasOpenIncident, isTrue);
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));
    expect(state.plans, isNotNull);
    await tapIn(tester, button('Done'));
    expect(find.text('Plan is out of date - Replan'), findsOneWidget);
    await tapIn(tester, button('Mark recovering'));
    expect(state.current!.state, IncidentState.recovering);

    await tapIn(tester, button('Resume updates'));
    expect(h.app.status.paused, isFalse);
    expect(find.text('Resume updates'), findsNothing);
    await h.close(tester);
  });

  testWidgets('the screen shows no secret anywhere', (tester) async {
    final h = await pumpIncident(tester);
    await tapIn(tester, find.text('Declare incident'));
    await setTechnicians(tester, 2);
    await tapIn(tester, button('Plan'));
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '');
    for (final t in texts) {
      expect(t, isNot(contains(testSecret)));
    }
    await h.close(tester);
  });
}
