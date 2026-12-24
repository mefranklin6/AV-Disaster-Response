import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/screens/status/status_text.dart';
import 'package:av_disaster_response/ui/shell/app_shell.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/announcer.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';
import 'status_harness.dart';

/// Finds [finder] inside the status screen only, not the status bar.
Finder onBoard(Finder finder) =>
    find.descendant(of: find.byType(StatusScreen), matching: finder);

/// A button (filled, outlined or text) on the board showing [label].
Finder button(String label) => onBoard(
  find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  ),
);

/// Whether keyboard focus is on [finder] or inside it.
bool focusedWithin(Finder finder) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  final elements = finder.evaluate().toSet();
  if (elements.contains(focus)) return true;
  var found = false;
  focus.visitAncestorElements((e) {
    found = elements.contains(e);
    return !found;
  });
  return found;
}

/// The status chip on the board showing [label].
Finder chip(String label) => onBoard(
  find.ancestor(of: find.text(label), matching: find.byType(StatusChip)),
);

void main() {
  testWidgets('shows totals, source health and buildings by impact', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    final headings = tester.widgetList<Heading>(find.byType(Heading)).toList();
    expect(headings.where((h) => h.level == 1).map((h) => h.text), ['Status']);
    expect(
      headings.where((h) => h.level == 2).map((h) => h.text),
      containsAll(<String>['Devices', 'Sources']),
    );
    expect(
      find.text('None of the 10 tracked devices are offline. 10 are online.'),
      findsOneWidget,
    );

    board.setGve(['g101', 'g102', 'g103'], ObservedState.offline);
    board.setGve(['l101'], ObservedState.offline);
    await board.poll();
    expect(
      find.text('4 of 10 tracked devices are offline. 6 are online.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Offline: 4 devices'),
      findsOneWidget,
      reason: 'count tiles read as one phrase',
    );

    // The source card: status in words, last good data and its age.
    expect(find.widgetWithText(Heading, 'GVE (test)'), findsOneWidget);
    expect(chip('OK'), findsOneWidget);
    expect(find.text('Extron GVE'), findsOneWidget);
    expect(find.text('Last good data'), findsOneWidget);
    expect(find.text('10:01'), findsWidgets);
    expect(find.text('under a minute'), findsOneWidget);
    expect(find.text(untestedSourceText), findsNothing);

    // Buildings ranked by impact: Science Hall (3 offline) first.
    await scrollTo(tester, find.text('Library (LIB)'));
    expect(find.byType(DataTable), findsOneWidget);
    final sci = tester.getTopLeft(find.text('Science Hall (SCI)')).dy;
    final lib = tester.getTopLeft(find.text('Library (LIB)')).dy;
    expect(sci, lessThan(lib));
    expect(find.text('50%'), findsOneWidget, reason: '3 of 6 in Science Hall');
    expect(find.text('25%'), findsOneWidget, reason: '1 of 4 in Library');
    final shown = prioritySpec(
      board.app.scheduleState.priorityFor('sci-101').effectivePriority,
    );
    expect(
      onBoard(find.bySemanticsLabel(shown.semanticLabel ?? shown.label)),
      findsNWidgets(2),
      reason: 'each building shows its top room priority',
    );
    await board.close();
  });

  testWidgets('the top priority comes from the schedule', (tester) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), astraConfig()],
      schedule: {
        '2026-03-09': [
          ScheduleEntry(
            sourceId: 'astra',
            locationText: 'SCI 101',
            roomId: 'sci-101',
            start: DateTime(2026, 3, 9, 9, 30),
            end: DateTime(2026, 3, 9, 11),
          ),
        ],
      },
    );
    board.setGve(['g101', 'g102'], ObservedState.offline);
    await board.poll();
    await scrollTo(tester, find.text('Science Hall (SCI)'));
    expect(find.bySemanticsLabel('Priority 1'), findsOneWidget);
    await board.close();
  });

  testWidgets('a source that is down reads Unknown, never Offline', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    board.setGve(['g101'], ObservedState.offline);
    await board.poll();
    expect(
      find.text('1 of 10 tracked devices is offline. 9 are online.'),
      findsOneWidget,
    );

    board.gve.fail = SourceUnreachableException('Could not connect.');
    await board.poll(by: const Duration(minutes: 2));
    expect(
      find.text(
        'None of the 10 tracked devices are offline. 10 are unknown '
        'because GVE (test) has not answered since 10:01.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('of 10 tracked devices'), findsNothing);
    expect(chip('Unreachable'), findsOneWidget);
    expect(find.bySemanticsLabel('Offline: 0 devices'), findsOneWidget);
    expect(find.bySemanticsLabel('Unknown: 10 devices'), findsOneWidget);
    expect(
      find.textContaining('1 source. 1 is failing'),
      findsOneWidget,
      reason: 'the sources section says a failing source gives Unknown',
    );

    await scrollTo(tester, find.text('Science Hall (SCI)'));
    expect(
      find.text('No offline rooms'),
      findsNWidgets(2),
      reason: 'no room counts as offline while its source is down',
    );

    board.gve.fail = SourceAuthException('Sign-in rejected.');
    await board.poll();
    await tester.drag(boardScrollable(), const Offset(0, 4000));
    await settle(tester);
    expect(chip('Sign-in failed'), findsOneWidget);
    expect(
      find.textContaining(
        '10 are unknown because GVE (test) did not accept the sign-in.',
      ),
      findsOneWidget,
    );
    await board.close();
  });

  testWidgets('NetDisco and Astra carry the vendor docs tag', (tester) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), netdiscoConfig(), astraConfig()],
    );
    await scrollTo(tester, find.widgetWithText(Heading, 'Astra (test)'));
    expect(find.text('NetDisco'), findsOneWidget);
    expect(find.text('Astra Schedule'), findsOneWidget);
    expect(find.text(untestedSourceText), findsNWidgets(2));
    expect(
      find.descendant(
        of: find
            .ancestor(
              of: find.widgetWithText(Heading, 'GVE (test)'),
              matching: find.byType(Column),
            )
            .first,
        matching: find.text(untestedSourceText),
      ),
      findsNothing,
    );
    expect(
      button('Check now'),
      findsNWidgets(2),
      reason: 'device sources can be checked now; schedules cannot',
    );
    await board.close();
  });

  testWidgets('"Check now" polls that source', (tester) async {
    final board = await pumpBoard(tester);
    final before = board.gve.polls;
    await scrollTo(tester, button('Check now'));
    expect(find.bySemanticsLabel('Check now, GVE (test)'), findsOneWidget);
    await tester.tap(button('Check now'));
    await settle(tester);
    expect(board.gve.polls, before + 1);
    await board.close();
  });

  group('detection suggestion', () {
    Future<Board> suggested(WidgetTester tester) async {
      final board = await pumpBoard(tester);
      board.setGve(sciDevices, ObservedState.offline);
      await board.poll();
      await board.runDetection();
      expect(board.app.incident.suggestion, isNotNull);
      return board;
    }

    testWidgets('shows facts and patterns, and declares on confirm', (
      tester,
    ) async {
      final board = await suggested(tester);
      expect(find.widgetWithText(Heading, 'Possible incident'), findsOneWidget);
      expect(chip('Needs review'), findsOneWidget);
      expect(find.widgetWithText(Heading, 'What was seen'), findsOneWidget);
      expect(
        find.text('6 of 6 devices in Science Hall are offline.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Nothing is opened until you declare it.'),
        findsOneWidget,
      );

      await tester.tap(button('Review and declare incident'));
      await settle(tester);
      expect(board.app.incident.hasOpenIncident, isTrue);
      expect(board.navigation.current, AppDestination.incident);

      board.navigation.go(AppDestination.status);
      await settle(tester);
      expect(find.text('Possible incident'), findsNothing);
      expect(button('Open incident'), findsOneWidget);
      expect(button('Declare incident'), findsNothing);
      await board.close();
    });

    testWidgets('"Dismiss for now" hides it and opens nothing', (tester) async {
      final board = await suggested(tester);
      await tester.tap(button('Dismiss for now'));
      await settle(tester);
      expect(find.text('Possible incident'), findsNothing);
      expect(board.app.incident.suggestion, isNull);
      expect(board.app.incident.hasOpenIncident, isFalse);
      expect(board.navigation.current, AppDestination.status);
      await board.close();
    });

    testWidgets('dismissing by keyboard leaves focus on the board', (
      tester,
    ) async {
      final board = await suggested(tester);
      Focus.of(tester.element(find.text('Dismiss for now'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(board.app.incident.suggestion, isNull);
      expect(
        focusedWithin(button('Declare incident')),
        isTrue,
        reason: 'focus moves to the first action, not the window start',
      );
      await board.close();
    });
  });

  testWidgets('"Declare incident" asks first; Escape cancels', (tester) async {
    final board = await pumpBoard(tester);
    board.setGve(['g101', 'g102'], ObservedState.offline);
    await board.poll();

    await tester.tap(button('Declare incident'));
    await settle(tester);
    expect(find.text('Declare an incident?'), findsOneWidget);
    expect(find.textContaining('2 devices are offline now.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Declare an incident?'), findsNothing);
    expect(board.app.incident.hasOpenIncident, isFalse);

    await tester.tap(button('Declare incident'));
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Declare incident'),
      ),
    );
    await settle(tester);
    expect(board.app.incident.hasOpenIncident, isTrue);
    expect(board.app.incident.current!.affectedDeviceIds, hasLength(2));
    expect(board.navigation.current, AppDestination.incident);

    board.navigation.go(AppDestination.status);
    await settle(tester);
    expect(button('Open incident'), findsOneWidget);
    expect(chip('Active'), findsOneWidget);
    await tester.tap(button('Open incident'));
    await settle(tester);
    expect(board.navigation.current, AppDestination.incident);
    await board.close();
  });

  testWidgets('an error from another screen is not shown on the board', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    await expectLater(
      board.app.incident.addNote('Test note'),
      throwsA(anything),
    );
    await settle(tester);
    final error = board.app.incident.lastError;
    expect(error, isNotNull);
    expect(onBoard(find.text(error!)), findsNothing);
    await board.close();
  });

  testWidgets('resuming by keyboard leaves focus on the board', (tester) async {
    final board = await pumpBoard(tester);
    board.app.status.pause();
    await settle(tester);
    Focus.of(tester.element(onBoard(find.text('Resume updates'))))
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(board.app.status.paused, isFalse);
    expect(focusedWithin(button('Declare incident')), isTrue);
    await board.close();
  });

  testWidgets('a failing schedule source does not claim devices are unknown', (
    tester,
  ) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), astraConfig()],
    );
    board.astra.fail = SourceUnreachableException('Could not connect.');
    await board.app.scheduleState.refresh();
    await board.poll();
    expect(find.text('2 sources. 1 is failing.'), findsOneWidget);
    expect(find.textContaining('show as Unknown'), findsNothing);
    await board.close();
  });

  testWidgets('pausing freezes the board and says so', (tester) async {
    final board = await pumpBoard(tester);
    board.app.status.pause();
    await settle(tester);
    expect(
      find.text('Updates are paused. The board shows data from 10:00.'),
      findsOneWidget,
    );

    board.setGve(['g101', 'g102'], ObservedState.offline);
    await board.poll();
    expect(
      find.textContaining('None of the 10 tracked devices are offline.'),
      findsOneWidget,
      reason: 'the board is frozen',
    );
    expect(find.textContaining('Newer data is waiting.'), findsOneWidget);

    await tester.tap(button('Resume updates'));
    await settle(tester);
    expect(board.app.status.paused, isFalse);
    expect(find.textContaining('Updates are paused'), findsNothing);
    expect(
      find.textContaining('2 of 10 tracked devices are offline.'),
      findsOneWidget,
    );

    board.app.status.pauseMonitoring();
    await settle(tester);
    expect(
      find.text('Monitoring is paused. Sources are not checked.'),
      findsOneWidget,
    );
    await tester.tap(button('Resume monitoring'));
    await settle(tester);
    expect(board.app.status.monitoringPaused, isFalse);
    expect(find.textContaining('Monitoring is paused'), findsNothing);
    await board.close();
  });

  testWidgets('live changes are announced in batches, not while paused', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    board.setGve(['g101', 'g102'], ObservedState.offline);
    await board.poll();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(board.announcements, contains('2 devices went offline.'));

    board.announcements.clear();
    board.app.status.pause();
    await settle(tester);
    board.setGve(['g103'], ObservedState.offline);
    await board.poll();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(board.announcements, isEmpty);
    await board.close();
  });

  testWidgets('live changes are announced on other pages, once on Status', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    Future<void> quiet() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    // On another page: the shell still announces the change.
    board.navigation.go(AppDestination.map);
    await settle(tester);
    board.announcements.clear();
    board.setGve(['g101'], ObservedState.offline);
    await board.poll();
    await quiet();
    expect(board.announcements, ['1 device went offline.']);

    // Back on Status: spoken once, not by the page and the shell both.
    board.navigation.go(AppDestination.status);
    await settle(tester);
    board.announcements.clear();
    board.setGve(['g102', 'g103'], ObservedState.offline);
    await board.poll();
    await quiet();
    expect(board.announcements, ['2 devices went offline.']);
    expect(
      announcerOf(tester)?.pending,
      isEmpty,
      reason: 'nothing left over for a second announcement',
    );
    await board.close();
  });

  // The test above cannot catch a page that announces as well as the
  // shell: the announcer drops an identical message already waiting. This
  // one mounts the page without the shell, so any announcement is the
  // page's own.
  testWidgets('the Status page does not announce live changes itself', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    final said = <String>[];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UiPrefs>.value(value: board.prefs),
          ...board.app.providers(),
        ],
        child: MaterialApp(
          home: AnnouncerHost(
            enabled: true,
            paused: false,
            sink: said.add,
            child: Scaffold(body: StatusScreen(now: () => board.now)),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(AppShell), findsNothing);
    final summaries = <String>[];
    final sub = board.app.status.changeSummaries.listen(
      (s) => summaries.add(s.text),
    );
    addTearDown(sub.cancel);

    board.setGve(['g101', 'g102'], ObservedState.offline);
    await board.poll();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(
      summaries,
      contains('2 devices went offline.'),
      reason: 'the change was sent',
    );
    expect(said, isEmpty, reason: 'only the shell announces live changes');
    await board.close();
  });

  testWidgets('the review queue count opens the Review queue tab', (
    tester,
  ) async {
    final board = await pumpBoard(tester, extraGve: {'x1': 'ZZZ 999'});
    final status = board.app.status;
    expect(status.reviewCount, greaterThan(0));
    final sentence = reviewSentence(
      duplicates: status.dedupeReview.length,
      matches: status.matchReview.length,
    );
    await scrollTo(tester, find.text(sentence));
    expect(find.widgetWithText(Heading, 'Review queue'), findsOneWidget);
    await scrollTo(tester, button('Open review queue'));
    await tester.tap(button('Open review queue'));
    await settle(tester);
    expect(board.navigation.current, AppDestination.rooms);
    // Rooms is a placeholder here; the request names the Review queue tab.
    final target = board.navigation.targetFor(AppDestination.rooms);
    expect(target?.section, NavigationSection.review);
    expect(target?.roomId, isNull);
    expect(target?.deviceId, isNull);
    expect(target?.buildingId, isNull);
    await board.close();
  });

  group('empty states', () {
    testWidgets('without a campus: not set up, with a way to setup', (
      tester,
    ) async {
      final board = await pumpBoard(tester, withCampus: false);
      expect(find.text('Not set up yet'), findsOneWidget);
      expect(button('Open setup'), findsOneWidget);
      expect(button('Declare incident'), findsNothing);
      await board.close();
    });

    testWidgets('without device sources: says so, links to settings', (
      tester,
    ) async {
      final board = await pumpBoard(tester, sources: const []);
      expect(find.text('No device sources'), findsOneWidget);
      expect(find.text('Sources'), findsNothing);
      await tester.tap(button('Open settings'));
      await settle(tester);
      expect(board.navigation.current, AppDestination.settings);
      await board.close();
    });

    testWidgets('before the first answer: no data yet', (tester) async {
      final board = await pumpBoard(tester, holdFirstPoll: true);
      expect(onBoard(find.text('No data yet')), findsOneWidget);
      expect(chip('Not checked yet'), findsOneWidget);
      board.gve.release();
      await settle(tester);
      expect(onBoard(find.text('No data yet')), findsNothing);
      expect(
        find.textContaining('None of the 10 tracked devices'),
        findsOneWidget,
      );
      await board.close();
    });

    testWidgets('without the app state: not set up', (tester) async {
      await tester.pumpWidget(bare(const StatusScreen()));
      expect(find.widgetWithText(Heading, 'Status'), findsOneWidget);
      expect(find.text('Not set up yet'), findsOneWidget);
    });
  });

  testWidgets('Tab reaches the main controls in order; Enter sorts', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    board.setGve(['g101', 'g102', 'g103'], ObservedState.offline);
    board.setGve(['l101'], ObservedState.offline);
    await board.poll();

    final targets = <String, Finder>{
      'declare': button('Declare incident'),
      'check': button('Check now'),
      'building header': find.ancestor(
        of: find.text('Building'),
        matching: find.byType(InkWell),
      ),
      'review': button('Open review queue'),
    };
    final order = <String>[];
    bool focusedIn(Finder f) {
      final focus = FocusManager.instance.primaryFocus?.context;
      if (focus == null) return false;
      final elements = f.evaluate().toSet();
      if (elements.contains(focus)) return true;
      var found = false;
      focus.visitAncestorElements((e) {
        found = elements.contains(e);
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 80 && !order.contains('review'); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (final MapEntry(:key, :value) in targets.entries) {
        if (!order.contains(key) && focusedIn(value)) order.add(key);
      }
      if (order.contains('building header') &&
          !order.contains('sorted') &&
          focusedIn(targets['building header']!)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        order.add('sorted');
        final sci = tester.getTopLeft(find.text('Science Hall (SCI)')).dy;
        final lib = tester.getTopLeft(find.text('Library (LIB)')).dy;
        expect(lib, lessThan(sci), reason: 'sorted by building name');
      }
    }
    expect(order, ['declare', 'check', 'building header', 'sorted', 'review']);
    await board.close();
  });
}
