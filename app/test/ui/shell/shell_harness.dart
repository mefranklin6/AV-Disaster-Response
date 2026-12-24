// Shared set-up for the shell and start-up tests: the real state objects
// over fake sources, and simple stand-in pages so the shell is tested on
// its own.

import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/desktop/desktop_integration.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/shell/app_shell.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/window_caption.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../helpers/ui_helpers.dart';
import '../../services/fakes.dart';

export '../../helpers/ui_helpers.dart'
    show
        ThemeVariant,
        desktopSizes,
        expectAccessible,
        setSize,
        settle,
        textScales,
        themeVariants;

/// 10:00 local on the test day.
final DateTime shellStart = DateTime(2026, 12, 23, 10);

/// A secret the fake GVE source signs in with. It must never reach the
/// screen.
const String shellSecret = 'gve-pass-Kp42w';

/// A clock that starts at [shellStart] and follows the test's fake time.
Clock testClock(WidgetTester tester) {
  final epoch = tester.binding.clock.now();
  return Clock(
    () => shellStart.add(tester.binding.clock.now().difference(epoch)),
  );
}

/// The app state over one fake GVE source: Science Hall 101-106, with
/// [offline] native IDs reporting offline. With [configured] false the
/// campus is empty, as on a first run.
Future<
  ({AppServices app, FakeDeviceSource gve, HeadlessDesktopIntegration desktop})
>
openTestServices(
  Clock clock, {
  Set<String> offline = const {'s101', 's102', 's103'},
  bool configured = true,
  bool holdFirstPoll = false,
}) async {
  final gve = FakeDeviceSource('gve', clock: clock.now);
  for (var n = 101; n <= 106; n++) {
    gve.devices['s$n'] = 'SCI $n';
  }
  for (final id in offline) {
    gve.states[id] = ObservedState.offline;
  }
  if (holdFirstPoll) gve.holdPolls();
  final store = MemoryLocalStore();
  await store.saveConfig(
    configured ? testCampus(sources: [gveConfig()]) : AppConfig(),
  );
  final desktop = HeadlessDesktopIntegration();
  final app = await AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore({SecretKeys.source('gve'): shellSecret}),
    registry: fakeRegistry(devices: {'gve': gve}),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    desktop: desktop,
    clock: clock,
  );
  return (app: app, gve: gve, desktop: desktop);
}

/// A stand-in page: the level 1 heading named after [d], some text and
/// one button, so focus and headings can be checked without the real
/// screens.
Widget standInPage(AppDestination d, ShellNavigation navigation) => ScreenBody(
  title: d.label,
  headingFocusNode: navigation.headingFocusNode(d),
  children: [
    Text('The ${d.label} page.'),
    const SizedBox(height: 8),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        onPressed: () {},
        child: Text('Action on ${d.label}'),
      ),
    ),
  ],
);

/// Stand-in pages for every destination.
Map<AppDestination, DestinationBuilder> standInPages(
  ShellNavigation navigation,
) => {
  for (final d in AppDestination.values) d: (_) => standInPage(d, navigation),
};

/// The shell over real state objects.
class ShellHarness {
  ShellHarness._(
    this.app,
    this.gve,
    this.desktop,
    this.prefs,
    this.navigation,
    this.caption,
    this.announcements,
  );

  /// The composition root.
  final AppServices app;

  /// The fake GVE source.
  final FakeDeviceSource gve;

  /// The fake tray.
  final HeadlessDesktopIntegration desktop;

  /// The UI preferences.
  final UiPrefs prefs;

  /// The shell's navigation.
  final ShellNavigation navigation;

  /// The window caption, remembered only.
  final WindowCaption caption;

  /// Batched announcements.
  final List<String> announcements;

  /// Stops every service. Call at the end of each test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await app.dispose();
    navigation.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Pumps [AdrApp] over real state objects with stand-in pages (or the real
/// screens with [realPages]).
Future<ShellHarness> pumpShell(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
  Set<String> offline = const {'s101', 's102', 's103'},
  bool demoMode = false,
  VoidCallback? onLeaveDemo,
  VoidCallback? onTryDemo,
  bool holdFirstPoll = false,
  bool configured = true,
  bool showSetup = false,
  bool realPages = false,
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final opened = await openTestServices(
    testClock(tester),
    offline: offline,
    configured: configured,
    holdFirstPoll: holdFirstPoll,
  );
  final app = opened.app;
  await app.start();
  final prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  final nav = ShellNavigation();
  final caption = WindowCaption();
  final said = <String>[];
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...appProviders(prefs: prefs),
        ...app.providers(),
      ],
      child: AdrApp(
        prefs: prefs,
        status: app.status,
        navigation: nav,
        announcementSink: said.add,
        demoMode: demoMode,
        onLeaveDemo: onLeaveDemo,
        onTryDemo: onTryDemo,
        showSetup: showSetup,
        windowCaption: caption,
        pages: realPages ? const {} : standInPages(nav),
      ),
    ),
  );
  await settle(tester);
  return ShellHarness._(
    app,
    opened.gve,
    opened.desktop,
    prefs,
    nav,
    caption,
    said,
  );
}

/// The focus node of the control that shows [text].
FocusNode focusOf(WidgetTester tester, Finder text) =>
    Focus.of(tester.element(text));

/// Presses Tab until [node] has focus; returns how many presses it took,
/// or null when it never did within [limit].
Future<int?> tabUntil(
  WidgetTester tester,
  FocusNode node, {
  int limit = 40,
}) async {
  for (var i = 1; i <= limit; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (node.hasPrimaryFocus) return i;
  }
  return null;
}
