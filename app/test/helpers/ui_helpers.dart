// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'dart:io';

import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/shell_models.dart';
import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/fakes.dart';

/// A fixed local time for the status bar: 10:05:31.
final DateTime fixedNow = DateTime(2026, 3, 9, 10, 5, 31);

/// The desktop window sizes every screen is tested at.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The in-app text sizes every screen is tested at.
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

/// A status model with live data and an active incident, so the whole
/// status bar is on screen.
SimpleShellStatus busyStatus() => SimpleShellStatus(
  freshness: FreshnessState.live,
  lastUpdated: fixedNow,
  openIncident: OpenIncidentSummary(
    state: IncidentState.active,
    since: DateTime(2026, 3, 9, 10, 5),
    roomsAffected: 23,
  ),
);

/// What [pumpApp] built.
class PumpedApp {
  PumpedApp(
    this.prefs,
    this.status,
    this.navigation,
    this.announcements,
    this.services,
  );

  /// The preferences in use.
  final UiPrefs prefs;

  /// The status model in use.
  final SimpleShellStatus status;

  /// The shell's navigation.
  final ShellNavigation navigation;

  /// Batched announcements sent so far.
  final List<String> announcements;

  /// The app state the real screens read, with `withAppState`: the test
  /// campus over one fake GVE source, not started. Disposed when the test
  /// ends.
  final AppServices? services;
}

/// Opens the app state for [pumpApp]: the fictional test campus with one
/// fake GVE source (Science Hall 101 to 106) and an in-memory store, with
/// the clock fixed at [fixedNow].
Future<AppServices> openPumpAppServices() async {
  final gve = FakeDeviceSource('gve', clock: () => fixedNow);
  for (var n = 101; n <= 106; n++) {
    gve.devices['s$n'] = 'SCI $n';
  }
  final store = MemoryLocalStore();
  await store.saveConfig(testCampus(sources: [gveConfig()]));
  return AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore({SecretKeys.source('gve'): 'test-only-pass'}),
    registry: fakeRegistry(devices: {'gve': gve}),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: Clock.fixed(fixedNow),
  );
}

/// Pumps the whole app at [size] with [textScale], in [theme].
///
/// The shell's status bar shows [status]. With [withAppState], the app
/// state from [openPumpAppServices] is provided too, so the real screens
/// (the setup wizard included) find every provider they need; the shell
/// then takes the open incident from that state, not from [status]. The
/// app is taken down and its services disposed when the test ends.
Future<PumpedApp> pumpApp(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
  SimpleShellStatus? status,
  UiPrefs? prefs,
  bool showSetup = false,
  bool use24Hour = true,
  bool withAppState = false,
}) async {
  // Set the clock format first: the size change below makes the root
  // MediaQuery re-read the platform values.
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = use24Hour;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final p =
      prefs ??
      (UiPrefs()
        ..themeMode = theme.mode
        ..highContrast = theme.highContrast
        ..textScale = textScale);
  final s = status ?? busyStatus();
  final nav = ShellNavigation();
  final said = <String>[];
  final services = withAppState ? await openPumpAppServices() : null;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    if (services != null) {
      await pumpUntilDone(tester, services.dispose(), what: 'the app services');
    }
    nav.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...appProviders(prefs: p),
        ...?services?.providers(),
      ],
      child: AdrApp(
        prefs: p,
        status: s,
        navigation: nav,
        showSetup: showSetup,
        announcementSink: said.add,
      ),
    ),
  );
  await settle(tester);
  return PumpedApp(p, s, nav, said, services);
}

/// Pumps frames until [future] completes, so work that waits on the test
/// clock can finish. In widget tests [AppServices.dispose] completes only
/// while frames are pumped. Fails after [max] frames, naming [what].
Future<void> pumpUntilDone(
  WidgetTester tester,
  Future<void> future, {
  String what = 'the work',
  int max = 200,
}) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  future.then(
    (_) => done = true,
    onError: (Object e, StackTrace s) {
      error = e;
      stack = s;
      done = true;
    },
  );
  for (var i = 0; i < max && !done; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  if (!done) fail('Waiting for $what did not finish.');
  if (error case final e?) Error.throwWithStackTrace(e, stack!);
}

/// Pumps a few frames without waiting for endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Wraps [child] in a themed [MaterialApp] for widget tests.
Widget themed(
  Widget child, {
  ThemeData? theme,
  double textScale = 1.0,
  bool scroll = true,
}) => MaterialApp(
  theme: theme,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: scroll ? SingleChildScrollView(child: child) : child,
      ),
    ),
  ),
);

/// Readable contrast and labelled, large enough tap targets (WCAG 1.4.3,
/// 2.5.8, 4.1.2).
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
}

/// Pumps a frame after marking every render object's semantics dirty.
///
/// Use it after `jumpTo` and before a tap-target check. After a jump only
/// the viewport's semantics are rebuilt, so a section that was already
/// partly on screen keeps the clip from the previous position, and the
/// controls near its old edge are measured cut.
Future<void> pumpWithFreshSemantics(WidgetTester tester) async {
  void mark(RenderObject object) {
    object
      ..markNeedsSemanticsUpdate()
      ..visitChildren(mark);
  }

  for (final view in tester.binding.renderViews) {
    mark(view);
  }
  await tester.pump();
}

/// Shows [destination] by selecting it in the navigation rail.
Future<void> goTo(WidgetTester tester, AppDestination destination) async {
  final rail = find.byType(NavigationRail);
  final label = find.descendant(
    of: rail,
    matching: find.text(destination.label),
  );
  await tester.ensureVisible(label);
  await tester.pump();
  await tester.tap(label);
  await settle(tester);
}
