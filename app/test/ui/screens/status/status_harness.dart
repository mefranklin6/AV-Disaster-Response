import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/app.dart' show AdrApp;
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/announcer.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';

// The shared test helpers are copied here so these tests do not depend on
// files other work is changing.

/// The desktop window sizes the board is tested at.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The in-app text sizes the board is tested at.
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

/// Wraps [child] in a plain [MaterialApp] with no app state.
Widget bare(Widget child) => MaterialApp(home: Scaffold(body: child));

/// 10:00 local time, when every test board starts.
final DateTime boardStart = DateTime(2026, 3, 9, 10);

/// A NetDisco source config (built from vendor docs).
SourceConfig netdiscoConfig([String id = 'nd']) => SourceConfig(
  id: id,
  kind: SourceKind.netdisco,
  label: 'NetDisco (test)',
  baseUrl: Uri.parse('https://netdisco.example.edu'),
  secretRef: SecretKeys.source(id),
);

/// An Astra Schedule source config (built from vendor docs).
SourceConfig astraConfig([String id = 'astra']) => SourceConfig(
  id: id,
  kind: SourceKind.astra,
  label: 'Astra (test)',
  baseUrl: Uri.parse('https://astra.example.edu'),
  secretRef: SecretKeys.source(id),
);

/// A ping source config watching baseline [baselineId].
SourceConfig pingConfig({
  String id = 'ping',
  String baselineId = 'fall',
  String label = 'Ping (Fall term)',
}) => SourceConfig(
  id: id,
  kind: SourceKind.ping,
  label: label,
  options: {PingSourceSettings.baselineIdOption: baselineId},
);

/// The gateway the test ping source checks before each poll.
const String testGateway = '10.20.0.1';

/// A saved baseline [id] with hosts `10.20.0.10`, `10.20.0.11`, ... .
NetworkBaseline testBaseline({
  String id = 'fall',
  String? label = 'Fall term',
  int hosts = 4,
}) => NetworkBaseline(
  id: id,
  label: label,
  createdAt: DateTime.utc(2026, 3, 1),
  entries: [
    for (var i = 0; i < hosts; i++)
      BaselineEntry(
        ip: '10.20.0.${10 + i}',
        firstSeen: DateTime.utc(2026, 3, 1),
        lastSeen: DateTime.utc(2026, 3, 1),
      ),
  ],
);

/// A pinger that answers every address except those in [silent]. When
/// [fail] is set, every ping throws it.
final class FakePinger implements Pinger {
  /// Addresses that do not answer.
  final Set<String> silent = {};

  /// When set, pings throw it, as when ping cannot be used on this PC.
  Object? fail;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    final f = fail;
    if (f != null) throw f;
    return silent.contains(ip)
        ? PingResult.unreachable(ip)
        : PingResult(ip: ip, reachable: true);
  }

  @override
  Future<void> close() async {}
}

/// The real app services over fake sources, with a clock the test moves,
/// shown in the real app shell.
class Board {
  Board._(this.tester);

  final WidgetTester tester;

  /// The time every service, source and the screen reads.
  DateTime now = boardStart;

  late final AppServices app;
  late final FakeDeviceSource gve;
  late final FakeDeviceSource netdisco;
  late final FakeScheduleSource astra;

  /// The pinger behind every ping source (the real [PingSource]).
  final FakePinger pinger = FakePinger();
  late final ShellNavigation navigation;
  late final UiPrefs prefs;

  /// Batched announcements sent so far.
  final List<String> announcements = [];

  /// Moves the clock by [by], polls every source and shows the result.
  Future<void> poll({Duration by = const Duration(minutes: 1)}) async {
    now = now.add(by);
    await app.status.refresh();
    await settle(tester);
  }

  /// Lets detection run [rounds] times. It runs on a one-minute timer,
  /// over the latest data from every source.
  Future<void> runDetection({int rounds = 2}) async {
    for (var i = 0; i < rounds; i++) {
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      await settle(tester);
    }
  }

  /// Sets [nativeIds] of the GVE source to [state].
  void setGve(Iterable<String> nativeIds, ObservedState state) {
    for (final id in nativeIds) {
      gve.states[id] = state;
    }
  }

  /// Unmounts the app and stops the services, so no timer is left.
  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await app.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// GVE native IDs `g101`..`g106` in Science Hall, `l101`..`l104` in the
/// Library.
const List<String> sciDevices = [
  'g101',
  'g102',
  'g103',
  'g104',
  'g105',
  'g106',
];

/// Library devices.
const List<String> libDevices = ['l101', 'l102', 'l103', 'l104'];

/// Pumps the whole app with the real state classes over fake sources.
///
/// [sources] defaults to one GVE source. [extraGve] adds GVE devices by
/// native ID and room hint. Pass [withCampus] false for a config with no
/// campus. [baselines] are saved network baselines; ping sources in
/// [sources] (see [pingConfig]) are real ping sources over [Board.pinger],
/// reporting a host Offline after one missed ping.
Future<Board> pumpBoard(
  WidgetTester tester, {
  List<SourceConfig>? sources,
  Map<String, String> extraGve = const {},
  bool withCampus = true,
  bool holdFirstPoll = false,
  List<NetworkBaseline> baselines = const [],
  Map<String, List<ScheduleEntry>> schedule = const {},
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
  final board = Board._(tester);
  final clock = Clock(() => board.now);
  board.gve = FakeDeviceSource('gve', clock: () => board.now);
  for (var i = 0; i < sciDevices.length; i++) {
    board.gve.devices[sciDevices[i]] = 'SCI ${101 + i}';
  }
  for (var i = 0; i < libDevices.length; i++) {
    board.gve.devices[libDevices[i]] = 'LIB ${101 + i}';
  }
  board.gve.devices.addAll(extraGve);
  if (holdFirstPoll) board.gve.holdPolls();
  board.netdisco = FakeDeviceSource(
    'nd',
    kind: SourceKind.netdisco,
    clock: () => board.now,
  );
  board.astra = FakeScheduleSource('astra');
  board.astra.byDay.addAll(schedule);

  final config = testCampus(sources: sources ?? [gveConfig()])
      .copyWith(baselines: baselines);
  final (store, _) = await configured(
    withCampus
        ? config
        : AppConfig(sources: config.sources, baselines: config.baselines),
  );
  final fakes = {'gve': board.gve, 'nd': board.netdisco};
  NetworkBaseline? findBaseline(String? id) {
    final saved = board.app.config.current.baselines;
    if (id == null) return saved.firstOrNull;
    return saved.where((b) => b.id == id).firstOrNull;
  }

  board.app = await AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: SourceRegistry(
      secrets: MemorySecretStore(),
      deviceFactories: {
        for (final kind in [SourceKind.gve, SourceKind.netdisco])
          kind: (c, _) => fakes[c.id]!,
        SourceKind.ping: (c, _) {
          final id = c.options[PingSourceSettings.baselineIdOption];
          return createPingSource(
            id: c.id,
            baseline: () => findBaseline(id is String ? id : null),
            pinger: board.pinger,
            settings: const PingSourceSettings(
              missThreshold: 1,
              packetsPerSecond: 0,
              gatewayIp: testGateway,
            ),
            clock: clock,
            closePinger: false,
          );
        },
      },
      scheduleFactories: {SourceKind.astra: (c, _) => board.astra},
    ),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-status-test-no-oui-directory',
    ),
    clock: clock,
  );
  await board.app.start();

  board.prefs = UiPrefs()
    ..themeMode = theme.mode
    ..highContrast = theme.highContrast
    ..textScale = textScale;
  board.navigation = ShellNavigation();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<UiPrefs>.value(value: board.prefs),
        ...board.app.providers(),
      ],
      child: AdrApp(
        prefs: board.prefs,
        status: board.app.status,
        navigation: board.navigation,
        announcementSink: board.announcements.add,
        pages: {
          // Other screens are placeholders, so these tests cover only the
          // status board.
          for (final d in AppDestination.values)
            d: (_) => ScreenBody(title: d.label, children: const []),
          AppDestination.status: (_) => StatusScreen(now: () => board.now),
        },
      ),
    ),
  );
  await settle(tester);
  return board;
}

/// The scrollable body of the status screen.
Finder boardScrollable() => find
    .descendant(
      of: find.byType(StatusScreen),
      matching: find.byType(Scrollable),
    )
    .first;

/// Scrolls the board until [finder] is built and visible.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: boardScrollable(),
    maxScrolls: 100,
  );
  await settle(tester);
}

/// The announcer in use, for tests that need it.
Announcer? announcerOf(WidgetTester tester) =>
    Announcer.maybeOf(tester.element(find.byType(StatusScreen)));
