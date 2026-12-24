import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/incident_service.dart';
import 'package:av_disaster_response/ui/screens/history/history_format.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:av_disaster_response/ui/widgets/time_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'history_harness.dart';

const String oldOpened = '2 Mar 2026, 08:00';
const String midOpened = '5 Mar 2026, 13:00';
const String openOpened = '9 Mar 2026, 09:50';

Future<void> openDetail(WidgetTester tester, String opened) async {
  await tester.ensureVisible(openButton(opened));
  await tester.pumpAndSettle();
  await tester.tap(openButton(opened));
  await tester.pumpAndSettle();
}

Future<void> openExport(WidgetTester tester) async {
  final button = find.widgetWithText(
    FilledButton,
    'Export after-action report',
  );
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> tapSave(WidgetTester tester) async {
  await tester.tap(find.text('Save as file...'));
  await tester.pumpAndSettle();
}

/// The row order of the table's Opened column, top to bottom.
List<String> openedOrder(WidgetTester tester) {
  final texts = <String>[];
  for (final t in [oldOpened, midOpened, openOpened]) {
    if (openButton(t).evaluate().isNotEmpty) texts.add(t);
  }
  texts.sort(
    (a, b) => tester
        .getTopLeft(openButton(a))
        .dy
        .compareTo(tester.getTopLeft(openButton(b)).dy),
  );
  return texts;
}

Finder inTable(String text) =>
    find.descendant(of: find.byType(DataTable), matching: find.text(text));

void main() {
  group('table', () {
    testWidgets('lists every incident newest first, open ones flagged', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);

      expect(find.widgetWithText(Heading, 'History'), findsOneWidget);
      expect(find.widgetWithText(Heading, 'Past incidents'), findsOneWidget);
      expect(find.text('3 incidents, 1 still open.'), findsOneWidget);
      expect(openedOrder(tester), [openOpened, midOpened, oldOpened]);

      final table = tester.widget<DataTable>(find.byType(DataTable));
      expect(
        [for (final c in table.columns) (c.label as Text).data],
        [
          'Opened',
          'State',
          'Closed',
          'Duration',
          'Kind',
          'Rooms affected',
          'Done',
          'Blocked',
        ],
      );
      // Open incident: words and icon, never colour alone.
      expect(find.text('Still open'), findsOneWidget);
      expect(find.widgetWithText(StatusChip, 'Active'), findsOneWidget);
      expect(find.widgetWithText(StatusChip, 'Closed'), findsNWidgets(2));
      expect(find.textContaining('so far'), findsOneWidget);
      // The closed power incident: 2 h 30 min, 3 rooms, 2 done, 1 blocked.
      expect(find.text('2 h 30 min'), findsOneWidget);
      expect(find.text('40 min'), findsOneWidget);
      expect(inTable('Power'), findsOneWidget);
      expect(inTable('Network'), findsOneWidget);
      // The same word as the Incident screen and the timeline.
      expect(inTable('Not sure'), findsOneWidget);
    });

    testWidgets('sorts by a header and back', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await tester.tap(find.text('Opened'));
      await tester.pumpAndSettle();
      expect(openedOrder(tester), [oldOpened, midOpened, openOpened]);
      await tester.tap(find.text('Duration'));
      await tester.pumpAndSettle();
      expect(openedOrder(tester).first, midOpened, reason: '40 min first');
    });

    testWidgets('states the retention period from the settings', (
      tester,
    ) async {
      final h = await HistoryHarness.create(
        retention: const RetentionSettings(incidentDays: 30),
      );
      await h.pump(tester);
      expect(
        find.textContaining(
          'Closed incidents are deleted automatically 30 days after they '
          'close.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Heading, 'Settings'), findsOneWidget);
    });

    testWidgets('says so when there are no incidents', (tester) async {
      final h = await HistoryHarness.create(incidents: const []);
      await h.pump(tester);
      expect(find.text('No past incidents'), findsOneWidget);
      expect(find.byType(DataTable), findsNothing);
    });

    testWidgets('keeps the table still while updates are paused', (
      tester,
    ) async {
      final h = await HistoryHarness.create(
        incidents: [closedWithWork, closedEmpty],
      );
      await h.pump(tester);
      expect(find.text('2 incidents.'), findsOneWidget);

      h.app.status.pause();
      await tester.pump();
      await h.app.incident.declare();
      await tester.pumpAndSettle();
      expect(find.text('2 incidents.'), findsOneWidget);

      h.app.status.resume();
      await tester.pumpAndSettle();
      expect(find.text('3 incidents, 1 still open.'), findsOneWidget);
    });
  });

  group('detail', () {
    testWidgets('shows summary, room outcomes, final plan and timeline', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);

      expect(find.byType(DataTable), findsNWidgets(3));
      for (final title in [
        'Incident opened $oldOpened',
        'Room outcomes',
        'Final plan',
        'Timeline',
      ]) {
        final heading = tester.widget<Heading>(
          find.widgetWithText(Heading, title),
        );
        expect(heading.level, 2, reason: title);
      }
      expect(find.text('Back to all incidents'), findsOneWidget);
      expect(find.text('Declared by the commander'), findsOneWidget);
      expect(find.text('3 (2 done, 1 blocked)'), findsOneWidget);
      expect(find.text('Door locked'), findsOneWidget);
      expect(find.widgetWithText(StatusChip, 'Blocked'), findsOneWidget);
      expect(find.widgetWithText(StatusChip, '2 done'), findsOneWidget);
      // Final plan, from the store.
      expect(find.text('1: LIB 102'), findsOneWidget);
      expect(find.text('25 min after the plan'), findsOneWidget);
      // Timeline in time order.
      expect(find.text('Incident declared.'), findsOneWidget);
      expect(find.text('Incident closed.'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Incident declared.')).dy,
        lessThan(tester.getTopLeft(find.text('Incident closed.')).dy),
      );
    });

    testWidgets('a closed incident without work or plan says so', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, midOpened);
      expect(find.text('No room work was recorded.'), findsOneWidget);
      expect(find.text('No dispatch plan was made.'), findsOneWidget);
      expect(find.text('No timeline entries.'), findsOneWidget);
      expect(
        find.text('Detection rule, confirmed by the commander'),
        findsOneWidget,
      );
    });

    testWidgets('an open incident cannot be deleted here', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, openOpened);
      expect(find.text('Delete incident'), findsNothing);
      expect(
        find.textContaining('This incident is still open.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Go to the Incident screen'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Heading, 'Incident'), findsOneWidget);
    });

    testWidgets('back returns focus to the row that opened it', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, midOpened);
      expect(
        Focus.of(tester.element(find.text('Back to all incidents'))).hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Back to all incidents'), findsNothing);
      expect(Focus.of(tester.element(find.text(midOpened))).hasFocus, isTrue);
    });
  });

  group('export', () {
    testWidgets('Markdown by default, technician labels left out', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);

      expect(find.text('Export after-action report'), findsWidgets);
      final labels = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(labels.value, isFalse);
      expect(find.textContaining('Technician 1, Technician 2'), findsOneWidget);
      // Focus starts on the first field.
      final first = find.byType(RadioListTile<AfterActionFormat>).first;
      expect(Focus.of(tester.element(first)).hasFocus, isTrue);

      await tapSave(tester);
      expect(h.saver.suggested, ['after-action-2026-03-02-0800.md']);
      final content = h.saver.written[r'C:\Reports\report.md']!;
      expect(content, startsWith('# After-action report'));
      expect(content, contains('Technician 1'));
      expect(content, isNot(contains(nameLikeLabel)));
      expect(content, contains('Door locked'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Report saved as report.md.'), findsOneWidget);
    });

    testWidgets('CSV with labels when asked', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);
      await tester.tap(find.text('Room outcomes as CSV (.csv)'));
      await tester.tap(find.text('Include technician labels'));
      await tester.pump();
      await tapSave(tester);
      expect(h.saver.suggested, ['after-action-2026-03-02-0800-rooms.csv']);
      final content = h.saver.written[r'C:\Reports\report.csv']!;
      expect(content, startsWith('building,room,outcome,technician'));
      expect(content, contains(nameLikeLabel));
    });

    testWidgets('timeline CSV hides labels inside the text', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);
      await tester.tap(find.text('Timeline as CSV (.csv)'));
      await tester.pump();
      await tapSave(tester);
      final content = h.saver.written.values.single;
      expect(content, startsWith('time,minutes_from_opening,kind,event'));
      expect(content, isNot(contains(nameLikeLabel)));
    });

    testWidgets('no secret reaches the screen or any export format', (
      tester,
    ) async {
      const secret = 'Sup3r-Secret-Token-9f2c';
      // A commander who pasted a credential into a note by mistake.
      final leaky = Incident(
        id: 'inc-leaky',
        state: IncidentState.closed,
        kind: IncidentKind.other,
        openedAt: DateTime(2026, 3, 7, 11),
        closedAt: DateTime(2026, 3, 7, 12),
        trigger: const ManualTrigger(),
        technicians: const [Technician(id: 't1', label: nameLikeLabel)],
        roomWork: {
          'sci-101': RoomWork(
            roomId: 'sci-101',
            state: RoomWorkState.done,
            technicianId: 't1',
            updatedAt: DateTime(2026, 3, 7, 11, 30),
            note: 'token: $secret',
          ),
        },
        timeline: [
          TimelineEntry(
            at: DateTime(2026, 3, 7, 11, 10),
            kind: TimelineKind.note,
            text: 'Pasted password=$secret by mistake.',
          ),
        ],
      );
      final h = await HistoryHarness.create(incidents: [leaky]);
      await h.app.secrets.write(SecretKeys.source('src-1'), secret);
      await h.pump(tester);
      await openDetail(tester, '7 Mar 2026, 11:00');
      // The texts are there, with the secret masked.
      expect(find.textContaining('Pasted password='), findsOneWidget);
      expect(find.textContaining('token:'), findsOneWidget);
      expect(find.textContaining(secret), findsNothing);
      for (final format in AfterActionFormat.values) {
        h.saver.answer = 'C:\\Reports\\${format.name}';
        await openExport(tester);
        await tester.tap(find.text(HistoryFormat.formatLabel(format)));
        await tester.tap(find.text('Include technician labels'));
        await tester.pump();
        await tapSave(tester);
      }
      expect(h.saver.written, hasLength(AfterActionFormat.values.length));
      for (final content in h.saver.written.values) {
        expect(content, isNot(contains(secret)));
      }
      // The note texts did reach the reports, so the check is not empty.
      expect(
        h.saver.written.values.where((c) => c.contains('Pasted password=')),
        isNotEmpty,
      );
      expect(
        h.saver.written.values.where((c) => c.contains('token:')),
        isNotEmpty,
      );
    });

    testWidgets('Escape closes the dialog without saving', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.saver.written, isEmpty);
    });

    testWidgets('cancelling the save dialog keeps the options open', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      h.saver.answer = null;
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);
      await tapSave(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(h.saver.written, isEmpty);
    });

    testWidgets('a failed write is explained in the dialog', (tester) async {
      final h = await HistoryHarness.create();
      h.saver.failWrite = true;
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await openExport(tester);
      await tapSave(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('The report was not saved.'), findsOneWidget);
      expect(find.textContaining('denied'), findsNothing);
    });

    testWidgets('an open incident can be exported too', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, openOpened);
      await openExport(tester);
      await tapSave(tester);
      expect(h.saver.written.values.single, contains('- Closed: not yet'));
    });
  });

  group('delete', () {
    Finder dialogButton(String label) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, label),
    );

    testWidgets('asks first; Cancel keeps the incident', (tester) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await tester.ensureVisible(find.text('Delete incident'));
      await tester.tap(find.text('Delete incident'));
      await tester.pumpAndSettle();

      expect(find.text('Delete this incident?'), findsOneWidget);
      expect(find.textContaining('cannot be undone'), findsOneWidget);
      // Focus starts on Cancel, so Enter by accident is harmless.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.deleter!.deleted, isEmpty);
      expect(find.text('Back to all incidents'), findsOneWidget);
    });

    testWidgets('confirming deletes it and returns to the table', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await tester.ensureVisible(find.text('Delete incident'));
      await tester.tap(find.text('Delete incident'));
      await tester.pumpAndSettle();
      await tester.tap(dialogButton('Delete incident'));
      await tester.pumpAndSettle();

      expect(h.deleter!.deleted, [closedWithWork.id]);
      expect(find.text('Back to all incidents'), findsNothing);
      expect(openButton(oldOpened), findsNothing);
      expect(find.text('Incident opened $oldOpened deleted.'), findsOneWidget);
      expect(find.text('2 incidents, 1 still open.'), findsOneWidget);
    });

    testWidgets('a failed delete is explained next to the button', (
      tester,
    ) async {
      final h = await HistoryHarness.create();
      h.deleter!.fail = true;
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      await tester.ensureVisible(find.text('Delete incident'));
      await tester.tap(find.text('Delete incident'));
      await tester.pumpAndSettle();
      await tester.tap(dialogButton('Delete incident'));
      await tester.pumpAndSettle();
      expect(
        find.text('The incident was not deleted. Try again.'),
        findsOneWidget,
      );
      expect(find.text('Back to all incidents'), findsOneWidget);
    });

    testWidgets('without a fake, deletes through the real state', (
      tester,
    ) async {
      final h = await HistoryHarness.create(withDeleter: false);
      await h.pump(tester);
      await openDetail(tester, oldOpened);
      expect(
        find.textContaining('Deleting a single incident is not available'),
        findsNothing,
      );
      await tester.ensureVisible(find.text('Delete incident'));
      await tester.tap(find.text('Delete incident'));
      await tester.pumpAndSettle();
      await tester.tap(dialogButton('Delete incident'));
      await tester.pumpAndSettle();

      expect(find.text('Back to all incidents'), findsNothing);
      expect(openButton(oldOpened), findsNothing);
      expect(find.text('Incident opened $oldOpened deleted.'), findsOneWidget);
      expect(h.app.incident.history.map((i) => i.id), [
        stillOpen.id,
        closedEmpty.id,
      ]);
      final stored = await h.app.store.loadIncidents();
      expect(stored.map((i) => i.id), isNot(contains(closedWithWork.id)));
      expect(await h.app.store.loadPlans(closedWithWork.id), isNull);
    });
  });

  group('retention', () {
    testWidgets('incidents the prune removes leave the table', (tester) async {
      final h = await HistoryHarness.create(withDeleter: false);
      await h.pump(tester);
      expect(openButton(oldOpened), findsOneWidget);

      // Closed 2 Mar; with 30 days kept, gone by 3 April. The memory store
      // and the service's queue run on microtasks, which the test zone
      // flushes.
      await h.app.store.prune(
        const RetentionSettings(incidentDays: 30),
        DateTime(2026, 4, 3, 12),
      );
      await h.app.incidents.reloadHistory();
      await settle(tester);

      expect(openButton(oldOpened), findsNothing);
      expect(openButton(midOpened), findsOneWidget);
      expect(openButton(openOpened), findsOneWidget);
    });
  });

  group('format', () {
    test('durations', () {
      expect(
        HistoryFormat.duration(const Duration(seconds: 20)),
        'Under 1 min',
      );
      expect(HistoryFormat.duration(const Duration(minutes: 45)), '45 min');
      expect(HistoryFormat.duration(const Duration(minutes: 120)), '2 h');
      expect(
        HistoryFormat.duration(const Duration(hours: 2, minutes: 5)),
        '2 h 5 min',
      );
      expect(HistoryFormat.duration(const Duration(hours: 76)), '3 d 4 h');
      expect(
        HistoryFormat.duration(const Duration(minutes: -5)),
        'Under 1 min',
      );
    });

    test('file names and extensions', () {
      expect(
        HistoryFormat.withExtension(
          r'C:\a\report',
          AfterActionFormat.roomWorkCsv,
        ),
        r'C:\a\report.csv',
      );
      expect(
        HistoryFormat.withExtension(
          r'C:\a.b\report.txt',
          AfterActionFormat.markdown,
        ),
        r'C:\a.b\report.txt',
      );
      expect(HistoryFormat.baseName(r'C:\a\report.md'), 'report.md');
    });

    test('dates', () {
      expect(
        HistoryFormat.dateTime(
          DateTime(2026, 3, 2, 14, 5),
          const TimeText(use24Hour: false),
        ),
        '2 Mar 2026, 2:05 PM',
      );
    });
  });
}
