import 'dart:io';
import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart' show AdrApp;
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_logic.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';

/// The desktop window sizes the screen is tested at.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The in-app text sizes the screen is tested at.
const List<double> textScales = [1.0, 2.0];

/// A theme variant to test.
typedef ThemeVariant = ({String name, ThemeMode mode, bool highContrast});

/// Light, dark, and both high-contrast themes.
const List<ThemeVariant> themeVariants = [
  (name: 'light', mode: ThemeMode.light, highContrast: false),
  (name: 'dark', mode: ThemeMode.dark, highContrast: false),
  (name: 'light high contrast', mode: ThemeMode.light, highContrast: true),
  (name: 'dark high contrast', mode: ThemeMode.dark, highContrast: true),
];

/// Sets the test window to [size] logical pixels.
void setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps a few frames without waiting for endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Readable contrast and labelled, large enough tap targets (WCAG 1.4.3,
/// 2.5.8, 4.1.2).
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
}

/// 10:00 local on the test day.
final DateTime incidentStart = DateTime(2026, 12, 23, 10);

/// A secret the GVE source signs in with. It must never reach the screen
/// or the clipboard.
const String testSecret = 'gve-pass-Zq81x';

/// The incident screen over real state objects and fake sources.
class IncidentHarness {
  IncidentHarness._(
    this.app,
    this.gve,
    this.prefs,
    this.navigation,
    this.clipboard,
    this.announcements,
  );

  /// The composition root.
  final AppServices app;

  /// The fake GVE source.
  final FakeDeviceSource gve;

  /// The UI preferences.
  final UiPrefs prefs;

  /// The shell navigation.
  final ShellNavigation navigation;

  /// Everything copied, oldest first.
  final List<String> clipboard;

  /// Batched announcements.
  final List<String> announcements;

  /// Stops every service. Call at the end of each test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await app.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Science Hall 101-106 and Library 101-104 each have one projector.
/// [offline] native IDs report offline.
Future<IncidentHarness> pumpIncident(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
  Set<String> offline = const {'s101', 's102', 's103', 's104', 'l101', 'l102'},
  Duration recoveryHold = const Duration(minutes: 1),
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final epoch = tester.binding.clock.now();
  final clock = Clock(
    () => incidentStart.add(tester.binding.clock.now().difference(epoch)),
  );
  final gve = FakeDeviceSource('gve', clock: clock.now);
  for (var n = 101; n <= 106; n++) {
    gve.devices['s$n'] = 'SCI $n';
  }
  for (var n = 101; n <= 104; n++) {
    gve.devices['l$n'] = 'LIB $n';
  }
  for (final id in offline) {
    gve.states[id] = ObservedState.offline;
  }
  final store = MemoryLocalStore();
  await store.saveConfig(testCampus(sources: [gveConfig()]));
  final secrets = MemorySecretStore({SecretKeys.source('gve'): testSecret});
  final app = await AppServices.forTesting(
    store: store,
    secrets: secrets,
    registry: fakeRegistry(devices: {'gve': gve}),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: clock,
  );
  await app.start();
  final prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  final nav = ShellNavigation(AppDestination.incident);
  final copied = <String>[];
  final said = <String>[];
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<UiPrefs>.value(value: prefs),
        ...app.providers(),
      ],
      child: AdrApp(
        prefs: prefs,
        status: app.status,
        navigation: nav,
        announcementSink: said.add,
        pages: {
          AppDestination.incident: (_) => IncidentScreen(
            clipboardWriter: (text) async => copied.add(text),
            recoveryHold: recoveryHold,
          ),
        },
      ),
    ),
  );
  await settle(tester);
  return IncidentHarness._(app, gve, prefs, nav, copied, said);
}

/// The page's main scroll view.
Finder pageScrollable() => find
    .descendant(
      of: find.byType(IncidentScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

/// Scrolls the page until [finder] is on screen.
///
/// It jumps rather than drags, so a multi-line text field under the
/// pointer cannot take the drag.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  // A `.first` or `.last` with nothing to pick throws; that is "not shown".
  bool shown() {
    try {
      return finder.hitTestable().evaluate().isNotEmpty;
    } on StateError {
      return false;
    }
  }

  if (shown()) return;
  final position = tester.state<ScrollableState>(pageScrollable()).position;
  // Start from the top and scroll down. Widgets in the list's cache area
  // are found but not on screen, so only a hit-testable match counts.
  position.jumpTo(0);
  await settle(tester);
  for (var i = 0; i < 400 && !shown(); i++) {
    if (position.pixels >= position.maxScrollExtent) {
      // The list may re-estimate its extent; give it a frame.
      await settle(tester);
      if (position.pixels >= position.maxScrollExtent) break;
    }
    position.jumpTo(math.min(position.pixels + 150, position.maxScrollExtent));
    await tester.pump();
  }
  expect(shown(), isTrue, reason: 'scrolled the page to find $finder');
  await tester.ensureVisible(finder.hitTestable().first);
  await tester.pump();
}

/// Scrolls [finder] into view and taps it.
Future<void> tapIn(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder.hitTestable().first);
  await settle(tester);
}

/// The button (of any Material kind) whose label reads [text].
Finder button(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

/// Sets the technicians on duty through the count field.
Future<void> setTechnicians(WidgetTester tester, int count) async {
  final field = find.widgetWithText(TextField, 'Technicians on duty');
  await reveal(tester, field);
  await tester.enterText(field, '$count');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await settle(tester);
}

/// The labels of the incident's state-change buttons, in order.
List<String> transitionButtons() {
  const names = {
    'Confirm incident',
    'Mark active again',
    'Mark recovering',
    'Close incident',
  };
  return [
    for (final b
        in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate())
      for (final t
          in find
              .descendant(
                of: find.byWidget(b.widget),
                matching: find.byType(Text),
              )
              .evaluate()
              .map((e) => (e.widget as Text).data))
        if (names.contains(t)) t!,
  ];
}

/// The transition button labels the screen offers for [state].
List<String> transitionLabelsFor(IncidentState state) => [
  for (final next in allowedTransitions(state)) transitionLabel(state, next),
];

/// Fails if [text] holds the test secret, a source address, or a
/// technician-style label other than [techLabels].
void expectNoSecretsOrNames(String text, {required Set<String> techLabels}) {
  expect(text, isNot(contains(testSecret)));
  expect(text, isNot(contains('gve.example.edu')));
  expect(text.toLowerCase(), isNot(contains('password')));
  for (final m in RegExp(r'Tech \d+').allMatches(text)) {
    expect(techLabels, contains(m.group(0)));
  }
}

/// [finder] limited to the incident page (not the navigation rail).
Finder onPage(Finder finder) =>
    find.descendant(of: find.byType(IncidentScreen), matching: finder);

/// Lets polling run (in test time) until detection offers an incident,
/// at most ten minutes.
Future<void> waitForSuggestion(WidgetTester tester, IncidentHarness h) async {
  for (var i = 0; i < 20 && h.app.incident.suggestion == null; i++) {
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
  }
}

/// Whether the primary focus is inside (or on) a widget [finder] finds.
bool hasFocus(WidgetTester tester, Finder finder) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  final targets = finder.evaluate().toSet();
  if (targets.contains(ctx)) return true;
  var found = false;
  ctx.visitAncestorElements((e) {
    if (targets.contains(e)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Presses Tab until [target] has focus; fails after [limit] presses.
Future<int> tabTo(WidgetTester tester, Finder target, {int limit = 60}) async {
  for (var i = 1; i <= limit; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (hasFocus(tester, target)) return i;
  }
  fail('Tab never reached $target');
}
