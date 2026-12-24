import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;

import '../secrets/secret_store.dart';
import '../services/source_registry.dart';

/// Demo mode: the app runs against the mock servers in
/// `tools/mock_servers` on this computer, with a fictional campus.
///
/// It performs the following:
/// 1. Refuses any base URL that is not loopback (`127.0.0.0/8`,
///    `localhost` or `::1`). Plain HTTP is allowed only there.
/// 2. Reads the fictional campus from the mock servers' control API
///    (`GET /_control/campus`), read-only, and turns it into a
///    configuration: buildings, rooms, a shop location and subnet hints.
/// 3. Adds one source per mock (GVE, AV-System-Metrics, NetDisco, Astra),
///    each labelled "(demo)". No ping source is added, ping sources are
///    refused, and `AppServices` refuses subnet sweeps, so demo mode never
///    sends traffic to real networks. (Fetching OpenStreetMap buildings and
///    the IEEE vendor list still work when the commander asks.)
/// 4. Keeps everything in memory: the mocks' published test credentials go
///    into an in-memory secret store, and nothing is written to the
///    encrypted database or Windows secure storage.
abstract final class DemoMode {
  /// Where `dart run mock_servers` listens by default.
  static final Uri defaultBaseUrl = Uri.parse('http://127.0.0.1:8700');

  /// The banner text the shell shows in demo mode.
  static const String banner =
      'Demo mode: fictional campus from the mock servers on this computer. '
      'Nothing is saved.';

  /// Whether [url] is a loopback address.
  static bool isLoopback(Uri url) {
    final host = url.host.toLowerCase();
    if (host == 'localhost' || host == '::1') return true;
    return Ipv4Cidr.tryParse('127.0.0.0/8')!.contains(host);
  }

  /// Throws [ArgumentError] unless [baseUrl] is an `http` or `https`
  /// loopback URL.
  static void checkBaseUrl(Uri baseUrl) {
    if ((baseUrl.scheme != 'http' && baseUrl.scheme != 'https') ||
        !isLoopback(baseUrl)) {
      throw ArgumentError.value(
        baseUrl.toString(),
        'baseUrl',
        'Demo mode only connects to this computer (127.0.0.1).',
      );
    }
  }

  /// The demo sources at [baseUrl].
  static List<SourceConfig> sources(
    Uri baseUrl, {
    List<String> netdiscoSubnets = const [],
  }) {
    checkBaseUrl(baseUrl);
    Uri at(String mount) => baseUrl.replace(path: '/$mount');
    return [
      SourceConfig(
        id: 'demo-gve',
        kind: SourceKind.gve,
        label: 'GVE (demo)',
        baseUrl: at('gve'),
        options: const {'username': 'mock-gve-user'},
        secretRef: SecretKeys.source('demo-gve'),
      ),
      SourceConfig(
        id: 'demo-avsm',
        kind: SourceKind.avsm,
        label: 'AV-System-Metrics (demo)',
        baseUrl: at('avsm'),
        secretRef: SecretKeys.source('demo-avsm'),
      ),
      SourceConfig(
        id: 'demo-netdisco',
        kind: SourceKind.netdisco,
        label: 'NetDisco (demo)',
        baseUrl: at('netdisco'),
        options: {'authMode': 'apiKey', 'subnets': netdiscoSubnets},
        secretRef: SecretKeys.source('demo-netdisco'),
      ),
      SourceConfig(
        id: 'demo-astra',
        kind: SourceKind.astra,
        label: 'Astra Schedule (demo)',
        baseUrl: at('astra'),
        options: const {'username': 'mock-astra-user'},
        secretRef: SecretKeys.source('demo-astra'),
      ),
    ];
  }

  /// A source registry that reads only loopback addresses: GVE,
  /// AV-System-Metrics, NetDisco and Astra sources with any other address,
  /// and every ping source, report "misconfigured" instead of connecting.
  /// Schedule files are local and allowed.
  static SourceRegistry registry(SecretResolver secrets) {
    DeviceSourceFactory guard(DeviceSourceFactory create) =>
        (c, s) => _onLoopback(c) ? create(c, s) : _RefusedSource(c);
    return SourceRegistry(
      secrets: secrets,
      allowInsecureLoopback: true,
      deviceFactories: {
        SourceKind.gve: guard(
          (c, s) => createGveSource(c, s, allowInsecureLoopback: true),
        ),
        SourceKind.avsm: guard(
          (c, s) => createAvsmSource(c, s, allowInsecureLoopback: true),
        ),
        SourceKind.netdisco: guard(
          (c, s) => createNetdiscoSource(c, s, allowInsecureLoopback: true),
        ),
        SourceKind.ping: _RefusedSource.new,
      },
      scheduleFactories: {
        SourceKind.astra: (c, s) => _onLoopback(c)
            ? createAstraSource(c, s, allowInsecureLoopback: true)
            : _RefusedSource(c),
      },
    );
  }

  static bool _onLoopback(SourceConfig c) {
    final url = c.baseUrl;
    return url != null && isLoopback(url);
  }

  /// The mock servers' published test credentials (see
  /// `tools/mock_servers/README.md`), for an in-memory secret store.
  /// They are not secrets and open nothing but the mocks.
  static Map<String, String> secrets() => {
    SecretKeys.source('demo-gve'): 'mock-gve-password',
    SecretKeys.source('demo-avsm'): 'mock-token',
    SecretKeys.source('demo-netdisco'): 'mock-netdisco-api-key',
    SecretKeys.source('demo-astra'): 'mock-astra-password',
  };

  /// Reads the fictional campus from the mock servers at [baseUrl] and
  /// returns a demo configuration. When the mocks are not running, the
  /// configuration has the sources but no campus, and the setup wizard
  /// runs.
  static Future<AppConfig> load(Uri baseUrl, {http.Client? inner}) async {
    checkBaseUrl(baseUrl);
    final client = ReadOnlyHttpClient(
      inner: inner,
      allowInsecureLoopback: true,
      timeout: const Duration(seconds: 5),
      sourceId: 'demo',
    );
    try {
      final json = await getJsonObject(
        client,
        baseUrl.replace(path: '/_control/campus'),
        sourceId: 'demo',
        timeout: const Duration(seconds: 5),
      );
      return configFromMockCampus(json, baseUrl);
    } on SourceException {
      return AppConfig(sources: sources(baseUrl));
    } on FormatException {
      return AppConfig(sources: sources(baseUrl));
    } finally {
      client.close();
    }
  }

  /// Turns the mock servers' campus JSON into a configuration.
  static AppConfig configFromMockCampus(
    Map<String, Object?> json,
    Uri baseUrl,
  ) {
    GeoPoint point(Object? p) => GeoPoint.fromJson(p);
    final buildings = <Building>[];
    final subnetHints = <SubnetBuilding>[];
    final subnets = <String>[];
    final idByCode = <String, String>{};
    for (final raw in _list(json['buildings'])) {
      final b = raw as Map<String, Object?>;
      final code = b['code']! as String;
      final id = code.toLowerCase();
      idByCode[code] = id;
      final aliases = <String>{
        ..._strings(_list(b['aliases'])),
        ..._strings((b['sourceCodes'] as Map?)?.values),
        if (b['hostnameCode'] case final String h) h,
      }..removeWhere((a) => a.toLowerCase() == code.toLowerCase());
      buildings.add(
        Building(
          id: id,
          name: b['name']! as String,
          acronym: code,
          aliases: aliases.toList(),
          outline: [for (final p in _list(b['outline'])) point(p)],
          entrance: b['entrance'] == null ? null : point(b['entrance']),
        ),
      );
      if (b['subnet'] case final String cidr) {
        subnets.add(cidr);
        subnetHints.add(SubnetBuilding(cidr: cidr, buildingId: id));
      }
    }
    final rooms = <Room>[];
    for (final raw in _list(json['rooms'])) {
      final r = raw as Map<String, Object?>;
      final buildingId = idByCode[r['building']];
      if (buildingId == null) continue;
      final number = r['number']! as String;
      rooms.add(
        Room(
          id: (r['id']! as String).toLowerCase(),
          buildingId: buildingId,
          number: number,
          aliases: {..._strings((r['names'] as Map?)?.values)}
              .where((n) => n != number)
              .toList(),
          hasSwitchedPdu: r['hasSwitchedPdu'] == true,
        ),
      );
    }
    final shop = json['shop'] as Map<String, Object?>?;
    final campus = Campus(
      name: '${json['name'] ?? 'Demo campus'} (demo)',
      center: point(json['center']),
      shopLocations: [
        if (shop?['location'] != null)
          NamedPlace(
            id: 'shop',
            label: 'AV shop',
            point: point(shop!['location']),
          ),
      ],
    );
    const settings = AppSettings();
    return AppConfig(
      campus: campus,
      buildings: buildings,
      rooms: rooms,
      sources: sources(baseUrl, netdiscoSubnets: subnets),
      settings: settings.copyWith(
        matching: settings.matching.copyWith(subnetBuildings: subnetHints),
      ),
    );
  }

  static List<Object?> _list(Object? v) => v is List ? v : const [];

  static Iterable<String> _strings(Iterable<Object?>? v) => [
    for (final s in v ?? const <Object?>[])
      if (s is String && s.trim().isNotEmpty) s.trim(),
  ];
}

/// A source that demo mode does not connect to.
final class _RefusedSource implements DeviceSource, ScheduleSource {
  _RefusedSource(SourceConfig config, [SecretResolver? _])
    : id = config.id,
      kind = config.kind;

  @override
  final String id;

  @override
  final SourceKind kind;

  static const String _why =
      'Demo mode reads only the mock servers on this computer.';

  SourceConfigException get _error => SourceConfigException(_why, sourceId: id);

  @override
  Future<SourceHealth> testConnection() async =>
      _error.toHealth(id, attemptedAt: DateTime.now());

  @override
  Future<SourceSnapshot> poll() async => throw _error;

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) async => throw _error;

  @override
  Future<void> close() async {}
}
