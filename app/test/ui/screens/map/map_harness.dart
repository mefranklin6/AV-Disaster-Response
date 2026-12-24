import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart' show AdrApp;
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:av_disaster_response/ui/screens/map/map_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';

// The shared test helpers are copied here so these tests do not depend on
// files other work is changing.

/// The desktop window sizes the page is tested at.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The in-app text sizes the page is tested at.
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

/// 10:00 local time, when every test starts.
final DateTime mapStart = DateTime(2026, 3, 9, 10);

/// A square building outline of about 50 m around [lat], [lon].
List<GeoPoint> square(double lat, double lon, [double d = 0.0003]) => [
  GeoPoint(lat - d, lon - d),
  GeoPoint(lat - d, lon + d),
  GeoPoint(lat + d, lon + d),
  GeoPoint(lat + d, lon - d),
];

/// The fictional campus: Science Hall, Library and Arts Annex (no
/// devices), each with an outline.
AppConfig mapCampus({List<SourceConfig> sources = const []}) {
  final base = testCampus(sources: sources);
  return AppConfig(
    campus: base.campus,
    buildings: [
      Building(
        id: 'sci',
        name: 'Science Hall',
        acronym: 'SCI',
        outline: square(45.002, -120.0),
        entrance: const GeoPoint(45.0017, -120.0),
      ),
      Building(
        id: 'lib',
        name: 'Library',
        acronym: 'LIB',
        outline: square(45.0, -120.003),
      ),
      Building(
        id: 'art',
        name: 'Arts Annex',
        acronym: 'ART',
        outline: square(44.998, -119.997),
      ),
    ],
    rooms: base.rooms,
    sources: sources,
  );
}

/// The GVE native IDs in Science Hall (`g101`..`g106`, rooms 101..106).
const List<String> sciDevices = [
  'g101',
  'g102',
  'g103',
  'g104',
  'g105',
  'g106',
];

/// The GVE native IDs in the Library (`l101`..`l104`).
const List<String> libDevices = ['l101', 'l102', 'l103', 'l104'];

/// A tile kit whose server is never reachable (or [client]), with tiles
/// [enabled] or off, caching in memory.
MapTiles testTiles({bool enabled = false, http.Client? client}) =>
    MapTiles.memory(
      initial: MapTileSettings(enabled: enabled),
      client:
          client ??
          MockClient((_) async => throw const SocketException('offline')),
    );

/// The real app services over fake sources, with the map page in the real
/// app shell.
class MapHarness {
  MapHarness._(this.tester);

  /// The tester.
  final WidgetTester tester;

  /// The time every service and source reads.
  DateTime now = mapStart;

  /// The services.
  late final AppServices app;

  /// The GVE source.
  late final FakeDeviceSource gve;

  /// The schedule source.
  late final FakeScheduleSource astra;

  /// The shell navigation.
  late final ShellNavigation navigation;

  /// Display preferences.
  late final UiPrefs prefs;

  /// The map tiles in use.
  late final MapTiles tiles;

  /// Batched announcements sent so far.
  final List<String> announcements = [];

  /// Sets [nativeIds] to [state], polls every source and shows the result.
  Future<void> set(Iterable<String> nativeIds, ObservedState state) async {
    for (final id in nativeIds) {
      gve.states[id] = state;
    }
    await poll();
  }

  /// Moves the clock a minute, polls and shows the result.
  Future<void> poll() async {
    now = now.add(const Duration(minutes: 1));
    await app.status.refresh();
    await settle(tester);
  }

  /// Unmounts the app and stops the services, so no timer is left.
  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await app.dispose();
    await tiles.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Pumps the whole app on the map page with the real state classes over
/// fake sources. Science Hall has six devices and the Library four.
Future<MapHarness> pumpMap(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
  MapTiles? tiles,
  Map<String, List<ScheduleEntry>> schedule = const {},
  AppConfig? config,
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final h = MapHarness._(tester);
  final clock = Clock(() => h.now);
  h.gve = FakeDeviceSource('gve', clock: () => h.now);
  for (var i = 0; i < sciDevices.length; i++) {
    h.gve.devices[sciDevices[i]] = 'SCI ${101 + i}';
  }
  for (var i = 0; i < libDevices.length; i++) {
    h.gve.devices[libDevices[i]] = 'LIB ${101 + i}';
  }
  h.astra = FakeScheduleSource('astra');
  h.astra.byDay.addAll(schedule);
  final sources = [gveConfig(), if (schedule.isNotEmpty) astraConfig()];
  final (store, _) = await configured(config ?? mapCampus(sources: sources));
  h.app = await AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: fakeRegistry(
      devices: {'gve': h.gve},
      schedules: {'astra': h.astra},
    ),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-map-test-no-oui-directory',
    ),
    clock: clock,
  );
  await h.app.start();
  h.tiles = tiles ?? testTiles();

  h.prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  h.navigation = ShellNavigation(AppDestination.map);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<UiPrefs>.value(value: h.prefs),
        ...h.app.providers(),
        // After the app's providers, so it replaces the services' own kit.
        Provider<MapTiles>.value(value: h.tiles),
      ],
      child: AdrApp(
        prefs: h.prefs,
        status: h.app.status,
        navigation: h.navigation,
        announcementSink: h.announcements.add,
        pages: {
          // Other pages are placeholders, so these tests cover only the
          // map page.
          for (final d in AppDestination.values)
            d: (_) => ScreenBody(title: d.label, children: const []),
          AppDestination.map: (context) => MapScreen(
            headingFocusNode: h.navigation.headingFocusNode(AppDestination.map),
          ),
        },
      ),
    ),
  );
  await settle(tester);
  return h;
}

/// Astra source config (built from vendor docs).
SourceConfig astraConfig([String id = 'astra']) => SourceConfig(
  id: id,
  kind: SourceKind.astra,
  label: 'Astra (test)',
  baseUrl: Uri.parse('https://astra.example.edu'),
  secretRef: SecretKeys.source(id),
);

/// Finds [finder] inside the map page only.
Finder onMap(Finder finder) =>
    find.descendant(of: find.byType(MapScreen), matching: finder);

/// The page's main scroll view.
Finder pageScrollable() => find
    .descendant(of: find.byType(MapScreen), matching: find.byType(Scrollable))
    .first;
