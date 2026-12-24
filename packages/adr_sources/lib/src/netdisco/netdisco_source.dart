import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../http/json_http.dart';
import '../http/read_only_http_client.dart';
import '../tls/tls_trust.dart';
import 'netdisco_config.dart';
import 'netdisco_records.dart';

/// Builds a [NetdiscoSource] for [config], whose kind must be
/// [SourceKind.netdisco].
///
/// - [inner] replaces the TLS client built from the config's
///   `caCertificatePem` and `tlsPinnedSha256` options (tests pass a mock).
/// - [allowInsecureLoopback] permits plain `http` to loopback, for the mock
///   servers only.
/// - [clock] supplies "now" for freshness and session timing.
///
/// Never throws for a bad configuration: the source then reports
/// [SourceStatus.misconfigured] from [NetdiscoSource.testConnection] and
/// throws the [SourceConfigException] from [NetdiscoSource.poll].
NetdiscoSource createNetdiscoSource(
  SourceConfig config,
  SecretResolver secrets, {
  http.Client? inner,
  bool allowInsecureLoopback = false,
  Clock? clock,
}) {
  if (config.kind != SourceKind.netdisco) {
    throw ArgumentError.value(config.kind.name, 'config.kind', 'not netdisco');
  }
  return NetdiscoSource._(
    config,
    secrets,
    inner: inner,
    allowInsecureLoopback: allowInsecureLoopback,
    clock: clock ?? const Clock(),
  );
}

/// Reads NetDisco: IP-to-MAC (ARP), MAC-to-switch-port and DNS names for
/// the AV network, and optionally the network devices in the AV subnets.
///
/// NetDisco is mainly an enrichment source. It supplies MAC addresses for
/// devices on routed subnets that a local ping cannot see, and the switch
/// port each device is patched into. Built from the vendor docs and tested
/// against the mock servers only.
///
/// It performs the following:
/// 1. [poll] reads only what the options name (`subnets`, `vlans`, `ips`,
///    `macs`; see [NetdiscoOptions]); it never lists the whole network.
/// 2. [lookup] resolves the IPs and MACs the app asks about, such as new
///    devices with no MAC yet.
/// 3. Requests are limited to [NetdiscoOptions.maxConcurrentRequests] in
///    flight and [NetdiscoOptions.maxRequestsPerPoll] per poll, and device
///    searches are paginated.
///
/// Authentication has two modes ([NetdiscoAuthMode]):
/// - **API key** (default): the key the user pasted is sent as the bare
///   `Authorization` header. NetDisco's `GET /logout` destroys the user's
///   key, so the HTTP client denies `/logout` and [close] never signs out.
/// - **Login**: `POST /login` with HTTP Basic credentials returns an API key
///   for this session. The adapter signs in again every 45 minutes and once
///   on a rejected key. [close] signs out with `GET /logout`, revoking only
///   the key this session obtained, through a separate client used for that
///   one request; the polling client denies `/logout` in both modes. When
///   `POST /login` answers `"permanent": true`, the key is the user's
///   permanent key rather than one issued to this session, so [close] does
///   not sign out.
///
/// State: by default ([NetdiscoOptions.reportOnline] off) a poll returns
/// identities only. NetDisco's data is as old as its last switch poll,
/// typically an hour, so it never reports a device Offline and by default
/// does not report Online either.
final class NetdiscoSource implements DeviceSource {
  NetdiscoSource._(
    this._config,
    this._secrets, {
    http.Client? inner,
    required this._allowInsecureLoopback,
    required this._clock,
  }) {
    http.Client? created;
    try {
      final options = NetdiscoOptions.fromConfig(_config);
      _base = _checkBaseUrl(_config);
      _options = options;
      final innerClient =
          inner ?? (created = TlsTrust.fromConfig(_config).createInnerClient());
      _inner = innerClient;
      final client = ReadOnlyHttpClient(
        inner: innerClient,
        allowedWrites: [
          if (options.authMode == NetdiscoAuthMode.login)
            AllowedWrite('POST', _url(['login']).path),
        ],
        deniedPaths: [logoutDenied],
        allowInsecureLoopback: _allowInsecureLoopback,
        sourceId: _config.id,
      );
      _http = client;
      client.checkAllowed('GET', _api(const []));
      _gate = _Gate(options.maxConcurrentRequests);
    } on SourceConfigException catch (e) {
      _configError = e;
      _http = null;
      _inner ??= inner ?? created;
    }
  }

  /// Denies NetDisco's `/logout` (also under a path prefix or a tenant) on
  /// the polling client: a `GET` there destroys the user's API key.
  static final DeniedPath logoutDenied = DeniedPath(
    r'(^|/)logout/*$',
    'NetDisco /logout destroys the API key',
  );

  /// How often a login-mode session signs in again. NetDisco session keys
  /// last 3,600 seconds from issue, and signing in again before then
  /// returns the same key with a fresh timer.
  static const Duration reloginInterval = Duration(minutes: 45);

  /// Device-search pages read per subnet at most.
  static const int maxPages = 100;

  /// Switch ports checked per MAC in [lookup] to skip uplinks.
  static const int maxPortChecks = 3;

  final SourceConfig _config;
  final SecretResolver _secrets;
  final Clock _clock;
  final bool _allowInsecureLoopback;

  late final Uri _base;
  late final NetdiscoOptions _options;
  http.Client? _inner;
  ReadOnlyHttpClient? _http;
  SourceConfigException? _configError;
  _Gate _gate = _Gate(1);

  String? _apiKey;
  String? _sessionKey;
  DateTime? _sessionKeyAt;
  bool _sessionKeyPermanent = false;
  Future<void>? _signingIn;

  bool _includeIps = true;
  final Map<String, String> _switchNames = {};
  DateTime? _lastSuccess;
  SourceHealth? _health;
  bool _closed = false;

  @override
  String get id => _config.id;

  @override
  SourceKind get kind => SourceKind.netdisco;

  /// The configured sign-in mode, or null when the configuration is
  /// invalid.
  NetdiscoAuthMode? get authMode =>
      _configError == null ? _options.authMode : null;

  /// The parsed options, or null when the configuration is invalid.
  NetdiscoOptions? get options => _configError == null ? _options : null;

  /// The result of the last [testConnection] or [poll].
  SourceHealth get health => _health ?? SourceHealth.neverRun(id);

  /// The client every request goes through, or null when the configuration
  /// is invalid. Exposed so tests can prove what it refuses.
  @visibleForTesting
  ReadOnlyHttpClient? get httpClient => _http;

  // -------------------------------------------------------------------------
  // DeviceSource
  // -------------------------------------------------------------------------

  @override
  Future<SourceHealth> testConnection() async {
    final now = _clock.now();
    if (_closed) {
      return SourceHealth(
        sourceId: id,
        status: SourceStatus.misconfigured,
        lastAttempt: now,
        lastSuccess: _lastSuccess,
        message: 'This NetDisco connection is closed.',
      );
    }
    final configError = _configError;
    if (configError != null) {
      return _health = configError.toHealth(id, attemptedAt: now);
    }
    try {
      await _prepareAuth();
      final subnet = _options.subnets.isEmpty
          ? '127.0.0.1/32'
          : '${_options.subnets.first}';
      final url = _api(
        ['search', 'device'],
        {'ip': subnet, 'limit': '1', 'offset': '0'},
      );
      final body = _decode(await _fetch(url, _Budget.unlimited()), url);
      if (body != null && body is! List) {
        throw SourceProtocolException(
          'Expected a JSON list from ${describeUrl(url)}.',
          sourceId: id,
        );
      }
      _lastSuccess = _clock.now();
      return _health = SourceHealth(
        sourceId: id,
        status: SourceStatus.ok,
        lastAttempt: now,
        lastSuccess: _lastSuccess,
        message: _options.authMode == NetdiscoAuthMode.login
            ? 'Signed in to NetDisco and read the device list.'
            : 'NetDisco accepted the API key and returned the device list.',
      );
    } on SourceException catch (e) {
      return _health = e.toHealth(
        id,
        attemptedAt: now,
        lastSuccess: _lastSuccess,
      );
    } on Object {
      return _health = SourceHealth(
        sourceId: id,
        status: SourceStatus.degraded,
        lastAttempt: now,
        lastSuccess: _lastSuccess,
        message: 'NetDisco sent an answer this version cannot read.',
      );
    }
  }

  @override
  Future<SourceSnapshot> poll() async {
    _checkUsable();
    final started = _clock.now();
    try {
      final snapshot = await _poll(started);
      _health = snapshot.health;
      return snapshot;
    } on SourceException catch (e) {
      _health = e.toHealth(id, attemptedAt: started, lastSuccess: _lastSuccess);
      rethrow;
    }
  }

  /// Resolves [ips] and [macs] through NetDisco's node search.
  ///
  /// For each IP it finds the MAC from ARP data (active first, then the
  /// newest). For each MAC, given or found, it finds the edge switch port:
  /// the newest active sighting whose port is not an uplink. Returns one
  /// identity per MAC that NetDisco knows, keyed by MAC, sorted by MAC.
  /// Values that are not valid IPv4 or MAC addresses are ignored; IPs that
  /// NetDisco has never seen are left out of the result.
  ///
  /// Inactive (archived) records are included, so the MAC of a device that
  /// is down now is still found. Accepts at most
  /// [NetdiscoOptions.maxLookupItems] addresses per call (throws
  /// [ArgumentError] for more). Throws a [SourceException] when NetDisco
  /// cannot be read.
  Future<List<DeviceIdentity>> lookup({
    Iterable<String> ips = const [],
    Iterable<String> macs = const [],
  }) async {
    _checkUsable();
    final ipList = {for (final ip in ips) ?Ipv4.normalize(ip)}.toList();
    final macList = {for (final mac in macs) ?MacAddress.normalize(mac)}
        .toList();
    if (ipList.length + macList.length > NetdiscoOptions.maxLookupItems) {
      throw ArgumentError(
        'At most ${NetdiscoOptions.maxLookupItems} addresses per lookup.',
      );
    }
    if (ipList.isEmpty && macList.isEmpty) return const [];
    await _prepareAuth();
    final nodes = await _lookupNodes(ipList, macList, _Budget.unlimited());
    return [for (final node in nodes) node.identity];
  }

  /// NetDisco cannot push updates.
  @override
  Stream<SourceSnapshot>? watch() => null;

  /// Closes the connection. In login mode, signs out once to revoke the API
  /// key this session obtained; in API key mode it never signs out, and in
  /// login mode it does not sign out when NetDisco said the key is
  /// permanent. A request still in flight cannot sign in again afterwards.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final pending = _signingIn;
    if (pending != null) {
      try {
        await pending;
      } on Object {
        // A failed sign-in leaves no key to revoke.
      }
    }
    final key = _sessionKey;
    final permanent = _sessionKeyPermanent;
    _sessionKey = null;
    _sessionKeyAt = null;
    _apiKey = null;
    final inner = _inner;
    if (_configError == null &&
        _options.authMode == NetdiscoAuthMode.login &&
        key != null &&
        !permanent &&
        inner != null) {
      await _signOut(inner, key);
    }
    final client = _http;
    if (client != null) {
      client.close();
    } else {
      inner?.close();
    }
  }

  @override
  String toString() => 'NetdiscoSource($id)';

  // -------------------------------------------------------------------------
  // Poll
  // -------------------------------------------------------------------------

  Future<SourceSnapshot> _poll(DateTime started) async {
    final options = _options;
    final budget = _Budget(options.maxRequestsPerPoll);
    final notes = <String>[];
    var budgetHit = false;

    if (options.subnets.isEmpty &&
        options.vlans.isEmpty &&
        options.ips.isEmpty &&
        options.macs.isEmpty) {
      _lastSuccess = _clock.now();
      return _snapshot(
        const [],
        const [],
        SourceHealth(
          sourceId: id,
          status: SourceStatus.ok,
          lastAttempt: started,
          lastSuccess: _lastSuccess,
          message:
              'No subnets, VLANs or addresses are set, so polls read '
              'nothing; NetDisco answers lookups only.',
        ),
      );
    }

    await _prepareAuth();
    var attempted = 0;
    var failed = 0;
    SourceException? firstError;

    void record(_Outcome<Object?> outcome) {
      attempted++;
      switch (outcome) {
        case _Done():
          break;
        case _Failed(:final error):
          if (error is SourceAuthException) throw error;
          failed++;
          firstError ??= error;
        case _OutOfBudget():
          budgetHit = true;
      }
    }

    // 1. Network devices with an interface in each subnet.
    final devices = <String, NetdiscoDevice>{};
    final searches = await Future.wait([
      for (final subnet in options.subnets)
        _attempt(() => _searchDevices(subnet, budget)),
    ]);
    for (final outcome in searches) {
      record(outcome);
      if (outcome case _Done(:final value)) {
        for (final device in value) {
          devices.putIfAbsent(device.ip, () => device);
        }
      }
    }
    for (final device in devices.values) {
      _switchNames[device.ip] = device.label;
    }

    // 2. Nodes, per VLAN when VLANs are set, else per network device.
    final targets = options.vlans.isNotEmpty
        ? [
            for (final vlan in options.vlans)
              ['object', 'vlan', '$vlan', 'nodes'],
          ]
        : [
            for (final ip in devices.keys) ['object', 'device', ip, 'nodes'],
          ];
    final sightings = <NetdiscoSighting>[];
    if (!budgetHit) {
      final results = await Future.wait([
        for (final target in targets) _attempt(() => _nodes(target, budget)),
      ]);
      for (final outcome in results) {
        record(outcome);
        if (outcome case _Done(:final value)) sightings.addAll(value);
      }
    }
    final (bulk, missingIps) = await _nodesFromSightings(
      sightings,
      budget,
      () => budgetHit = true,
    );
    final nodes = {for (final node in bulk) node.identity.nativeId: node};

    // 3. Addresses named in the options.
    if ((options.ips.isNotEmpty || options.macs.isNotEmpty) && !budgetHit) {
      final outcome = await _attempt(
        () => _lookupNodes(options.ips, options.macs, budget),
      );
      record(outcome);
      if (outcome case _Done(:final value)) {
        for (final node in value) {
          nodes[node.identity.nativeId] = node;
        }
      }
    }

    if (attempted > 0 && failed == attempted) throw firstError!;
    if (failed > 0) {
      notes.add('$failed of $attempted NetDisco queries failed.');
    }
    if (budgetHit) {
      notes.add(
        'Stopped after ${options.maxRequestsPerPoll} requests; narrow the '
        'subnets or VLANs.',
      );
    }
    if (missingIps) {
      notes.add(
        'NetDisco returned nodes without IP addresses; listing them needs '
        'NetDisco 2.109002 or later.',
      );
    }

    final now = _clock.now();
    final sortedNodes = nodes.values.toList()
      ..sort((a, b) => a.identity.nativeId.compareTo(b.identity.nativeId));
    final identities = [
      for (final node in sortedNodes) node.identity,
      if (options.includeSwitches)
        for (final device in devices.values) _switchIdentity(device),
    ];
    final observations = options.reportOnline
        ? [for (final node in sortedNodes) _observe(node, now)]
        : const <Observation>[];

    _lastSuccess = now;
    return _snapshot(
      identities,
      observations,
      SourceHealth(
        sourceId: id,
        status: notes.isEmpty ? SourceStatus.ok : SourceStatus.degraded,
        lastAttempt: started,
        lastSuccess: now,
        message: notes.isEmpty
            ? 'Read ${sortedNodes.length} network nodes from NetDisco.'
            : notes.join(' '),
      ),
    );
  }

  SourceSnapshot _snapshot(
    List<DeviceIdentity> identities,
    List<Observation> observations,
    SourceHealth health,
  ) => SourceSnapshot(
    sourceId: id,
    fetchedAt: _clock.now(),
    identities: identities,
    observations: observations,
    health: health,
  );

  Future<List<NetdiscoDevice>> _searchDevices(
    Ipv4Cidr subnet,
    _Budget budget,
  ) async {
    final found = <String, NetdiscoDevice>{};
    final size = _options.pageSize;
    for (var page = 0; page < maxPages; page++) {
      final url = _api(
        ['search', 'device'],
        {'ip': '$subnet', 'limit': '$size', 'offset': '${page * size}'},
      );
      final body = _decode(await _fetch(url, budget), url);
      if (body == null) break;
      if (body is! List) {
        throw SourceProtocolException(
          'Expected a JSON list from ${describeUrl(url)}.',
          sourceId: id,
        );
      }
      var added = 0;
      for (final row in body) {
        final device = NetdiscoDevice.tryParse(row);
        if (device != null && !found.containsKey(device.ip)) {
          found[device.ip] = device;
          added++;
        }
      }
      // A short page is the last one. A long page means the server ignored
      // `limit` (before 2.102000), and a page of repeats means it ignored
      // `offset`; either way there is nothing more to page through.
      if (body.length != size || added == 0) break;
    }
    return found.values.toList();
  }

  Future<List<NetdiscoSighting>> _nodes(
    List<String> segments,
    _Budget budget,
  ) async {
    Uri url(bool include) =>
        _api(segments, {'active_only': 'true', if (include) 'include': 'ips'});
    var target = url(_includeIps);
    var response = await _fetch(target, budget);
    if (response.statusCode == 400 &&
        target.queryParameters['include'] != null) {
      // `include=` needs 2.109002; fall back to nodes without their IPs.
      _includeIps = false;
      target = url(false);
      response = await _fetch(target, budget);
    }
    final body = _decode(response, target);
    if (body == null) return const [];
    if (body is! List) {
      throw SourceProtocolException(
        'Expected a JSON list from ${describeUrl(target)}.',
        sourceId: id,
      );
    }
    return [
      for (final row in body)
        ?NetdiscoSighting.tryParse(row, utc: _options.timestampsUtc),
    ];
  }

  /// Picks one edge sighting and one IP per MAC from bulk node rows.
  ///
  /// A MAC is learned on every switch along its path, and bulk node lists
  /// do not flag uplinks. It performs the following per MAC:
  /// 1. Ranks its sightings: active first, then the port carrying the
  ///    fewest MACs in this result (an uplink carries many), then newest.
  /// 2. When the best sightings tie on that rank (such as a switch with one
  ///    active device, whose uplink also carries one MAC), reads those port
  ///    records and skips ports that face another network device.
  /// 3. Names the chosen switches, reading a device object for each switch
  ///    the device search did not name. Names are kept across polls.
  ///
  /// [onBudgetHit] is called when the request budget stops a port or switch
  /// check; the ranking from step 1 is then used.
  Future<(List<_Node>, bool)> _nodesFromSightings(
    List<NetdiscoSighting> sightings,
    _Budget budget,
    void Function() onBudgetHit,
  ) async {
    final macsPerPort = <String, Set<String>>{};
    final byMac = SplayTreeMap<String, List<NetdiscoSighting>>();
    for (final s in sightings) {
      macsPerPort.putIfAbsent(s.portKey, () => {}).add(s.mac);
      byMac.putIfAbsent(s.mac, () => []).add(s);
    }
    int load(NetdiscoSighting s) => macsPerPort[s.portKey]!.length;
    final subnets = _options.subnets;
    var missingIps = false;
    final picks = <(String, List<NetdiscoSighting>, NetdiscoNodeIp?)>[];
    for (final MapEntry(key: mac, value: rows) in byMac.entries) {
      rows.sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        final byLoad = load(a).compareTo(load(b));
        if (byLoad != 0) return byLoad;
        final t = compareNewestFirst(a.timeLast, b.timeLast);
        if (t != 0) return t;
        return a.portKey.compareTo(b.portKey);
      });
      final ipsKnown = rows.any((s) => s.ips != null);
      final best = <String, NetdiscoNodeIp>{};
      for (final s in rows) {
        for (final row in s.ips ?? const <NetdiscoNodeIp>[]) {
          if (row.mac != mac) continue;
          if (subnets.isNotEmpty && !subnets.any((c) => c.contains(row.ip))) {
            continue;
          }
          final current = best[row.ip];
          if (current == null ||
              NetdiscoNodeIp.compareBestFirst(row, current) < 0) {
            best[row.ip] = row;
          }
        }
      }
      final candidates = best.values.toList()
        ..sort(NetdiscoNodeIp.compareBestFirst);
      if (ipsKnown && subnets.isNotEmpty && candidates.isEmpty) continue;
      if (!ipsKnown) missingIps = true;
      picks.add((mac, rows, candidates.isEmpty ? null : candidates.first));
    }

    final ports = <String, Future<NetdiscoPort?>>{};
    Future<(NetdiscoSighting, NetdiscoPort?)> pickEdge(
      List<NetdiscoSighting> rows,
    ) async {
      final first = rows.first;
      final seen = <String>{};
      final tied = [
        for (final s in rows)
          if (s.active == first.active &&
              load(s) == load(first) &&
              seen.add(s.portKey))
            s,
      ];
      if (tied.length < 2) return (first, null);
      for (final s in tied.take(maxPortChecks)) {
        final port = await ports.putIfAbsent(
          s.portKey,
          () => _portOrNull(s, budget, onBudgetHit),
        );
        if (port != null && port.facesNetworkDevice) continue;
        return (s, port);
      }
      return (first, null);
    }

    final edges = await Future.wait([
      for (final (_, rows, _) in picks) pickEdge(rows),
    ]);
    await _nameSwitches(
      {for (final (s, _) in edges) s.switchIp},
      budget,
      onBudgetHit,
    );
    final nodes = [
      for (var i = 0; i < picks.length; i++)
        _node(
          mac: picks[i].$1,
          ipRow: picks[i].$3,
          sighting: edges[i].$1,
          port: edges[i].$2,
        ),
    ];
    return (nodes, missingIps);
  }

  /// Reads the device object of each switch in [switchIps] that has no name
  /// yet. A switch that cannot be read keeps its IP as its name.
  Future<void> _nameSwitches(
    Set<String> switchIps,
    _Budget budget,
    void Function() onBudgetHit,
  ) async {
    final missing =
        switchIps
            .where(
              (ip) => !_switchNames.containsKey(ip) && Ipv4.normalize(ip) == ip,
            )
            .toList()
          ..sort();
    Future<void> name(String ip) async {
      final url = _api(['object', 'device', ip]);
      try {
        final device = NetdiscoDevice.tryParse(
          _decode(await _fetch(url, budget), url),
        );
        if (device != null && device.ip == ip) {
          _switchNames[ip] = device.label;
        }
      } on _BudgetExhausted {
        onBudgetHit();
      } on SourceAuthException {
        rethrow;
      } on SourceException {
        // The switch keeps its IP as its name.
      }
    }

    await Future.wait([for (final ip in missing) name(ip)]);
  }

  /// [_port] for a poll: null when the check fails or the budget is spent.
  Future<NetdiscoPort?> _portOrNull(
    NetdiscoSighting s,
    _Budget budget,
    void Function() onBudgetHit,
  ) async {
    try {
      return await _port(s, budget);
    } on _BudgetExhausted {
      onBudgetHit();
      return null;
    } on SourceAuthException {
      rethrow;
    } on SourceException {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Lookup
  // -------------------------------------------------------------------------

  Future<List<_Node>> _lookupNodes(
    List<String> ips,
    List<String> macs,
    _Budget budget,
  ) async {
    // 1. IP to MAC.
    final ipResults = await Future.wait([
      for (final ip in ips) _searchNode(ip, budget),
    ]);
    final ipRows = <String, NetdiscoNodeIp>{};
    for (var i = 0; i < ips.length; i++) {
      final rows = ipResults[i].ipRows.where((r) => r.ip == ips[i]).toList()
        ..sort(NetdiscoNodeIp.compareBestFirst);
      if (rows.isNotEmpty) ipRows[ips[i]] = rows.first;
    }

    // 2. MAC to switch port.
    final allMacs = {...macs, for (final row in ipRows.values) row.mac}.toList()
      ..sort();
    final resolved = await Future.wait([
      for (final mac in allMacs) _resolveMac(mac, ipRows.values, budget),
    ]);
    return [for (final node in resolved) ?node];
  }

  Future<_Node?> _resolveMac(
    String mac,
    Iterable<NetdiscoNodeIp> queriedRows,
    _Budget budget,
  ) async {
    final result = await _searchNode(mac.toLowerCase(), budget);
    final seen = <String>{};
    final sightings =
        result.sightings
            .where((s) => s.mac == mac && seen.add(s.portKey))
            .toList()
          ..sort((a, b) {
            if (a.active != b.active) return a.active ? -1 : 1;
            final t = compareNewestFirst(a.timeLast, b.timeLast);
            return t != 0 ? t : a.portKey.compareTo(b.portKey);
          });
    NetdiscoSighting? chosen;
    NetdiscoPort? chosenPort;
    for (final s in sightings.take(maxPortChecks)) {
      final port = await _port(s, budget);
      if (port != null && port.facesNetworkDevice) continue;
      chosen = s;
      chosenPort = port;
      break;
    }
    // Prefer the row for the IP the caller asked about.
    final asked = queriedRows.where((r) => r.mac == mac).toList()
      ..sort(NetdiscoNodeIp.compareBestFirst);
    final own = result.ipRows.where((r) => r.mac == mac).toList()
      ..sort(NetdiscoNodeIp.compareBestFirst);
    final ipRow = asked.isNotEmpty
        ? asked.first
        : own.isNotEmpty
        ? own.first
        : null;
    if (chosen == null && ipRow == null) return null;
    return _node(mac: mac, ipRow: ipRow, sighting: chosen, port: chosenPort);
  }

  Future<_NodeSearch> _searchNode(String query, _Budget budget) async {
    final url = _api(
      ['search', 'node'],
      {'q': query, 'deviceports': 'false', 'archived': 'true'},
    );
    final body = _decode(await _fetch(url, budget), url);
    // `[]` means no match; `null` is "no data" (a bug before 2.105003).
    if (body == null || body is List) return const _NodeSearch([], []);
    if (body is! Map) {
      throw SourceProtocolException(
        'Expected a JSON object from ${describeUrl(url)}.',
        sourceId: id,
      );
    }
    final utc = _options.timestampsUtc;
    List<Object?> list(String key) => switch (body[key]) {
      final List<Object?> l => l,
      _ => const [],
    };
    return _NodeSearch(
      [
        for (final row in [...list('macs'), ...list('ips')])
          ?NetdiscoNodeIp.tryParse(row, utc: utc),
      ],
      [
        for (final row in list('sightings'))
          ?NetdiscoSighting.tryParse(row, utc: utc),
      ],
    );
  }

  /// The port row of [s], or null when NetDisco cannot say.
  ///
  /// The switch and port come from NetDisco's answer, so they are checked
  /// before they become a path: the switch must be an IPv4 address and the
  /// port must not be a `.` or `..` segment.
  Future<NetdiscoPort?> _port(NetdiscoSighting s, _Budget budget) async {
    if (Ipv4.normalize(s.switchIp) != s.switchIp ||
        s.port == '.' ||
        s.port == '..') {
      return null;
    }
    final url = _api(['object', 'device', s.switchIp, 'port', s.port]);
    try {
      final body = _decode(await _fetch(url, budget), url);
      return NetdiscoPort.tryParse(body);
    } on SourceProtocolException {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Mapping
  // -------------------------------------------------------------------------

  _Node _node({
    required String mac,
    NetdiscoNodeIp? ipRow,
    NetdiscoSighting? sighting,
    NetdiscoPort? port,
  }) {
    final lastSeen = newest(sighting?.timeLast, ipRow?.timeLast);
    final active = sighting?.active ?? ipRow?.active ?? false;
    final dns = ipRow?.dns;
    final extra = <String, String>{
      if (sighting != null) ...{
        'switch':
            sighting.switchName ??
            _switchNames[sighting.switchIp] ??
            sighting.switchIp,
        'switchIp': sighting.switchIp,
        'port': sighting.port,
        'vlan': ?sighting.vlan,
      },
      'portStatus': ?port?.up,
      'nodeActive': '$active',
      if (lastSeen != null) 'lastSeen': lastSeen.toUtc().toIso8601String(),
    };
    return _Node(
      DeviceIdentity(
        sourceId: id,
        kind: SourceKind.netdisco,
        nativeId: mac,
        name: dns,
        mac: mac,
        ip: ipRow?.ip,
        hostname: dns,
        extra: extra,
      ),
      active: active,
      lastSeen: lastSeen,
    );
  }

  DeviceIdentity _switchIdentity(NetdiscoDevice device) => DeviceIdentity(
    sourceId: id,
    kind: SourceKind.netdisco,
    nativeId: 'device:${device.ip}',
    name: device.name ?? device.dns,
    ip: device.ip,
    hostname: device.dns,
    manufacturer: device.vendor,
    model: device.model,
    firmware: device.osVersion,
    deviceType: 'Network device',
    roomHint: device.location,
  );

  /// Online only for an active node seen within the freshness window;
  /// Unknown otherwise. Never Offline: NetDisco data is as old as its last
  /// switch poll.
  Observation _observe(_Node node, DateTime now) {
    final seen = node.lastSeen;
    final nativeId = node.identity.nativeId;
    Observation unknown(String detail) => Observation(
      sourceId: id,
      nativeId: nativeId,
      state: ObservedState.unknown,
      observedAt: now,
      detail: detail,
    );
    if (!node.active) {
      return unknown(
        "Not in the switch forwarding table at NetDisco's last poll.",
      );
    }
    if (seen == null) return unknown('NetDisco has no last-seen time.');
    final age = now.difference(seen);
    if (age < const Duration(minutes: -5)) {
      return unknown(
        "NetDisco's last-seen time is ahead of this PC's clock; check the "
        'time zone setting.',
      );
    }
    if (age > _options.freshness) {
      return unknown(
        'NetDisco last saw it more than ${_options.freshness.inMinutes} '
        'minutes ago.',
      );
    }
    return Observation(
      sourceId: id,
      nativeId: nativeId,
      state: ObservedState.online,
      observedAt: seen,
      detail: "In the switch forwarding table at NetDisco's last poll.",
    );
  }

  // -------------------------------------------------------------------------
  // Authentication
  // -------------------------------------------------------------------------

  Future<void> _prepareAuth({bool forceLogin = false}) async {
    switch (_options.authMode) {
      case NetdiscoAuthMode.apiKey:
        final credentials = await _readCredentials();
        if (credentials is! NetdiscoApiKey) {
          throw SourceConfigException(
            'This NetDisco source is set to use an API key, but its secure '
            'storage entry holds a username and password.',
            sourceId: id,
          );
        }
        _apiKey = credentials.apiKey;
      case NetdiscoAuthMode.login:
        final at = _sessionKeyAt;
        final fresh =
            _sessionKey != null &&
            at != null &&
            _clock.now().difference(at) < reloginInterval;
        if (fresh && !forceLogin) return;
        await (_signingIn ??= _signIn().whenComplete(() => _signingIn = null));
    }
  }

  Future<NetdiscoCredentials> _readCredentials() async {
    final ref = _config.secretRef;
    if (ref == null || ref.isEmpty) {
      throw SourceConfigException(
        'Save the NetDisco API key or password in setup.',
        sourceId: id,
      );
    }
    String? secret;
    try {
      secret = await _secrets.read(ref);
    } on Object {
      throw SourceConfigException(
        'Could not read the NetDisco secret from secure storage.',
        sourceId: id,
      );
    }
    if (secret == null || secret.trim().isEmpty) {
      throw SourceConfigException(
        'Secure storage has no NetDisco secret for this source.',
        sourceId: id,
      );
    }
    return NetdiscoCredentials.parse(secret, sourceId: id);
  }

  Future<void> _signIn() async {
    // close() revokes the key it finds; a sign-in after it began would
    // leave a key nobody revokes.
    if (_closed) {
      throw SourceAuthException(
        'This NetDisco connection is closed.',
        sourceId: id,
      );
    }
    final credentials = await _readCredentials();
    if (credentials is! NetdiscoLogin) {
      throw SourceConfigException(
        'This NetDisco source is set to sign in with a username and '
        'password, but its secure storage entry holds an API key.',
        sourceId: id,
      );
    }
    final url = _url(['login']);
    final request = http.Request('POST', url)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Authorization': credentials.basicAuthorization,
      });
    final response = await _gate.run(() => _exchange(request));
    final code = response.statusCode;
    if (code == 401 || code == 403) {
      throw SourceAuthException(
        'NetDisco refused the username or password (HTTP $code).',
        sourceId: id,
      );
    }
    if (code >= 300 && code < 400) {
      throw SourceAuthException(
        'NetDisco answered the sign-in with a redirect instead of an API '
        'key; check the address and that NetDisco is 2.042000 or later.',
        sourceId: id,
      );
    }
    checkStatus(response, sourceId: id);
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    final key = body is Map ? body['api_key'] : null;
    if (key is! String || key.trim().isEmpty) {
      throw SourceAuthException(
        'NetDisco accepted the sign-in but returned no API key.',
        sourceId: id,
      );
    }
    _sessionKey = key.trim();
    _sessionKeyAt = _clock.now();
    // A permanent key is the user's own, not one issued to this session:
    // close() must not revoke it.
    _sessionKeyPermanent =
        parseNetdiscoBool(body is Map ? body['permanent'] : null) ?? false;
  }

  /// Revokes the key this session obtained. Uses its own client that
  /// allows only this one `GET /logout`; the polling client denies it.
  Future<void> _signOut(http.Client inner, String key) async {
    final client = ReadOnlyHttpClient(
      inner: inner,
      allowInsecureLoopback: _allowInsecureLoopback,
      timeout: const Duration(seconds: 5),
      sourceId: id,
    );
    final request = http.Request('GET', _url(['logout']))
      ..followRedirects = false
      ..headers.addAll({'Accept': 'application/json', 'Authorization': key});
    try {
      final response = await client.send(request);
      await response.stream.drain<void>().timeout(const Duration(seconds: 5));
    } on Object {
      // Best effort: the key expires on its own within an hour.
    }
    // `client` is not closed: it shares `inner`, which close() closes.
  }

  // -------------------------------------------------------------------------
  // HTTP
  // -------------------------------------------------------------------------

  void _checkUsable() {
    if (_closed) throw StateError('This NetDisco source is closed.');
    final error = _configError;
    if (error != null) throw error;
  }

  static Uri _checkBaseUrl(SourceConfig config) {
    final url = config.baseUrl;
    if (url == null ||
        url.host.isEmpty ||
        (url.scheme != 'https' && url.scheme != 'http')) {
      throw SourceConfigException(
        'Set the NetDisco address, such as https://netdisco.tallowmere.example.',
        sourceId: config.id,
      );
    }
    return Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
      pathSegments: url.pathSegments.where((s) => s.isNotEmpty),
    );
  }

  Uri _url(List<String> segments, [Map<String, String> query = const {}]) =>
      Uri(
        scheme: _base.scheme,
        host: _base.host,
        port: _base.hasPort ? _base.port : null,
        pathSegments: [..._base.pathSegments, ...segments],
        queryParameters: query.isEmpty ? null : query,
      );

  Uri _api(List<String> segments, [Map<String, String> query = const {}]) =>
      _url([
        if (_options.tenant case final tenant?) ...['t', tenant],
        'api',
        'v1',
        ...segments,
      ], query);

  /// Sends a GET; in login mode signs in again once when the key is
  /// refused.
  Future<http.Response> _fetch(Uri url, _Budget budget) async {
    var response = await _get(url, budget);
    if (_options.authMode == NetdiscoAuthMode.login &&
        _isUnauthenticated(response)) {
      await _prepareAuth(forceLogin: true);
      response = await _get(url, budget);
    }
    return response;
  }

  Future<http.Response> _get(Uri url, _Budget budget) {
    budget.spend();
    return _gate.run(() {
      final key = _options.authMode == NetdiscoAuthMode.login
          ? _sessionKey
          : _apiKey;
      if (key == null) {
        throw SourceAuthException('Not signed in to NetDisco.', sourceId: id);
      }
      // Redirects are never followed: a 3xx means "not signed in".
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll({'Accept': 'application/json', 'Authorization': key});
      return _exchange(request);
    });
  }

  Future<http.Response> _exchange(http.BaseRequest request) async {
    final url = request.url;
    final client = _http!;
    final streamed = await sendGuarded(
      () => client.send(request),
      url,
      sourceId: id,
    );
    return sendGuarded(
      () => http.Response.fromStream(streamed).timeout(defaultJsonTimeout),
      url,
      sourceId: id,
    );
  }

  static bool _isRedirect(int code) => code >= 300 && code < 400;

  static bool _looksHtml(http.Response response) {
    final type = response.headers['content-type'] ?? '';
    if (type.toLowerCase().contains('text/html')) return true;
    final body = response.body.trimLeft();
    return body.startsWith('<');
  }

  static bool _insufficientRole(http.Response response) =>
      response.body.toLowerCase().contains('insufficient role');

  static bool _isUnauthenticated(http.Response response) {
    final code = response.statusCode;
    if (code == 401 || _isRedirect(code)) return true;
    if (code == 403) return !_insufficientRole(response);
    return code >= 200 && code < 300 && _looksHtml(response);
  }

  /// Decodes a JSON answer, mapping NetDisco's "not signed in" answers (a
  /// 401 or 403, a redirect, an HTML page or any non-JSON body) to
  /// [SourceAuthException].
  Object? _decode(http.Response response, Uri url) {
    final code = response.statusCode;
    final where = describeUrl(url);
    final keyName = _options.authMode == NetdiscoAuthMode.apiKey
        ? 'API key; it may have expired'
        : 'session key';
    if (_isRedirect(code)) {
      throw SourceAuthException(
        '$where redirected to the NetDisco sign-in page; NetDisco did not '
        'accept the $keyName.',
        sourceId: id,
      );
    }
    if (code == 403 && _insufficientRole(response)) {
      throw SourceAuthException(
        "$where: the NetDisco user lacks the role this endpoint needs "
        '(HTTP 403).',
        sourceId: id,
      );
    }
    if (code == 401 || code == 403) {
      throw SourceAuthException(
        '$where refused the $keyName (HTTP $code).',
        sourceId: id,
      );
    }
    checkStatus(response, sourceId: id);
    if (_looksHtml(response)) {
      throw SourceAuthException(
        '$where returned a web page instead of JSON; NetDisco did not '
        'accept the $keyName.',
        sourceId: id,
      );
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw SourceAuthException(
        '$where did not return JSON; NetDisco did not accept the $keyName.',
        sourceId: id,
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

final class _Node {
  _Node(this.identity, {required this.active, required this.lastSeen});

  final DeviceIdentity identity;
  final bool active;
  final DateTime? lastSeen;
}

final class _NodeSearch {
  const _NodeSearch(this.ipRows, this.sightings);

  final List<NetdiscoNodeIp> ipRows;
  final List<NetdiscoSighting> sightings;
}

/// The most requests one operation may send.
final class _Budget {
  _Budget(this.limit);

  _Budget.unlimited() : limit = 1 << 30;

  final int limit;
  int _used = 0;

  void spend() {
    if (_used >= limit) throw const _BudgetExhausted();
    _used++;
  }
}

final class _BudgetExhausted implements Exception {
  const _BudgetExhausted();
}

sealed class _Outcome<T> {
  const _Outcome();
}

final class _Done<T> extends _Outcome<T> {
  const _Done(this.value);
  final T value;
}

final class _Failed<T> extends _Outcome<T> {
  const _Failed(this.error);
  final SourceException error;
}

final class _OutOfBudget<T> extends _Outcome<T> {
  const _OutOfBudget();
}

Future<_Outcome<T>> _attempt<T>(Future<T> Function() task) async {
  try {
    return _Done(await task());
  } on SourceException catch (e) {
    return _Failed(e);
  } on _BudgetExhausted {
    return _OutOfBudget();
  }
}

/// Limits requests in flight.
final class _Gate {
  _Gate(this.max);

  final int max;
  int _active = 0;
  final Queue<Completer<void>> _waiting = Queue();

  Future<T> run<T>(Future<T> Function() task) async {
    if (_active < max) {
      _active++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return await task();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _active--;
      }
    }
  }
}
