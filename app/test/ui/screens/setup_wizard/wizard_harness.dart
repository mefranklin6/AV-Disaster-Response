import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/osm/overpass_client.dart';
import 'package:av_disaster_response/services/setup_service.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/setup_state.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

// The shared test helpers are copied here (setSize, settle, the theme
// variants and expectAccessible) so this folder does not depend on files
// other screens are changing at the same time.

/// The desktop window sizes the wizard is tested at.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The in-app text sizes the wizard is tested at.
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
  for (var i = 0; i < 6; i++) {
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

/// "Now" for every wizard test.
final DateTime wizardNow = DateTime(2026, 12, 23, 10);

/// The area the fake area picker chooses.
const GeoBounds testArea = GeoBounds(
  south: 45.0,
  west: -120.01,
  north: 45.01,
  east: -120.0,
);

/// The map kit for tests: plain widgets instead of tile-loading maps.
///
/// * The area picker has a "Use test area" button that chooses [testArea].
/// * The building editor lists the buildings and has "Add test building".
/// * The campus map lists the buildings as buttons, plus "Map: test
///   point", which taps the map at [testMapPoint].
final SetupMapKit fakeMapKit = SetupMapKit(
  areaPicker: _fakeAreaPicker,
  buildingEditor: _fakeBuildingEditor,
  campusMap: _fakeCampusMap,
);

Widget _fakeAreaPicker(
  BuildContext context, {
  GeoPoint? initialCenter,
  double initialZoom = 15,
  GeoBounds? initialArea,
  required ValueChanged<GeoBounds> onChanged,
}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    const Text('Test area picker'),
    OutlinedButton(
      onPressed: () => onChanged(testArea),
      child: const Text('Use test area'),
    ),
  ],
);

Widget _fakeBuildingEditor(
  BuildContext context, {
  required List<Building> buildings,
  required ValueChanged<List<Building>> onChanged,
  GeoPoint? center,
}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final b in buildings) Text('Editor: ${b.name}'),
    OutlinedButton(
      onPressed: () => onChanged([
        ...buildings,
        Building(
          id: 'new-${buildings.length + 1}',
          name: 'New Hall ${buildings.length + 1}',
          acronym: 'NH${buildings.length + 1}',
          entrance: const GeoPoint(45.005, -120.005),
        ),
      ]),
      child: const Text('Add test building'),
    ),
  ],
);

/// The point the fake campus map's "Map: test point" taps.
const GeoPoint testMapPoint = GeoPoint(45.0042, -120.0071);

Widget _fakeCampusMap(
  BuildContext context, {
  required List<Building> buildings,
  GeoPoint? center,
  ValueChanged<String>? onBuildingTap,
  ValueChanged<GeoPoint>? onMapTap,
  List<SetupMarker> markers = const [],
}) => Wrap(
  spacing: 8,
  children: [
    for (final b in buildings)
      OutlinedButton(
        onPressed: onBuildingTap == null ? null : () => onBuildingTap(b.id),
        child: Text('Map: ${b.name}'),
      ),
    if (onMapTap != null)
      OutlinedButton(
        onPressed: () => onMapTap(testMapPoint),
        child: const Text('Map: test point'),
      ),
  ],
);

/// A device source whose connection test and poll the test controls.
final class TestSource implements DeviceSource {
  /// Creates the source for [config], reading its secret through
  /// [secrets] in [testConnection].
  TestSource(this.world, this.config, this.secrets);

  /// The test world.
  final WizardWorld world;

  /// The source's configuration.
  final SourceConfig config;

  /// The resolver the registry gave the source.
  final SecretResolver secrets;

  @override
  String get id => config.id;

  @override
  SourceKind get kind => config.kind;

  @override
  Future<SourceHealth> testConnection() async {
    final ref = config.secretRef;
    world.testedSecrets.add(ref == null ? null : await secrets.read(ref));
    world.tests++;
    if (world.testErrors[config.id] case final error?) throw error;
    return world.health[config.id] ??
        SourceHealth(sourceId: id, status: SourceStatus.ok);
  }

  @override
  Future<SourceSnapshot> poll() async => SourceSnapshot(
    sourceId: id,
    fetchedAt: wizardNow,
    identities: [
      for (final (i, room) in world.roomHints.indexed)
        DeviceIdentity(
          sourceId: id,
          kind: kind,
          nativeId: 'd$i',
          name: '$room Projector',
          roomHint: room,
          deviceType: 'Projector',
        ),
    ],
    observations: [
      for (final (i, _) in world.roomHints.indexed)
        Observation(
          sourceId: id,
          nativeId: 'd$i',
          state: ObservedState.online,
          observedAt: wizardNow,
        ),
    ],
    health: SourceHealth(
      sourceId: id,
      status: SourceStatus.ok,
      lastAttempt: wizardNow,
      lastSuccess: wizardNow,
    ),
  );

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {}
}

/// A memory secret store whose writes fail while [failWrites] is set, as
/// when Windows secure storage refuses a write.
final class FlakySecretStore implements SecretStore {
  final MemorySecretStore _inner = MemorySecretStore();

  /// Whether [write] throws.
  bool failWrites = false;

  @override
  Future<String?> read(String secretRef) => _inner.read(secretRef);

  @override
  Future<void> write(String ref, String value) async {
    if (failWrites) throw StateError('write refused');
    await _inner.write(ref, value);
  }

  @override
  Future<void> delete(String ref) => _inner.delete(ref);

  @override
  Future<bool> contains(String ref) => _inner.contains(ref);

  @override
  Future<void> deleteAllOwned() => _inner.deleteAllOwned();
}

/// Records what is sent to screen readers through
/// `Announcer.announceNow` (the accessibility channel).
List<String> captureAnnouncements(WidgetTester tester) {
  final said = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      final m = message! as Map<Object?, Object?>;
      if (m['type'] == 'announce') {
        final data = m['data']! as Map<Object?, Object?>;
        said.add('${data['message']}');
      }
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return said;
}

/// Everything behind the wizard in a test: memory store and secrets,
/// scripted sources and a scripted Overpass service.
class WizardWorld {
  /// Creates the world, starting from [config] (first run when null).
  WizardWorld({this.config});

  /// The saved configuration at the start.
  final AppConfig? config;

  /// The secret store.
  final FlakySecretStore secrets = FlakySecretStore();

  /// Test results by source ID; missing means "Connected".
  final Map<String, SourceHealth> health = {};

  /// Errors a connection test throws, by source ID, as when a test stops
  /// with an unexpected error instead of a result.
  final Map<String, Object> testErrors = {};

  /// The secret each connection test read, in order.
  final List<String?> testedSecrets = [];

  /// How many connection tests ran.
  int tests = 0;

  /// Room names every device source reports.
  List<String> roomHints = const [];

  /// What the Overpass service answers.
  Map<String, Object?> overpass = const {'elements': <Object?>[]};

  /// Requests sent to the Overpass service.
  final List<http.BaseRequest> overpassRequests = [];

  /// The registry over [TestSource]s.
  SourceRegistry registry() => SourceRegistry(
    secrets: secrets,
    deviceFactories: {
      for (final kind in [
        SourceKind.gve,
        SourceKind.avsm,
        SourceKind.netdisco,
        SourceKind.ping,
      ])
        kind: (config, resolver) => TestSource(this, config, resolver),
    },
  );

  /// The Overpass client over [overpass].
  OverpassClient overpassClient() => OverpassClient(
    inner: MockClient((request) async {
      overpassRequests.add(request);
      return http.Response(
        jsonEncode(overpass),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
}

/// An OpenStreetMap way for [WizardWorld.overpass].
Map<String, Object?> osmWay(int id, Map<String, String> tags) => {
  'type': 'way',
  'id': id,
  'tags': tags,
  'geometry': [
    for (final p in const [
      [45.001, -120.001],
      [45.001, -120.002],
      [45.002, -120.002],
      [45.001, -120.001],
    ])
      {'lat': p[0], 'lon': p[1]},
  ],
};

/// A configured campus: Science Hall (SCI) with rooms 101 and 102.
AppConfig smallCampus({List<SourceConfig> sources = const []}) => AppConfig(
  campus: Campus(
    name: 'Tallowmere University',
    center: const GeoPoint(45.005, -120.005),
    shopLocations: const [
      NamedPlace(
        id: 'shop',
        label: 'AV shop',
        point: GeoPoint(45.001, -120.001),
      ),
    ],
  ),
  buildings: [
    Building(
      id: 'sci',
      name: 'Science Hall',
      acronym: 'SCI',
      entrance: const GeoPoint(45.001, -120.001),
    ),
  ],
  rooms: [
    for (final n in ['101', '102'])
      Room(id: 'sci-$n', buildingId: 'sci', number: n),
  ],
  sources: sources,
);

/// What [pumpWizard] built.
class WizardApp {
  WizardApp(this.app, this.world, this.prefs, this.announcements, this.nav);

  /// The services and state.
  final AppServices app;

  /// The scripted world.
  final WizardWorld world;

  /// Display preferences.
  final UiPrefs prefs;

  /// Batched announcements.
  final List<String> announcements;

  /// The shell navigation.
  final ShellNavigation nav;

  /// How many times the wizard closed.
  int closed = 0;

  /// Destinations the wizard opened.
  final List<AppDestination> opened = [];

  /// How many times "Try demo mode" was chosen.
  int demoRequests = 0;
}

/// Pumps the wizard over a [WizardWorld], in the app's themes.
Future<WizardApp> pumpWizard(
  WidgetTester tester, {
  WizardWorld? world,
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant theme = (
    name: 'light',
    mode: ThemeMode.light,
    highContrast: false,
  ),
  SetupStep initialStep = SetupStep.welcome,
  ScheduleFilePicker? pickFile,
  FileBytesReader? readFile,
  bool withDemo = true,
  bool start = false,
  SetupMapKit? mapKit,
  Widget Function(Widget wizard)? wrap,
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final w = world ?? WizardWorld();
  final store = MemoryLocalStore();
  if (w.config case final config?) await store.saveConfig(config);
  final registry = w.registry();
  final app = await AppServices.forTesting(
    store: store,
    secrets: w.secrets,
    registry: registry,
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: Clock.fixed(wizardNow),
  );
  if (start) await app.start();
  // The wizard's setup state, with a scripted Overpass service.
  final setup = SetupState(
    setup: SetupService(
      config: app.config,
      registry: registry,
      secrets: w.secrets,
      monitor: app.monitor,
      schedule: app.schedule,
      overpass: w.overpassClient(),
    ),
    config: app.config,
  );
  final prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  final said = <String>[];
  final nav = ShellNavigation(AppDestination.status);
  late final WizardApp result;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ...appProviders(prefs: prefs),
        ...app.providers(),
        ChangeNotifierProvider<SetupState>.value(value: setup),
      ],
      child: AdrApp.screen(
        prefs: prefs,
        announcementSink: said.add,
        home: (wrap ?? (w) => w)(
          SetupWizardScreen(
            mapKit: mapKit ?? fakeMapKit,
            initialStep: initialStep,
            pickScheduleFile: pickFile,
            readScheduleFile: readFile,
            onClose: () => result.closed++,
            onOpenDestination: (d) => result.opened.add(d),
            onTryDemo: withDemo ? () => result.demoRequests++ : null,
          ),
        ),
      ),
    ),
  );
  result = WizardApp(app, w, prefs, said, nav);
  await settle(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    setup.dispose();
    await pumpUntilDone(tester, app.dispose());
  });
  return result;
}

/// Pumps frames until [future] completes, so work that waits on timers
/// can finish under the test clock. Gives up after [max] frames.
Future<void> pumpUntilDone(
  WidgetTester tester,
  Future<void> future, {
  int max = 200,
}) async {
  var done = false;
  Object? error;
  future.then(
    (_) => done = true,
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  for (var i = 0; i < max && !done; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  if (!done) fail('Shutting down the app services did not finish.');
  if (error case final e?) throw e;
}

/// The button (of any Material button kind) that shows [label].
Finder buttonNamed(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

/// Whether the button that shows [label] can be pressed.
bool buttonEnabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(buttonNamed(label).first).enabled;

/// Taps the control that shows [label], scrolling it into view first.
Future<void> tapButton(WidgetTester tester, String label) async {
  final button = buttonNamed(label);
  final target = button.evaluate().isEmpty ? find.text(label) : button;
  await tester.ensureVisible(target.first);
  await tester.pump();
  await tester.tap(target.first);
  await settle(tester);
}

/// Pumps until [finder] finds something, up to [max] frames of 50 ms.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int max = 100,
}) async {
  for (var i = 0; i < max && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Enters [text] in the text field labelled [label].
Future<void> enterField(WidgetTester tester, String label, String text) async {
  final field = find.widgetWithText(TextField, label);
  await tester.ensureVisible(field.first);
  await tester.pump();
  await tester.enterText(field.first, text);
  await tester.pump();
}

/// The text field labelled [label].
TextField fieldNamed(WidgetTester tester, String label) =>
    tester.widget<TextField>(find.widgetWithText(TextField, label).first);

/// The "Step n of 7: title" line.
Finder stepLine(int n, String title) => find.text('Step $n of 7: $title');
