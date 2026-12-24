import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  late MockServersHandle mocks;

  setUp(() async {
    mocks = await startMockServers(
      seed: 42,
      timeoutDelay: const Duration(milliseconds: 50),
    );
  });

  tearDown(() => mocks.close());

  Future<Map<String, Object?>> getJson(String path) async {
    final res = await http.get(mocks.baseUri.replace(path: path));
    expect(res.statusCode, 200, reason: res.body);
    return jsonDecode(res.body) as Map<String, Object?>;
  }

  Future<http.Response> post(String path, [Object? body]) => http.post(
    mocks.baseUri.replace(path: path),
    headers: {'content-type': 'application/json'},
    body: body == null ? null : jsonEncode(body),
  );

  test('binds to loopback only', () {
    expect(mocks.server.address.isLoopback, isTrue);
    expect(mocks.baseUri.host, '127.0.0.1');
    expect(mocks.server.port, greaterThan(0));
  });

  test('index lists every mounted source', () async {
    final index = await getJson('/');
    final prefixes = [
      for (final s in index['sources'] as List) (s as Map)['prefix'],
    ];
    expect(prefixes, ['/gve', '/avsm', '/netdisco', '/astra']);
  });

  test('each mock source is mounted under its prefix', () async {
    for (final source in mocks.sources) {
      final res = await http.get(
        mocks.uriFor(source).replace(path: '${source.mountPrefix}/anything'),
      );
      // Stubs answer 501 until their adapter is written; any status other
      // than the host's 404 proves the mount works.
      expect(res.statusCode, isNot(404), reason: source.name);
      expect(source.fakeCredentials, isNotEmpty);
    }
  });

  test('unknown paths are 404', () async {
    final res = await http.get(mocks.baseUri.replace(path: '/nope'));
    expect(res.statusCode, 404);
  });

  group('control API', () {
    test('GET state summarises the simulation', () async {
      final state = await getJson('/_control/state');
      expect(state['now'], defaultSimStart.toIso8601String());
      expect((state['scenario'] as Map)['name'], 'healthy');
      expect((state['clock'] as Map)['mode'], 'manual');
      expect((state['sources'] as Map)['gve'], 'up');
      final devices = state['devices'] as Map;
      expect(devices['total'], mocks.sim.campus.devices.length);
      expect(devices['offline'], devices['baselineOffline']);
      expect(state['scenarios'], contains('staged-recovery'));
    });

    test('POST scenario and advance change what is reported', () async {
      var res = await post('/_control/scenario', {'name': 'building-power'});
      expect(res.statusCode, 200);
      res = await post('/_control/advance', {'seconds': 180});
      expect(res.statusCode, 200);
      final state = jsonDecode(res.body) as Map<String, Object?>;
      expect((state['scenario'] as Map)['elapsedSeconds'], 180);
      final byBuilding = state['offlineByBuilding'] as Map;
      final sciCount = mocks.sim.campus.devices
          .where((d) => d.building.code == buildingPowerTarget)
          .length;
      expect(byBuilding[buildingPowerTarget], sciCount);
      expect(mocks.sim.now, defaultSimStart.add(const Duration(minutes: 3)));
    });

    test('POST reset restores the start', () async {
      await post('/_control/scenario', {'name': 'firmware-brick'});
      await post('/_control/advance', {'seconds': 600});
      final res = await post('/_control/reset');
      expect(res.statusCode, 200);
      expect(mocks.sim.now, defaultSimStart);
      expect(mocks.sim.scenario.name, 'healthy');
    });

    test('bad requests are rejected', () async {
      expect(
        (await post('/_control/scenario', {'name': 'nope'})).statusCode,
        404,
      );
      expect((await post('/_control/scenario', {'x': 1})).statusCode, 400);
      expect(
        (await post('/_control/advance', {'seconds': -5})).statusCode,
        400,
      );
      expect((await post('/_control/advance')).statusCode, 400);
      final res = await http.post(
        mocks.baseUri.replace(path: '/_control/advance'),
        body: '{not json',
      );
      expect(res.statusCode, 400);
    });

    test('GET scenarios and campus', () async {
      final scenarios = await getJson('/_control/scenarios');
      expect((scenarios['scenarios'] as List), hasLength(7));
      final campus = await getJson('/_control/campus');
      expect(campus['buildings'] as List, hasLength(12));
      final body = jsonEncode(campus);
      for (final e in mocks.sim.campus.schedule) {
        expect(body, isNot(contains(e.instructorName)));
      }
    });
  });

  group('source outages', () {
    test('a down source answers 503, then 504, then recovers', () async {
      final gveUri = mocks.baseUri.replace(path: '/gve/GVE/api/rooms');
      final avsmUri = mocks.baseUri.replace(path: '/avsm/api/v1/info');
      mocks.sim.setScenario('source-down');
      // Up: the GVE mock answers normally (401 without a session).
      expect((await http.get(gveUri)).statusCode, 401, reason: 'up');

      mocks.sim.advance(const Duration(minutes: 1));
      final down = await http.get(gveUri);
      expect(down.statusCode, 503);
      expect(down.headers['retry-after'], isNotNull);
      expect((await http.get(avsmUri)).statusCode, isNot(503));

      mocks.sim.advance(const Duration(minutes: 9));
      expect((await http.get(gveUri)).statusCode, 504);

      mocks.sim.advance(const Duration(minutes: 15));
      expect((await http.get(gveUri)).statusCode, 401, reason: 'recovered');
    });
  });

  test('a custom source list is mounted and validated', () async {
    final custom = await startMockServers(sources: [_EchoSource()]);
    addTearDown(custom.close);
    final res = await http.get(custom.baseUri.replace(path: '/echo/a/b'));
    expect(res.statusCode, 200);
    expect(res.body, 'a/b');

    expect(
      () => buildMockHandler(mocks.sim, [_EchoSource(), _EchoSource()]),
      throwsArgumentError,
    );
  });

  test('server is not reachable on a non-loopback address', () async {
    final external = await _firstNonLoopbackIPv4();
    if (external == null) {
      markTestSkipped('no non-loopback IPv4 interface');
      return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    addTearDown(() => client.close(force: true));
    await expectLater(
      client.get(external.address, mocks.server.port, '/'),
      throwsA(isA<SocketException>()),
    );
  });
}

Future<InternetAddress?> _firstNonLoopbackIPv4() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  for (final i in interfaces) {
    for (final a in i.addresses) {
      if (!a.isLoopback && !a.isLinkLocal) return a;
    }
  }
  return null;
}

final class _EchoSource implements MockSource {
  @override
  String get name => 'Echo';

  @override
  CampusSource get source => CampusSource.ping;

  @override
  String get mountPrefix => '/echo';

  @override
  Map<String, String> get fakeCredentials => const {};

  @override
  Handler build(Simulation sim) =>
      (request) => Response.ok(request.url.path);
}
