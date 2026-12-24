import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart'
    show
        CampusSource,
        MockServersHandle,
        NetdiscoMockAttachment,
        NetdiscoMockSource,
        NetdiscoMockState,
        startMockServers;
import 'package:mock_servers/mock_servers.dart' as sim show Building;
import 'package:test/test.dart';

/// Forwards to a real client and records every request that leaves the
/// adapter's `ReadOnlyHttpClient`.
class Recorder extends http.BaseClient {
  final http.Client _inner = http.Client();
  final List<http.BaseRequest> sent = [];
  int _inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sent.add(request);
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      return await _inner.send(request);
    } finally {
      _inFlight--;
    }
  }

  Iterable<String> get methods => sent.map((r) => r.method);

  Iterable<http.BaseRequest> to(String suffix) =>
      sent.where((r) => r.url.path.endsWith(suffix));

  @override
  void close() => _inner.close();
}

void main() {
  const mock = NetdiscoMockSource();
  final creds = mock.fakeCredentials;
  late MockServersHandle mocks;
  late NetdiscoMockState state;
  late Recorder recorder;

  setUp(() async {
    mocks = await startMockServers(seed: 42);
    state = NetdiscoMockSource.stateOf(mocks.sim)!;
    recorder = Recorder();
  });

  tearDown(() async {
    recorder.close();
    await mocks.close();
  });

  sim.Building building(String code) => mocks.sim.campus.buildingByCode(code)!;

  List<NetdiscoMockAttachment> attachmentsIn(String code) => [
    for (final a in state.network.attachments)
      if (a.device.building.code == code) a,
  ];

  String loginSecret() => jsonEncode({
    'username': creds['username'],
    'password': creds['password'],
  });

  NetdiscoSource source({
    Map<String, Object?> options = const {},
    bool login = false,
    String? secret,
    Uri? baseUrl,
  }) {
    final config = SourceConfig(
      id: 'netdisco-main',
      kind: SourceKind.netdisco,
      label: 'NetDisco',
      baseUrl: baseUrl ?? mocks.uriFor(mock),
      options: {'authMode': login ? 'login' : 'apiKey', ...options},
      secretRef: 'netdisco',
    );
    final secrets = InMemorySecretResolver({
      'netdisco': secret ?? (login ? loginSecret() : creds['apiKey']!),
    });
    return createNetdiscoSource(
      config,
      secrets,
      inner: recorder,
      allowInsecureLoopback: true,
      clock: Clock(() => mocks.sim.now),
    );
  }

  group('API key mode', () {
    test('testConnection reads with the pasted key and only GETs', () async {
      final nd = source();
      final health = await nd.testConnection();
      expect(health.status, SourceStatus.ok, reason: health.message);
      expect(recorder.methods, everyElement('GET'));
      expect(recorder.sent.single.headers['Authorization'], creds['apiKey']);
      expect(recorder.sent.single.headers['Accept'], 'application/json');
      expect(state.requests.single.authorized, isTrue);
      await nd.close();
    });

    test('/logout is denied before it is sent, in every form', () async {
      final nd = source();
      final base = mocks.uriFor(mock);
      for (final path in [
        '/netdisco/logout',
        '/netdisco/logout/',
        '/netdisco/LOGOUT',
        '/netdisco/t/campus/logout',
      ]) {
        await expectLater(
          nd.httpClient!.get(base.replace(path: path)),
          throwsA(isA<ReadOnlyViolation>()),
          reason: path,
        );
      }
      expect(recorder.sent, isEmpty);
      expect(state.logoutCount, 0);
      await nd.close();
    });

    test('close never signs out, so the user key stays valid', () async {
      final nd = source(
        options: {
          'subnets': [building('SCI').subnet],
        },
      );
      await nd.testConnection();
      await nd.poll();
      await nd.close();
      await nd.close();
      expect(recorder.to('/logout'), isEmpty);
      expect(state.logoutCount, 0);
      expect(state.isKeyValid(creds['apiKey']!), isTrue);
      expect(recorder.methods, everyElement('GET'));
    });

    test('a wrong key is an auth failure', () async {
      final nd = source(
        secret: 'not-the-key',
        options: {
          'subnets': [building('SCI').subnet],
        },
      );
      final health = await nd.testConnection();
      expect(health.status, SourceStatus.authFailed);
      expect(health.message, isNot(contains('not-the-key')));
      await expectLater(nd.poll, throwsA(isA<SourceAuthException>()));
      await nd.close();
    });

    test('a 302 to /login is an auth failure and is not followed', () async {
      state.legacyAuthRedirects = true;
      final nd = source(secret: 'not-the-key');
      expect((await nd.testConnection()).status, SourceStatus.authFailed);
      expect(recorder.to('/login'), isEmpty);
      await nd.close();
    });

    test('a login secret in API key mode is a config error', () async {
      final nd = source(secret: loginSecret());
      expect((await nd.testConnection()).status, SourceStatus.misconfigured);
      expect(recorder.sent, isEmpty);
      await nd.close();
    });
  });

  group('login mode', () {
    test('signs in once, reads with the session key', () async {
      final nd = source(login: true);
      expect((await nd.testConnection()).status, SourceStatus.ok);
      final logins = recorder.to('/login').toList();
      expect(logins, hasLength(1));
      expect(logins.single.method, 'POST');
      expect(logins.single.url.path, '/netdisco/login');
      expect(logins.single.headers['Authorization'], startsWith('Basic '));
      final key = state.sessionKey!;
      final gets = recorder.sent.where((r) => r.method == 'GET').toList();
      expect(gets, isNotEmpty);
      expect(gets.every((r) => r.headers['Authorization'] == key), isTrue);
      await nd.close();
    });

    test('close signs out exactly once and revokes only its key', () async {
      final nd = source(
        login: true,
        options: {
          'subnets': [building('SCI').subnet],
        },
      );
      await nd.poll();
      final key = state.sessionKey!;
      await nd.close();
      await nd.close();
      final logouts = recorder.to('/logout').toList();
      expect(logouts, hasLength(1));
      expect(logouts.single.method, 'GET');
      expect(logouts.single.headers['Authorization'], key);
      expect(state.logoutCount, 1);
      expect(state.isKeyValid(key), isFalse);
      expect(state.isKeyValid(creds['apiKey']!), isTrue);
      expect(
        recorder.sent.where((r) => r.method != 'GET').map((r) => r.url.path),
        everyElement('/netdisco/login'),
      );
    });

    test('a permanent key from /login is never signed out', () async {
      state.loginUserHasPermanentKey = true;
      final nd = source(
        login: true,
        options: {
          'subnets': [building('SCI').subnet],
        },
      );
      final snap = await nd.poll();
      expect(snap.identities, isNotEmpty);
      expect(recorder.to('/login'), hasLength(1));
      expect(
        recorder.sent
            .where((r) => r.method == 'GET')
            .every((r) => r.headers['Authorization'] == creds['apiKey']),
        isTrue,
      );
      await nd.close();
      expect(recorder.to('/logout'), isEmpty);
      expect(state.logoutCount, 0);
      expect(state.isKeyValid(creds['apiKey']!), isTrue);
    });

    test('close without a session does not sign out', () async {
      final nd = source(login: true);
      await nd.close();
      expect(recorder.sent, isEmpty);
      expect(state.logoutCount, 0);
    });

    test('a refused password is an auth failure and no sign-out', () async {
      final nd = source(
        login: true,
        secret: jsonEncode({'username': 'mock-netdisco-user', 'password': 'x'}),
      );
      final health = await nd.testConnection();
      expect(health.status, SourceStatus.authFailed);
      await nd.close();
      expect(state.logoutCount, 0);
    });

    test('signs in again after 45 minutes and keeps the same key', () async {
      final nd = source(login: true);
      await nd.testConnection();
      final key = state.sessionKey;
      mocks.sim.advance(const Duration(minutes: 46));
      await nd.testConnection();
      expect(recorder.to('/login'), hasLength(2));
      expect(state.sessionKey, key);
      await nd.close();
    });

    test('signs in again once when the key is refused', () async {
      final nd = source(login: true);
      await nd.testConnection();
      // Another client signs the shared user out, destroying the key.
      await http.get(
        mocks.uriFor(mock).replace(path: '/netdisco/logout'),
        headers: {'Authorization': state.sessionKey!},
      );
      final health = await nd.testConnection();
      expect(health.status, SourceStatus.ok, reason: health.message);
      expect(recorder.to('/login'), hasLength(2));
      await nd.close();
    });

    test('an API key secret in login mode is a config error', () async {
      final nd = source(login: true, secret: creds['apiKey']);
      expect((await nd.testConnection()).status, SourceStatus.misconfigured);
      expect(recorder.sent, isEmpty);
      await nd.close();
    });
  });

  group('poll', () {
    test('subnets: nodes on the subnet switches with MAC, IP, port', () async {
      final sci = building('SCI');
      final nd = source(
        options: {
          'subnets': [sci.subnet],
        },
      );
      final snap = await nd.poll();
      expect(snap.health.status, SourceStatus.ok, reason: snap.health.message);
      expect(snap.observations, isEmpty);
      final expected = attachmentsIn('SCI')
          .where((a) => !a.device.baselineOffline)
          .toList();
      expect(snap.identities, hasLength(expected.length));
      final a = expected.first;
      final identity = snap.identities.singleWhere(
        (i) => i.macKey == a.device.mac,
      );
      expect(identity.kind, SourceKind.netdisco);
      expect(identity.nativeId, a.device.mac);
      expect(identity.ip, a.device.ip);
      expect(identity.hostname, a.device.labels[CampusSource.netdisco]);
      expect(identity.extra['switch'], 'sci-idf1-sw1');
      expect(identity.extra['switchIp'], a.access.ip);
      expect(identity.extra['port'], a.edgePort);
      expect(identity.extra['vlan'], a.vlan);
      expect(identity.extra['nodeActive'], 'true');
      expect(
        identity.extra['lastSeen'],
        DateTime(2026, 12, 23, 10).toUtc().toIso8601String(),
      );
      // Bounded: one device search and one node read.
      expect(recorder.sent.map((r) => r.url.path), [
        '/netdisco/api/v1/search/device',
        '/netdisco/api/v1/object/device/${a.access.ip}/nodes',
      ]);
      expect(recorder.methods, everyElement('GET'));
      await nd.close();
    });

    test('vlans: picks the edge port, not the core uplink', () async {
      final sci = building('SCI');
      final vlan = attachmentsIn('SCI').first.vlan;
      final nd = source(
        options: {
          'subnets': [sci.subnet],
          'vlans': [int.parse(vlan)],
        },
      );
      final snap = await nd.poll();
      expect(snap.identities, isNotEmpty);
      for (final identity in snap.identities) {
        expect(identity.extra['switch'], 'sci-idf1-sw1');
        expect(identity.extra['port'], startsWith('GigabitEthernet'));
      }
      expect(
        recorder.to('/object/vlan/$vlan/nodes').single.url.queryParameters,
        {'active_only': 'true', 'include': 'ips'},
      );
      await nd.close();
    });

    test('nothing configured reads nothing', () async {
      final nd = source();
      final snap = await nd.poll();
      expect(snap.identities, isEmpty);
      expect(snap.health.status, SourceStatus.ok);
      expect(recorder.sent, isEmpty);
      await nd.close();
    });

    test('device search is paginated', () async {
      final nd = source(
        options: {
          'subnets': ['10.40.0.0/16'],
          'pageSize': 10,
          'includeSwitches': true,
        },
      );
      final snap = await nd.poll();
      final searches = recorder.to('/search/device').toList();
      expect(searches.map((r) => r.url.queryParameters['offset']), ['0', '10']);
      expect(searches.first.url.queryParameters['limit'], '10');
      final switches = snap.identities.where(
        (i) => i.deviceType == 'Network device',
      );
      expect(switches, hasLength(state.network.switches.length));
      expect(recorder.maxInFlight, lessThanOrEqualTo(2));
      await nd.close();
    });

    test('a server that ignores paging is read once', () async {
      state.supportsPaging = false;
      final nd = source(
        options: {
          'subnets': ['10.40.0.0/16'],
          'pageSize': 10,
          'includeSwitches': true,
        },
      );
      final snap = await nd.poll();
      expect(recorder.to('/search/device'), hasLength(1));
      expect(
        snap.identities.where((i) => i.deviceType == 'Network device'),
        hasLength(state.network.switches.length),
      );
      await nd.close();
    });

    test('stops at the request budget and reports partial data', () async {
      final nd = source(
        options: {
          'subnets': ['10.40.0.0/16'],
          'pageSize': 10,
          'maxRequestsPerPoll': 10,
        },
      );
      final snap = await nd.poll();
      expect(recorder.sent, hasLength(10));
      expect(snap.health.status, SourceStatus.degraded);
      expect(snap.health.message, contains('Stopped after 10 requests'));
      await nd.close();
    });

    test('falls back when include=ips is not supported', () async {
      state.supportsInclude = false;
      final vlan = attachmentsIn('SCI').first.vlan;
      final nd = source(
        options: {
          'vlans': [int.parse(vlan)],
        },
      );
      final snap = await nd.poll();
      expect(snap.health.status, SourceStatus.degraded);
      expect(snap.health.message, contains('2.109002'));
      expect(snap.identities, isNotEmpty);
      expect(snap.identities.every((i) => i.ip == null), isTrue);
      expect(
        recorder
            .to('/nodes')
            .map((r) => r.url.queryParameters['include'])
            .toList(),
        ['ips', null],
      );
      await nd.close();
    });

    test('vlans only: switches are named from their device object', () async {
      final a = attachmentsIn('LIB').first;
      final nd = source(
        options: {
          'vlans': [int.parse(a.vlan)],
        },
      );
      var snap = await nd.poll();
      expect(snap.health.status, SourceStatus.ok, reason: snap.health.message);
      expect(snap.identities, isNotEmpty);
      for (final identity in snap.identities) {
        expect(identity.extra['switch'], a.access.name);
        expect(identity.extra['switchIp'], a.access.ip);
        expect(identity.extra['port'], startsWith('GigabitEthernet'));
      }
      expect(recorder.sent.map((r) => r.url.path), [
        '/netdisco/api/v1/object/vlan/${a.vlan}/nodes',
        '/netdisco/api/v1/object/device/${a.access.ip}',
      ]);
      // The name is kept: the next poll reads the VLAN only.
      recorder.sent.clear();
      snap = await nd.poll();
      expect(snap.identities.first.extra['switch'], a.access.name);
      expect(recorder.sent, hasLength(1));
      await nd.close();
    });

    test('ips and macs in the options are looked up', () async {
      final [a, b, ...] = attachmentsIn('LIB');
      final nd = source(
        options: {
          'ips': [a.device.ip],
          'macs': [b.device.mac],
        },
      );
      final snap = await nd.poll();
      expect(snap.identities.map((i) => i.nativeId), [
        ...[a.device.mac, b.device.mac]..sort(),
      ]);
      await nd.close();
    });

    test('tenant routes', () async {
      final nd = source(
        options: {
          'tenant': 'campus',
          'subnets': [building('SCI').subnet],
        },
      );
      final snap = await nd.poll();
      expect(snap.identities, isNotEmpty);
      expect(
        recorder.sent.first.url.path,
        '/netdisco/t/campus/api/v1/search/device',
      );
      await nd.close();
    });
  });

  group('reportOnline', () {
    test('fresh active nodes are Online; never Offline', () async {
      final sci = building('SCI');
      final nd = source(
        options: {
          'subnets': [sci.subnet],
          'reportOnline': true,
        },
      );
      var snap = await nd.poll();
      expect(snap.observations, hasLength(snap.identities.length));
      expect(
        snap.observations.map((o) => o.state),
        everyElement(ObservedState.online),
      );
      expect(snap.observations.first.observedAt, DateTime(2026, 12, 23, 10));

      mocks.sim.setScenario('building-power');
      mocks.sim.advance(const Duration(hours: 1));
      snap = await nd.poll();
      // active_only drops the nodes that went dark; ask for them directly.
      final dark = attachmentsIn('SCI').first;
      final [identity] = await nd.lookup(ips: [dark.device.ip]);
      expect(identity.extra['nodeActive'], 'false');
      expect(
        snap.observations.map((o) => o.state),
        isNot(contains(ObservedState.offline)),
      );
      await nd.close();
    });

    test('a node gone from the forwarding table is Unknown', () async {
      final dark = attachmentsIn('SCI')
          .firstWhere((a) => !a.device.baselineOffline);
      final nd = source(
        options: {
          'ips': [dark.device.ip],
          'reportOnline': true,
        },
      );
      var [observation] = (await nd.poll()).observations;
      expect(observation.state, ObservedState.online);

      mocks.sim.setScenario('building-power');
      mocks.sim.advance(const Duration(hours: 1));
      final snap = await nd.poll();
      expect(snap.identities.single.extra['nodeActive'], 'false');
      [observation] = snap.observations;
      expect(observation.nativeId, dark.device.mac);
      expect(observation.state, ObservedState.unknown);
      expect(observation.detail, contains('forwarding table'));
      await nd.close();
    });

    test('nodes last seen too long ago are Unknown', () async {
      final nd = source(
        options: {
          'subnets': [building('SCI').subnet],
          'reportOnline': true,
          'freshnessMinutes': 30,
        },
      );
      mocks.sim.advance(const Duration(minutes: 35));
      final snap = await nd.poll();
      expect(snap.observations, isNotEmpty);
      expect(
        snap.observations.map((o) => o.state),
        everyElement(ObservedState.unknown),
      );
      expect(snap.observations.first.detail, contains('more than 30 minutes'));
      await nd.close();
    });
  });

  group('lookup', () {
    test('IP to MAC to edge port, skipping the core uplink', () async {
      final a = attachmentsIn('ENG').first;
      final nd = source();
      final [identity] = await nd.lookup(ips: [a.device.ip]);
      expect(identity.mac, a.device.mac);
      expect(identity.ip, a.device.ip);
      expect(identity.extra['switch'], a.access.name);
      expect(identity.extra['port'], a.edgePort);
      expect(identity.extra['portStatus'], 'up');
      final paths = recorder.sent.map((r) => r.url.path).toList();
      expect(paths.where((p) => p.endsWith('/search/node')), hasLength(2));
      // The core sighting was checked and dropped as an uplink.
      expect(
        paths.where((p) => p.contains('/object/device/10.40.0.2/port/')),
        hasLength(1),
      );
      expect(recorder.methods, everyElement('GET'));
      await nd.close();
    });

    test('a MAC in any format', () async {
      final a = attachmentsIn('ENG')[1];
      final nd = source();
      final dashed = a.device.mac.replaceAll(':', '-').toLowerCase();
      final [identity] = await nd.lookup(macs: [dashed]);
      expect(identity.nativeId, a.device.mac);
      expect(identity.ip, a.device.ip);
      await nd.close();
    });

    test('an old IP still resolves to its MAC, marked inactive', () async {
      final a = state.network.attachments.firstWhere(
        (a) => a.device.staleIp != null,
      );
      final nd = source();
      final [identity] = await nd.lookup(ips: [a.device.staleIp!]);
      expect(identity.mac, a.device.mac);
      expect(identity.ip, a.device.staleIp);
      await nd.close();
    });

    test('unknown and invalid addresses give nothing', () async {
      final nd = source();
      expect(await nd.lookup(ips: ['10.99.0.1', 'bogus']), isEmpty);
      expect(await nd.lookup(), isEmpty);
      expect(
        () => nd.lookup(ips: [for (var i = 1; i <= 65; i++) '10.40.11.$i']),
        throwsArgumentError,
      );
      await nd.close();
    });
  });

  group('source down', () {
    test('503 is unreachable, never a device state', () async {
      state.forcedStatus = 503;
      final nd = source(
        options: {
          'subnets': [building('SCI').subnet],
          'reportOnline': true,
        },
      );
      expect((await nd.testConnection()).status, SourceStatus.unreachable);
      await expectLater(nd.poll, throwsA(isA<SourceUnreachableException>()));
      expect(nd.health.status, SourceStatus.unreachable);
      await nd.close();
    });

    test('a closed port is unreachable', () async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final nd = source(
        baseUrl: Uri.parse('http://127.0.0.1:$port/netdisco'),
        options: {
          'subnets': [building('SCI').subnet],
        },
      );
      expect((await nd.testConnection()).status, SourceStatus.unreachable);
      await expectLater(nd.poll, throwsA(isA<SourceUnreachableException>()));
      await nd.close();
    });

    test('login mode against a down server never signs out', () async {
      state.forcedStatus = 503;
      final nd = source(login: true);
      expect((await nd.testConnection()).status, SourceStatus.unreachable);
      await nd.close();
      expect(recorder.to('/logout'), isEmpty);
    });
  });

  test('no adapter request uses a write method beyond the login', () async {
    final nd = source(
      login: true,
      options: {
        'subnets': ['10.40.11.0/24', '10.40.12.0/24'],
        'vlans': [211],
        'ips': [attachmentsIn('ENG').first.device.ip],
        'includeSwitches': true,
        'reportOnline': true,
      },
    );
    await nd.testConnection();
    await nd.poll();
    await nd.lookup(macs: [attachmentsIn('LIB').first.device.mac]);
    await nd.close();
    for (final r in recorder.sent) {
      if (r.method == 'GET') continue;
      expect(r.method, 'POST');
      expect(r.url.path, '/netdisco/login');
    }
    expect(state.writeAttempts, 0);
    expect(recorder.to('/logout'), hasLength(1));
  });
}
