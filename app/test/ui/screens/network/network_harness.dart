import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:av_disaster_response/state/app_config_state.dart';
import 'package:av_disaster_response/state/scan_state.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/network/network_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/shell_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../helpers/ui_helpers.dart';
import '../../../services/fakes.dart';

/// The subnet most tests sweep: six hosts, 10.9.0.1 to 10.9.0.6.
const SubnetSpec smallSubnet = SubnetSpec(
  cidr: '10.9.0.0/29',
  label: 'Science AV',
  buildingId: 'sci',
);

/// A pretend network: which addresses answer, with which MAC address and
/// hostname, and how long each echo request takes.
final class FakeNetwork {
  /// Creates the network.
  FakeNetwork({
    Set<String>? up,
    Map<String, String>? macs,
    Map<String, String>? names,
    this.delay = Duration.zero,
  }) : up = up ?? {},
       macs = macs ?? {},
       names = names ?? {};

  /// Addresses that answer.
  final Set<String> up;

  /// MAC address by IP address.
  final Map<String, String> macs;

  /// Reverse-DNS name by IP address.
  final Map<String, String> names;

  /// How long each echo request takes.
  Duration delay;

  /// Every address pinged, in order.
  final List<String> pinged = [];

  /// A sweeper over this network.
  SubnetSweeper sweeper(OuiDatabase oui) => SubnetSweeper(
    pinger: _Pinger(this),
    macResolver: _Macs(this),
    reverseDns: _Names(this),
    oui: oui,
    localNetwork: StaticLocalNetworkInfo(
      LocalNetwork(
        interfaces: [
          LocalInterface(
            address: '10.9.0.250',
            subnet: Ipv4Cidr.tryParse('10.9.0.0/16'),
          ),
        ],
      ),
    ),
    sleep: (_) async {},
  );
}

final class _Pinger implements Pinger {
  _Pinger(this.net);

  final FakeNetwork net;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    net.pinged.add(ip);
    if (net.delay > Duration.zero) await Future<void>.delayed(net.delay);
    return net.up.contains(ip)
        ? PingResult(
            ip: ip,
            reachable: true,
            roundTrip: const Duration(microseconds: 3200),
          )
        : PingResult.unreachable(ip);
  }

  @override
  Future<void> close() async {}
}

final class _Macs implements MacResolver {
  _Macs(this.net);

  final FakeNetwork net;

  @override
  Future<String?> resolve(String ip) async => net.macs[ip];

  @override
  Future<void> close() async {}
}

final class _Names implements ReverseDnsResolver {
  _Names(this.net);

  final FakeNetwork net;

  @override
  Future<String?> lookup(String ip) async => net.names[ip];
}

/// A NetDisco stand-in for sweeps: answers MAC addresses from [macs] and
/// records each batch it is asked about. Read-only, like the real one.
final class FakeNetdiscoMacs implements RemoteMacLookup {
  /// Creates the lookup.
  FakeNetdiscoMacs(this.macs, {this.name = 'NetDisco'});

  /// MAC address by IP address.
  final Map<String, String> macs;

  @override
  final String name;

  @override
  int get batchSize => 64;

  /// When set, every lookup throws it.
  Object? fail;

  /// Every batch asked about.
  final List<List<String>> asked = [];

  @override
  Future<Map<String, String>> lookup(List<String> ips) async {
    asked.add([...ips]);
    if (fail case final error?) throw error;
    return {for (final ip in ips) ip: ?macs[ip]};
  }
}

/// [ScanState] whose vendor list date is set by the test, so the page
/// reads no file dates. Everything else is the real state.
final class TestScanState extends ScanState {
  /// Creates the state.
  TestScanState({
    required super.scan,
    required super.config,
    super.remoteMacs,
    this.saved,
  });

  /// What [ouiSavedAt] returns.
  OuiSaved? saved;

  /// When set, loading the saved sweep settings waits for it, as a slow
  /// disk would.
  Future<void>? settingsGate;

  @override
  Future<OuiSaved?> ouiSavedAt() async => saved;

  @override
  Future<SweepSettings> loadSweepSettings() async {
    await settingsGate;
    return super.loadSweepSettings();
  }
}

/// An HTTP client that waits [delay] and then fails as if offline.
final class _SlowOfflineClient implements HttpClient {
  _SlowOfflineClient(this.delay);

  final Duration delay;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    await Future<void>.delayed(delay);
    throw const SocketException('No network in tests');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Real state classes over a memory store and a [FakeNetwork].
final class NetworkHarness {
  NetworkHarness._(
    this.store,
    this.config,
    this.scan,
    this.scanState,
    this.configState,
    this.net,
    this.downloads,
    this._ouiSaved,
    this._remoteMacs,
  );

  final OuiSaved? _ouiSaved;
  final RemoteMacLookup? _remoteMacs;

  /// Builds the harness over [config] (default: the test campus with
  /// [smallSubnet]). [signedOffAt] is saved as the network-team sign-off;
  /// [ouiSaved] is what the vendor list section shows as saved. Each
  /// vendor list download fails, after [downloadDelay] when it is set.
  /// [remoteMacs] stands in for NetDisco in sweeps; without it NetDisco is
  /// not set up.
  static Future<NetworkHarness> create({
    AppConfig? config,
    FakeNetwork? net,
    DateTime? signedOffAt,
    OuiSaved? ouiSaved,
    Directory? ouiDirectory,
    String? sweepRefusal,
    Duration downloadDelay = Duration.zero,
    RemoteMacLookup? remoteMacs,
  }) async {
    final (store, service) = await configured(
      config ?? testCampus().copyWith(subnets: const [smallSubnet]),
    );
    final harness = _open(
      store,
      service,
      net: net ?? FakeNetwork(),
      ouiSaved: ouiSaved,
      ouiDirectory: ouiDirectory,
      sweepRefusal: sweepRefusal,
      downloadDelay: downloadDelay,
      remoteMacs: remoteMacs,
    );
    if (signedOffAt != null) await harness.scan.saveScanSignOff(signedOffAt);
    return harness;
  }

  /// The same local data and configuration with new services and states,
  /// as after closing and opening the app.
  NetworkHarness reopen() => _open(
    store,
    config,
    net: net,
    ouiSaved: _ouiSaved,
    remoteMacs: _remoteMacs,
  );

  static NetworkHarness _open(
    MemoryLocalStore store,
    ConfigService service, {
    required FakeNetwork net,
    OuiSaved? ouiSaved,
    Directory? ouiDirectory,
    String? sweepRefusal,
    Duration downloadDelay = Duration.zero,
    RemoteMacLookup? remoteMacs,
  }) {
    final network = net;
    final downloads = <DateTime>[];
    final scan = ScanService(
      store: store,
      config: service,
      ouiDirectory: ouiDirectory ?? Directory('adr_network_screen_test_unused'),
      sweeper: network.sweeper,
      // Downloads fail (after [downloadDelay]) without touching the
      // network.
      downloader: OuiDownloader(
        httpClientFactory: () {
          downloads.add(DateTime.now());
          if (downloadDelay > Duration.zero) {
            return _SlowOfflineClient(downloadDelay);
          }
          throw const SocketException('No network in tests');
        },
      ),
      sweepRefusal: sweepRefusal,
    );
    return NetworkHarness._(
      store,
      service,
      scan,
      TestScanState(
        scan: scan,
        config: service,
        remoteMacs: () => remoteMacs,
        saved: ouiSaved,
      ),
      AppConfigState(config: service, secrets: MemorySecretStore()),
      network,
      downloads,
      ouiSaved,
      remoteMacs,
    );
  }

  /// The local data.
  final MemoryLocalStore store;

  /// The configuration.
  final ConfigService config;

  /// The scan service.
  final ScanService scan;

  /// The network screen state.
  final TestScanState scanState;

  /// The configuration state.
  final AppConfigState configState;

  /// The pretend network.
  final FakeNetwork net;

  /// The saved network-team sign-off, or null.
  Future<DateTime?> signOff() => scan.loadScanSignOff();

  /// One entry per vendor list download attempted (all of them fail).
  final List<DateTime> downloads;

  /// Batched announcements heard so far.
  final List<String> announcements = [];

  /// Runs a sweep of [subnets] outside the UI and waits for it.
  Future<void> sweep(
    WidgetTester tester, [
    List<SubnetSpec> subnets = const [smallSubnet],
  ]) async {
    expect(scanState.startSweep(subnets: subnets), isTrue);
    await waitForSweep(tester);
  }

  /// Pumps until the running sweep ends.
  Future<void> waitForSweep(WidgetTester tester) async {
    for (var i = 0; i < 400 && scanState.running; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(scanState.running, isFalse, reason: 'the sweep did not end');
    await tester.pump();
  }

  /// Pumps the app on the Network page.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    double textScale = 1.0,
    ThemeVariant theme = (
      name: 'light',
      mode: ThemeMode.light,
      highContrast: false,
    ),
    Future<String?> Function()? pickFile,
    Duration progressInterval = const Duration(seconds: 10),
  }) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    setSize(tester, size);
    final prefs = UiPrefs()
      ..themeMode = theme.mode
      ..highContrast = theme.highContrast
      ..textScale = textScale;
    final nav = ShellNavigation()..go(AppDestination.network);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UiPrefs>.value(value: prefs),
          ChangeNotifierProvider<ScanState>.value(value: scanState),
          ChangeNotifierProvider<AppConfigState>.value(value: configState),
        ],
        child: AdrApp(
          prefs: prefs,
          status: SimpleShellStatus(
            freshness: FreshnessState.live,
            lastUpdated: fixedNow,
          ),
          navigation: nav,
          announcementSink: announcements.add,
          pages: {
            AppDestination.network: (_) => NetworkScreen(
              pickVendorFile: pickFile ?? () async => null,
              progressInterval: progressInterval,
            ),
          },
        ),
      ),
    );
    await settle(tester);
  }
}

/// The Network page's vertical scroll view.
Finder get pageScrollable => find
    .descendant(
      of: find.byType(NetworkScreen),
      matching: find.byType(Scrollable),
    )
    .first;

/// Scrolls the page until [finder] is on screen.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: pageScrollable,
    maxScrolls: 200,
  );
  await tester.ensureVisible(finder);
  await tester.pump();
}

/// Scrolls [finder] into view and taps it.
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder);
  await settle(tester);
}

/// A button whose spoken name is [label].
Finder buttonNamed(String label) => find.bySemanticsLabel(label);

/// Lets real file and isolate work finish, pumping between steps, until
/// [finder] shows.
Future<void> waitForIo(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}
