import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_actions.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

// The shared test helpers are copied here (setSize, settle, the theme
// variants and expectAccessible) so this folder does not depend on files
// other screens are changing at the same time.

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

/// "Now" for every rooms test: 10:00 local on a weekday.
final DateTime roomsNow = DateTime(2026, 12, 23, 10);

/// One device a [ScriptedSource] reports.
typedef ScriptedDevice = ({
  String nativeId,
  String name,
  String? roomHint,
  String? ip,
  String? mac,
  ObservedState state,
});

/// A device source that reports a fixed list of devices.
final class ScriptedSource implements DeviceSource {
  ScriptedSource(this.id, this.kind, this.devices);

  @override
  final String id;

  @override
  final SourceKind kind;

  /// What the source reports.
  final List<ScriptedDevice> devices;

  @override
  Future<SourceSnapshot> poll() async => SourceSnapshot(
    sourceId: id,
    fetchedAt: roomsNow,
    identities: [
      for (final d in devices)
        DeviceIdentity(
          sourceId: id,
          kind: kind,
          nativeId: d.nativeId,
          name: d.name,
          roomHint: d.roomHint,
          ip: d.ip,
          mac: d.mac,
          deviceType: 'Projector',
          model: 'PJ-100',
        ),
    ],
    observations: [
      for (final d in devices)
        Observation(
          sourceId: id,
          nativeId: d.nativeId,
          state: d.state,
          observedAt: roomsNow.subtract(const Duration(seconds: 30)),
          detail: d.state == ObservedState.offline ? 'No response' : null,
        ),
    ],
    health: SourceHealth(
      sourceId: id,
      status: SourceStatus.ok,
      lastAttempt: roomsNow,
      lastSuccess: roomsNow,
    ),
  );

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {}
}

/// A schedule source with fixed bookings for today.
final class ScriptedSchedule implements ScheduleSource {
  ScriptedSchedule(this.id, this.entries);

  @override
  final String id;

  /// Today's bookings.
  final List<ScheduleEntry> entries;

  /// When set, every scripted schedule fails to read with it. Reset after
  /// each test by [testRooms].
  static SourceException? failAll;

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) async {
    final f = failAll;
    if (f != null) throw f;
    return entries;
  }

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Future<void> close() async {}
}

ScriptedDevice _dev(
  String nativeId,
  String name, {
  String? room,
  String? ip,
  String? mac,
  ObservedState state = ObservedState.online,
}) => (
  nativeId: nativeId,
  name: name,
  roomHint: room,
  ip: ip,
  mac: mac,
  state: state,
);

/// The fictional campus: Science Hall (SCI) and Library (LIB), rooms 101
/// to 106 in each; SCI 101 has a switched PDU.
AppConfig roomsCampus() => AppConfig(
  campus: Campus(
    name: 'Tallowmere University',
    center: const GeoPoint(45.0, -120.0),
    shopLocations: const [
      NamedPlace(id: 'shop', label: 'AV shop', point: GeoPoint(45.0, -120.0)),
    ],
  ),
  buildings: [
    Building(
      id: 'sci',
      name: 'Science Hall',
      acronym: 'SCI',
      entrance: const GeoPoint(45.001, -120.0),
    ),
    Building(
      id: 'lib',
      name: 'Library',
      acronym: 'LIB',
      entrance: const GeoPoint(45.0, -120.002),
    ),
  ],
  rooms: [
    for (final b in ['sci', 'lib'])
      for (var n = 101; n <= 106; n++)
        Room(
          id: '$b-$n',
          buildingId: b,
          number: '$n',
          hasSwitchedPdu: b == 'sci' && n == 101,
        ),
  ],
  sources: [
    SourceConfig(
      id: 'gve',
      kind: SourceKind.gve,
      label: 'GVE (test)',
      baseUrl: Uri.parse('https://gve.example.edu'),
      secretRef: SecretKeys.source('gve'),
    ),
    SourceConfig(
      id: 'nd',
      kind: SourceKind.netdisco,
      label: 'NetDisco (test)',
      baseUrl: Uri.parse('https://netdisco.example.edu'),
      secretRef: SecretKeys.source('nd'),
    ),
    SourceConfig(
      id: 'sched',
      kind: SourceKind.scheduleFile,
      label: 'Schedule file (test)',
    ),
  ],
);

/// GVE: three rooms' projectors, one with an unknown room name and one
/// with a misspelt building (a low-confidence match).
ScriptedSource gveSource() => ScriptedSource('gve', SourceKind.gve, [
  _dev(
    'g101',
    'SCI 101 Projector',
    room: 'SCI 101',
    ip: '10.40.11.101',
    mac: '00:05:A6:00:01:01',
    state: ObservedState.offline,
  ),
  _dev('g102', 'SCI 102 Projector', room: 'SCI 102', ip: '10.40.11.102'),
  _dev('g103', 'LIB 103 Projector', room: 'LIB 103', ip: '10.40.12.103'),
  _dev('gx', 'Annex Display', room: 'Annex Hall 9', ip: '10.40.99.9'),
  _dev('gl', 'Hall Projector', room: 'Sciense Hall 105', ip: '10.40.11.105'),
]);

/// NetDisco: two IP-only records that share addresses with GVE devices.
ScriptedSource netdiscoSource() => ScriptedSource('nd', SourceKind.netdisco, [
  _dev('n1', 'host-a', ip: '10.40.11.101'),
  _dev('n2', 'host-b', ip: '10.40.11.102'),
]);

/// A lecture in SCI 101 from 09:30 to 10:50, a booking at a location no
/// room matches and one at a misspelt location (a low-confidence match).
ScriptedSchedule scheduleSource() => ScriptedSchedule('sched', [
  ScheduleEntry(
    sourceId: 'sched',
    locationText: 'SCI 101',
    start: DateTime(2026, 12, 23, 9, 30),
    end: DateTime(2026, 12, 23, 10, 50),
    eventType: 'Lecture',
    headcount: 40,
  ),
  ScheduleEntry(
    sourceId: 'sched',
    locationText: 'Old Gym 2',
    start: DateTime(2026, 12, 23, 13),
    end: DateTime(2026, 12, 23, 14),
    eventType: 'Exam',
  ),
  ScheduleEntry(
    sourceId: 'sched',
    locationText: 'Sciense Hall 104',
    start: DateTime(2026, 12, 23, 11),
    end: DateTime(2026, 12, 23, 12),
    eventType: 'Seminar',
    headcount: 12,
  ),
]);

/// The app services over the scripted sources, started.
Future<AppServices> openRoomsApp() async {
  final store = MemoryLocalStore();
  await store.saveConfig(roomsCampus());
  final sources = {'gve': gveSource(), 'nd': netdiscoSource()};
  final registry = SourceRegistry(
    secrets: MemorySecretStore(),
    deviceFactories: {
      for (final kind in [SourceKind.gve, SourceKind.netdisco])
        kind: (config, _) => sources[config.id]!,
    },
    scheduleFactories: {
      SourceKind.scheduleFile: (config, _) => scheduleSource(),
    },
  );
  final app = await AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: registry,
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: Clock.fixed(roomsNow),
  );
  await app.start();
  return app;
}

final List<RoomsApp> _open = [];

/// A widget test over [pumpRooms]. The app is closed at the end of the
/// test body, even when the body fails, because its timers must stop
/// inside the test's fake clock.
void testRooms(
  String description,
  Future<void> Function(WidgetTester tester) body, {
  bool? skip,
}) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      ScriptedSchedule.failAll = null;
      for (final r in [..._open]) {
        await tester.pumpWidget(const SizedBox());
        await r.app.dispose();
        await tester.pump(const Duration(seconds: 1));
      }
      _open.clear();
    }
  }, skip: skip);
}

/// What [pumpRooms] built.
class RoomsApp {
  RoomsApp(this.app, this.prefs, this.announcements, this.navigation);

  /// The services and state.
  final AppServices app;

  /// Display preferences.
  final UiPrefs prefs;

  /// Batched announcements.
  final List<String> announcements;

  /// The shell's navigation, for requests from other pages.
  final ShellNavigation navigation;
}

/// Pumps the whole app over [openRoomsApp] on the Rooms & devices page.
Future<RoomsApp> pumpRooms(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final app = await openRoomsApp();
  await drain(tester);
  final prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  final said = <String>[];
  final nav = ShellNavigation(AppDestination.rooms);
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
      ),
    ),
  );
  await settle(tester);
  final pumped = RoomsApp(app, prefs, said, nav);
  _open.add(pumped);
  return pumped;
}

/// Lets the services finish their queued work.
Future<void> drain(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Opens the filter drop-down labelled [label] and picks [option].
Future<void> chooseFilter(
  WidgetTester tester,
  String label,
  String option,
) async {
  final dropdown = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField),
  );
  await tester.ensureVisible(dropdown.first);
  await tester.tap(dropdown.first);
  await settle(tester);
  await tester.tap(find.text(option).last);
  await settle(tester);
}

/// Shows the tab whose label starts with [label]: "Rooms", "Devices" or
/// "Review queue".
Future<void> openTab(WidgetTester tester, String label) async {
  final tab = find.descendant(
    of: find.byType(TabBar),
    matching: find.textContaining(label),
  );
  await tester.ensureVisible(tab);
  await settle(tester);
  await tester.tap(tab);
  await settle(tester);
}

/// Scrolls the list inside the widget of type [inside] (the review queue,
/// a room or a device detail) from the top until [finder] is built and on
/// screen. Lists build lazily, so off-screen rows are not in the tree.
Future<void> reveal(
  WidgetTester tester,
  Finder finder, {
  required Type inside,
}) async {
  final scrollable = find
      .descendant(of: find.byType(inside), matching: find.byType(Scrollable))
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await settle(tester);
  while (finder.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent) {
    position.jumpTo(
      (position.pixels + 200).clamp(0, position.maxScrollExtent).toDouble(),
    );
    await settle(tester);
  }
  if (finder.evaluate().isNotEmpty) {
    await tester.ensureVisible(finder.first);
    await settle(tester);
  }
}

/// Scrolls the review queue until [finder] is built and on screen.
Future<void> revealInQueue(WidgetTester tester, Finder finder) =>
    reveal(tester, finder, inside: ReviewQueue);

/// Pumps only the Rooms & devices page over [openRoomsApp], with
/// [reviewActions] in place of the state-backed ones.
Future<RoomsApp> pumpRoomsScreen(
  WidgetTester tester, {
  required ReviewActions Function(AppServices app) reviewActions,
  Size size = const Size(1280, 800),
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final app = await openRoomsApp();
  await drain(tester);
  final nav = ShellNavigation(AppDestination.rooms);
  await tester.pumpWidget(
    MultiProvider(
      providers: app.providers(),
      child: MaterialApp(
        home: Scaffold(body: RoomsScreen(reviewActions: reviewActions(app))),
      ),
    ),
  );
  await settle(tester);
  final pumped = RoomsApp(app, UiPrefs(), <String>[], nav);
  _open.add(pumped);
  return pumped;
}
