// The commander's full walk over the demo campus, shared by the in-process
// end-to-end test (test/e2e/demo_campus_e2e_test.dart) and the Windows
// integration test (integration_test/app_test.dart).
//
// It performs the following:
// 1. Starts the mock servers with the building-power scenario and a manual
//    clock, still healthy (Science Hall goes dark at +2 minutes).
// 2. Opens demo mode through the StartupController and StartupView, as
//    main.dart does, with the app's clock following the simulation and
//    the after-action "Save as" dialog replaced by a temp folder.
// 3. Waits for the first polls and the class schedule (the Astra mock
//    sends instructor names and event titles the app must drop), moves the
//    clock past the outage and polls again.
// 4. Runs detection round by round, moving the clock one detection
//    interval each time, until the debounce lets the detector suggest an
//    incident, then confirms the suggestion from the status board.
// 5. Plans for three technicians, marks two rooms done, replans, copies a
//    run sheet and a message draft, and closes the incident.
// 6. Exports the after-action report from History as Markdown and both
//    CSVs, and checks that nothing copied, announced or exported holds a
//    secret or a schedule's person name or event title.
//
// Monitoring polls on real timers, as in the app. Only detection's
// one-minute timer is held back (see HeldDetectionTimer), so the test
// decides when each detection round runs: no real minute passes, and the
// rounds see exactly the polls the test made.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/services/incident_service.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/demo_mode.dart';
import 'package:av_disaster_response/ui/screens/history/history_actions.dart';
import 'package:av_disaster_response/ui/screens/history/history_format.dart';
import 'package:av_disaster_response/ui/screens/history/history_screen.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_screen.dart';
import 'package:av_disaster_response/ui/screens/status/building_impact_section.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/screens/status/suggestion_panel.dart';
import 'package:av_disaster_response/ui/shell/app_shell.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/window_caption.dart';
import 'package:av_disaster_response/ui/startup/startup_controller.dart';
import 'package:av_disaster_response/ui/startup/startup_options.dart';
import 'package:av_disaster_response/ui/startup/startup_view.dart';
import 'package:av_disaster_response/ui/widgets/confirm_dialog.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_servers/mock_servers.dart';
import 'package:provider/provider.dart';

/// Lets real time pass for [ms] milliseconds, then pumps a frame.
///
/// Works on both bindings: in widget tests real I/O and the services'
/// timers run during `runAsync`; on a device `runAsync` simply runs it.
Future<void> tick(WidgetTester tester, [int ms = 100]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 50));
}

/// Pumps, letting real time pass, until [done] or [timeout].
Future<void> waitFor(
  WidgetTester tester,
  bool Function() done, {
  required String what,
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what.');
    await tick(tester);
  }
  await tester.pump();
}

/// Pumps, letting real time pass, until [future] completes, then returns
/// its value or throws its error.
///
/// For work that may end in the test's fake-async zone, which runs only
/// when the test pumps, so `runAsync` alone would never see it finish.
Future<T> pumpUntilComplete<T>(
  WidgetTester tester,
  Future<T> future, {
  required String what,
  Duration timeout = const Duration(seconds: 60),
}) async {
  var done = false;
  late T value;
  Object? error;
  StackTrace? stack;
  future
      .then(
        (v) {
          value = v;
          done = true;
        },
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          done = true;
        },
      )
      .ignore();
  await waitFor(tester, () => done, what: what, timeout: timeout);
  if (error case final e?) Error.throwWithStackTrace(e, stack!);
  return value;
}

/// What in [text] must not be there, described, or `null` if nothing.
///
/// - [secrets]: matched exactly.
/// - [personNames]: "First Last" names. The full name and the surname
///   match in any case, as does `first.last` (an e-mail address). The
///   first name matches in any case as a whole word.
/// - [eventTitles]: matched exactly.
String? findLeak(
  String text, {
  Iterable<String> secrets = const [],
  Iterable<String> personNames = const [],
  Iterable<String> eventTitles = const [],
}) {
  for (final s in secrets) {
    if (s.isNotEmpty && text.contains(s)) return 'a secret ("$s")';
  }
  final lower = text.toLowerCase();
  for (final name in personNames) {
    final parts = name.trim().split(RegExp(r'\s+'));
    final full = parts.join(' ').toLowerCase();
    if (full.isNotEmpty && lower.contains(full)) {
      return 'a person name ("$name")';
    }
    if (parts.length < 2) continue;
    final email = parts.join('.').toLowerCase();
    if (lower.contains(email)) return 'a person name ("$email")';
    final surname = parts.last.toLowerCase();
    if (lower.contains(surname)) return 'a surname ("${parts.last}")';
    final first = RegExp(
      r'(?<![\p{L}\p{N}])' + RegExp.escape(parts.first) + r'(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    );
    if (first.hasMatch(text)) return 'a first name ("${parts.first}")';
  }
  for (final t in eventTitles) {
    if (t.isNotEmpty && text.contains(t)) return 'an event title ("$t")';
  }
  return null;
}

/// The main scroll view of the page of type [page].
Finder pageScrollable(Type page) => find
    .descendant(
      of: find.byType(page),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

/// Holds back periodic timers of [period] created in [zone], so the test
/// runs each round itself with [fire].
///
/// `MonitorService` runs detection on a one-minute periodic timer; no
/// other timer in the app has that period. The walk checks that exactly
/// one was held and that it matches the monitor's `detectionInterval`.
final class HeldDetectionTimer {
  /// Holds timers of [period].
  HeldDetectionTimer(this.period);

  /// The period held back.
  final Duration period;

  final List<({_HeldTimer timer, void Function(Timer) callback})> _held = [];

  /// How many timers are held, cancelled ones included.
  int get count => _held.length;

  /// The zone to start the services in.
  ZoneSpecification get zone => ZoneSpecification(
    createPeriodicTimer: (self, parent, zone, period, callback) {
      if (period != this.period) {
        return parent.createPeriodicTimer(zone, period, callback);
      }
      final timer = _HeldTimer();
      _held.add((timer: timer, callback: callback));
      return timer;
    },
  );

  /// Runs one round of every held timer that is still active.
  void fire() {
    for (final h in _held) {
      if (!h.timer.isActive) continue;
      h.timer.ticks++;
      h.callback(h.timer);
    }
  }
}

final class _HeldTimer implements Timer {
  bool _active = true;
  int ticks = 0;

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => ticks;
}

/// Saves after-action reports in [folder], as if the commander picked it
/// in the "Save as" dialog.
final class TempFolderSaver extends AfterActionSaver {
  /// Saves into [folder].
  const TempFolderSaver(this.folder);

  /// Where reports are written.
  final Directory folder;

  @override
  Future<String?> chooseLocation({
    required String suggestedName,
    required AfterActionFormat format,
  }) async => '${folder.path}${Platform.pathSeparator}$suggestedName';
}

/// The running demo and everything the walk saw.
final class DemoWalk {
  DemoWalk._(this.tester, this.mocks, this.temp, this.controller);

  /// Starts the mocks and the app and pumps the start-up view.
  ///
  /// [caption] is the window caption to drive (the native one on Windows).
  static Future<DemoWalk> open(
    WidgetTester tester, {
    required WindowCaption caption,
  }) async {
    late MockServersHandle mocks;
    late Directory temp;
    await tester.runAsync(() async {
      // A healthy campus first, so the detector sees Science Hall's
      // devices online before the outage.
      mocks = await startMockServers(scenario: 'building-power');
      temp = await Directory.systemTemp.createTemp('adr-walk-');
    });
    final oui = Directory('${temp.path}${Platform.pathSeparator}oui');
    final reports = Directory('${temp.path}${Platform.pathSeparator}reports');
    await tester.runAsync(() async {
      await oui.create();
      await reports.create();
    });
    final simClock = Clock(() => mocks.sim.now);
    final controller = StartupController(
      options: StartupOptions(demo: true, demoUrl: mocks.baseUri),
      openReal: () => throw StateError('Only demo mode is used here.'),
      openDemo: (url) => AppServices.openDemo(
        baseUrl: url,
        ouiDirectory: oui,
        clock: simClock,
      ),
    );
    final walk = DemoWalk._(tester, mocks, temp, controller)
      ..reports = reports
      ..caption = caption;
    walk._installClipboard();
    await tester.pumpWidget(
      Provider<AfterActionSaver>.value(
        value: TempFolderSaver(reports),
        child: StartupView(
          controller: controller,
          windowCaption: caption,
          announcementSink: walk.said.add,
        ),
      ),
    );
    return walk;
  }

  /// The tester driving the app.
  final WidgetTester tester;

  /// The mock servers.
  final MockServersHandle mocks;

  /// The temp folder for the vendor list and the reports.
  final Directory temp;

  /// Opens and closes the app, as main.dart does.
  final StartupController controller;

  /// Where the after-action reports are saved.
  late final Directory reports;

  /// The window caption in use.
  late final WindowCaption caption;

  /// The detection timer, held back.
  final HeldDetectionTimer detection = HeldDetectionTimer(
    const Duration(minutes: 1),
  );

  /// Every text put on the clipboard, oldest first.
  final List<String> copied = [];

  /// Every batched announcement, oldest first.
  final List<String> said = [];

  /// The exported reports, by file name.
  final Map<String, String> exports = {};

  AppServices get _services => controller.session!.services;

  ShellNavigation get _navigation => controller.session!.navigation;

  void _installClipboard() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
  }

  /// Opens demo mode, its services started in the zone that holds the
  /// detection timer.
  Future<void> start() async {
    await tester.runAsync(
      () => runZoned(controller.start, zoneSpecification: detection.zone),
    );
    await waitFor(
      tester,
      () => controller.phase != StartupPhase.opening,
      what: 'demo mode to open',
    );
    expect(controller.failure, isNull);
    expect(_services.demoMode, isTrue);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text(demoBannerText), findsOneWidget);
    expect(detection.count, 1, reason: 'one detection timer is held');
    expect(_services.monitor.detectionInterval, detection.period);
  }

  /// Scrolls the page of type [page] until [finder] is built and visible,
  /// then taps it. A negative [delta] scrolls up.
  Future<void> tapOn(Type page, Finder finder, {double delta = 300}) async {
    await tester.scrollUntilVisible(
      finder,
      delta,
      scrollable: pageScrollable(page),
      maxScrolls: 200,
    );
    await tester.pump();
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  /// Goes to [destination] and waits for its page of type [page].
  Future<void> goTo(AppDestination destination, Type page) async {
    _navigation.go(destination);
    await waitFor(
      tester,
      () => find.byType(page).evaluate().isNotEmpty,
      what: 'the ${destination.label} page',
    );
  }

  /// Steps 3 to 6 of the walk. [expectCaption] checks the window caption
  /// for a page title, for example "Status". [checkPage], if given, runs
  /// on each page once it shows live data from the mocks: the board with
  /// the suggestion, the incident with its replan, and the incident's
  /// History detail.
  Future<void> run({
    required Future<void> Function(String page) expectCaption,
    Future<void> Function(String page)? checkPage,
  }) async {
    final services = _services;
    final status = services.status;
    final monitor = services.monitor;

    // 3. First polls on a healthy campus, then the outage.
    await waitFor(
      tester,
      () =>
          status.lastUpdated != null &&
          monitor.latest != null &&
          monitor.latest!.health.isNotEmpty &&
          monitor.latest!.health.values.every((h) => h.lastSuccess != null),
      what: 'the first polls',
    );
    // The Astra mock appends instructor names and event titles to every
    // row. Wait until the app has read it, so the leak check at the end
    // has something to catch.
    await waitFor(tester, () {
      final s = services.schedule.latest;
      return s != null &&
          s.scheduleAvailable &&
          s.health.values.every((h) => h.lastSuccess != null) &&
          s.entries.any((e) => e.roomId != null);
    }, what: 'the class schedule');
    final sciBefore = status.countsFor('sci').offline;
    await expectCaption('Status');

    final rounds = <DetectionResult>[];
    final sub = monitor.snapshots.listen((s) {
      if (s.detection case final d?) rounds.add(d);
    });
    try {
      await _advanceAndPoll(const Duration(minutes: 3));
      await waitFor(
        tester,
        () => status.countsFor('sci').offline > sciBefore,
        what: 'Science Hall to go offline',
      );

      // 4. Detection, one round per interval, debounced.
      final confirmPolls =
          services.config.current.settings.detection.confirmPolls;
      for (var round = 1; round <= confirmPolls; round++) {
        if (round > 1) await _advanceAndPoll(detection.period);
        await tester.runAsync(() async => detection.fire());
        await waitFor(
          tester,
          () => rounds.length == round,
          what: 'detection round $round',
        );
        if (round < confirmPolls) {
          expect(
            rounds.last.isNewIncidentSuggested,
            isFalse,
            reason: 'the debounce holds round $round back',
          );
          expect(services.incident.suggestion, isNull);
        }
      }
      expect(rounds.last.isNewIncidentSuggested, isTrue);
    } finally {
      await tester.runAsync(sub.cancel);
    }
    await waitFor(
      tester,
      () => find.byType(SuggestionPanel).evaluate().isNotEmpty,
      what: 'the suggestion on the status board',
    );
    expect(services.incident.hasOpenIncident, isFalse);
    expect(find.widgetWithText(Heading, 'Possible incident'), findsOneWidget);

    // The board shows Science Hall at the top of the impact table.
    await _checkBoard();
    if (checkPage != null) await _check(StatusScreen, 'Status', checkPage);

    // Confirm the suggestion: nothing opens until the commander does.
    await tapOn(
      StatusScreen,
      find.text('Review and declare incident'),
      delta: -300,
    );
    await waitFor(
      tester,
      () => services.incident.hasOpenIncident,
      what: 'the confirmed incident',
    );
    final opened = services.incident.current!;
    expect(opened.state, IncidentState.active);
    expect(opened.affectedDeviceIds, isNotEmpty);
    expect(find.byType(SuggestionPanel), findsNothing);

    // 5. Plan, work, replan, copy and close.
    await goTo(AppDestination.incident, IncidentScreen);
    await expectCaption('Incident');
    expect(find.byKey(const ValueKey('incident-banner')), findsOneWidget);
    await _planForThree();
    final first = services.incident.plans!.current;
    expect(first.routes, isNotEmpty);
    expect(first.routes.length, lessThanOrEqualTo(3));

    await _markDone(0, done: 1);
    await _markDone(1, done: 2);

    await tapOn(IncidentScreen, find.text('Replan').first);
    await waitFor(
      tester,
      () => !identical(services.incident.plans?.current, first),
      what: 'the new plan',
    );
    final done = _doneRooms();
    expect(done, hasLength(2));
    final planned = {
      for (final r in services.incident.plans!.current.routes)
        for (final room in r.rooms) room.roomId,
    };
    expect(planned.intersection(done), isEmpty, reason: 'done rooms leave');
    if (checkPage != null) await _check(IncidentScreen, 'Incident', checkPage);

    await tapOn(
      IncidentScreen,
      find
          .byWidgetPredicate(
            (w) =>
                w is Text &&
                (w.data ?? '').startsWith('Copy run sheet for Tech'),
          )
          .first,
    );
    await waitFor(
      tester,
      () => copied.length == 1,
      what: 'the run sheet on the clipboard',
    );
    expect(copied.last, contains('Tech'));
    expect(copied.last, contains('Science'));

    await tapOn(IncidentScreen, find.text('Copy message').first);
    await waitFor(
      tester,
      () => copied.length == 2,
      what: 'the message draft on the clipboard',
    );
    // The first template, filled from this incident: Science Hall, the
    // two rooms done and the three technicians.
    final message = copied.last;
    expect(message, startsWith('AV status update'));
    expect(message, contains('- Science Hall: '));
    expect(message, contains('Rooms restored: 2'));
    expect(message, contains('Technicians responding: 3'));
    expect(message, isNot(contains('{{')), reason: 'every field is filled');
    await waitFor(
      tester,
      () => services.incident.current!.timeline.any(
        (e) => e.kind == TimelineKind.message,
      ),
      what: 'the copied message in the timeline',
    );

    await tapOn(
      IncidentScreen,
      find.widgetWithText(OutlinedButton, 'Close incident').first,
    );
    await waitFor(
      tester,
      () => find.byType(ConfirmDialog).evaluate().isNotEmpty,
      what: 'the close confirmation',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(ConfirmDialog),
        matching: find.text('Close incident'),
      ),
    );
    await tester.pump();
    await waitFor(
      tester,
      () =>
          !services.incident.hasOpenIncident &&
          services.incident.history.any(
            (i) => i.id == opened.id && i.state == IncidentState.closed,
          ),
      what: 'the incident to close',
    );

    // 6. Export the after-action report from History.
    await goTo(AppDestination.history, HistoryScreen);
    await expectCaption('History');
    await tapOn(
      HistoryScreen,
      find
          .descendant(
            of: find.byType(DataTable),
            matching: find.byType(TextButton),
          )
          .first,
    );
    await waitFor(
      tester,
      () => find.text('Back to all incidents').evaluate().isNotEmpty,
      what: 'the incident detail',
    );
    expect(
      find.text('Detection rule, confirmed by the commander'),
      findsOneWidget,
    );
    if (checkPage != null) await _check(HistoryScreen, 'History', checkPage);
    final closed = services.incident.history.firstWhere(
      (i) => i.id == opened.id,
    );
    for (final format in AfterActionFormat.values) {
      await _export(closed, format);
    }
    await tester.runAsync(() async {
      await for (final f in reports.list()) {
        if (f is File) {
          exports[f.uri.pathSegments.last] = await f.readAsString();
        }
      }
    });
    final md =
        exports[HistoryFormat.fileName(closed, AfterActionFormat.markdown)];
    final rooms =
        exports[HistoryFormat.fileName(closed, AfterActionFormat.roomWorkCsv)];
    final timeline =
        exports[HistoryFormat.fileName(closed, AfterActionFormat.timelineCsv)];
    expect(exports, hasLength(3));
    expect(md, startsWith('# After-action report'));
    expect(md, contains('Science Hall'));
    expect(md, contains('2 done'));
    expect(rooms, startsWith('building,room,outcome,technician'));
    // One row per room of the incident, the two done rooms marked Done.
    final roomRows = rooms!.trim().split('\n').skip(1).toList();
    expect(roomRows, hasLength(closed.roomWork.length));
    expect(roomRows.every((l) => l.startsWith('Science Hall,')), isTrue);
    expect(roomRows.where((l) => l.contains(',Done,')), hasLength(2));
    // Technician labels may be names: the export numbers them instead.
    expect(rooms, isNot(contains('Tech ')));
    expect(md, isNot(contains('Tech ')));
    expect(timeline, startsWith('time,minutes_from_opening,kind,event'));
    // Typing the count and pressing Enter records it once.
    expect(
      'Technicians on duty: 3.'.allMatches(timeline!).length,
      1,
      reason: 'the technician count is recorded once',
    );
    // Every step of the walk is in the timeline, in order.
    final steps = [
      'Detection,',
      'Confirmed by the commander',
      'Plan made:',
      ': done.',
      ': done.',
      'Plan made:',
      'Message,',
      'from Active to Closed',
    ];
    var from = 0;
    for (final step in steps) {
      final at = timeline.indexOf(step, from);
      expect(at, isNonNegative, reason: 'the timeline has "$step" in order');
      from = at + step.length;
    }

    _checkNothingLeaks();
    expect(said, isNotEmpty, reason: 'the shell announced the changes');
    expect(tester.takeException(), isNull);
  }

  /// Scrolls the page of type [page] back to its top, so no control sits
  /// half under the edge of the scroll view, then runs [check].
  Future<void> _check(
    Type page,
    String name,
    Future<void> Function(String page) check,
  ) async {
    tester.state<ScrollableState>(pageScrollable(page)).position.jumpTo(0);
    await tester.pump();
    await check(name);
  }

  Future<void> _advanceAndPoll(Duration by) async {
    mocks.sim.advance(by);
    await tester.runAsync(_services.monitor.pollNow);
    await tick(tester);
  }

  Future<void> _checkBoard() async {
    final status = _services.status;
    final sci = status.countsFor('sci');
    expect(sci.offline, greaterThan(0));
    expect(find.widgetWithText(Heading, 'Status'), findsOneWidget);
    // The page builds lazily: scroll to the buildings table.
    await tester.scrollUntilVisible(
      find.textContaining('Science Hall'),
      300,
      scrollable: pageScrollable(StatusScreen),
      maxScrolls: 100,
    );
    expect(find.text('Buildings by impact'), findsOneWidget);
    // Science Hall heads the table, sorted by offline devices, with its
    // offline count in the Offline column.
    final table = tester.widget<DataTable>(
      find.descendant(
        of: find.byType(BuildingImpactSection),
        matching: find.byType(DataTable),
      ),
    );
    final top = table.rows.first;
    expect((top.key! as ValueKey<Object>).value, 'sci');
    expect((top.cells[0].child as Text).data, contains('Science Hall'));
    expect((top.cells[1].child as Text).data, '${sci.offline}');
    // Other buildings keep working.
    final others = status.countsByBuilding.entries
        .where((e) => e.key != 'sci')
        .fold(0, (n, e) => n + e.value.offline);
    expect(others, lessThan(sci.offline));
  }

  Future<void> _planForThree() async {
    final incident = _services.incident;
    final count = find.widgetWithText(TextField, 'Technicians on duty');
    await tester.scrollUntilVisible(
      count,
      300,
      scrollable: pageScrollable(IncidentScreen),
      maxScrolls: 200,
    );
    await tester.enterText(count, '3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await waitFor(
      tester,
      () => incident.current?.technicians.length == 3,
      what: 'three technicians',
    );
    await tapOn(
      IncidentScreen,
      find.widgetWithText(FilledButton, 'Plan').first,
    );
    await waitFor(
      tester,
      () => incident.plans?.current != null,
      what: 'the first plan',
    );
  }

  Set<String> _doneRooms() => {
    for (final e in _services.incident.current!.roomWork.entries)
      if (e.value.state == RoomWorkState.done) e.key,
  };

  /// Taps the [index]th room's Done on the board and waits for [done]
  /// rooms to be done.
  Future<void> _markDone(int index, {required int done}) async {
    await tapOn(
      IncidentScreen,
      find.widgetWithText(OutlinedButton, 'Done').at(index),
    );
    await waitFor(
      tester,
      () => _doneRooms().length == done,
      what: '$done rooms marked done',
    );
  }

  /// Exports [incident]'s report as [format] through the History
  /// dialog, saved in [reports] under the suggested name.
  Future<void> _export(Incident incident, AfterActionFormat format) async {
    final name = HistoryFormat.fileName(incident, format);
    await tapOn(
      HistoryScreen,
      find.widgetWithText(FilledButton, 'Export after-action report'),
    );
    await waitFor(
      tester,
      () => find.text('Save as file...').evaluate().isNotEmpty,
      what: 'the export dialog',
    );
    await tester.tap(find.text(HistoryFormat.formatLabel(format)));
    await tester.pump();
    await tester.tap(find.text('Save as file...'));
    await tester.pump();
    await waitFor(
      tester,
      () =>
          find.byType(AlertDialog).evaluate().isEmpty &&
          find.text('Report saved as $name.').evaluate().isNotEmpty,
      what: 'the ${format.name} report to save',
    );
  }

  /// Nothing copied, announced or exported, and no schedule entry the app
  /// keeps, holds a demo secret or a schedule's person name or event title.
  void _checkNothingLeaks() {
    final schedule = mocks.sim.campus.schedule;
    expect(schedule, isNotEmpty);
    final kept = _services.schedule.latest!.entries;
    expect(kept, isNotEmpty);
    final texts = <String, String>{
      for (final (i, c) in copied.indexed) 'clipboard ${i + 1}': c,
      for (final (i, s) in said.indexed) 'announcement ${i + 1}': s,
      ...exports,
      'the schedule the app keeps': jsonEncode([
        for (final e in kept) e.toJson(),
      ]),
    };
    expect(texts.keys.where((k) => k.startsWith('clipboard')), hasLength(2));
    for (final MapEntry(key: where, value: text) in texts.entries) {
      final leak = findLeak(
        text,
        secrets: DemoMode.secrets().values,
        personNames: [for (final e in schedule) e.instructorName],
        eventTitles: [for (final e in schedule) e.title],
      );
      expect(leak, isNull, reason: '$where must not contain $leak');
    }
  }

  /// Stops the app and the mocks and deletes the temp folder.
  ///
  /// Not inside runAsync alone: the incident service's queue may end in
  /// work started by a tap, in the test's fake-async zone, which only runs
  /// when the test pumps. Alternate real time and pumps instead.
  ///
  /// The mocks and the temp folder are cleaned up even when shutting the
  /// app down fails; that failure is then thrown.
  Future<void> close() async {
    try {
      await pumpUntilComplete(
        tester,
        controller.shutdown(),
        what: 'the app to shut down',
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await mocks.close();
        await temp.delete(recursive: true);
      });
      controller.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    }
  }
}
