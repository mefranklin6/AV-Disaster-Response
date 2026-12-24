import 'dart:async';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _key = 'k3y-THAT-must-never-leak-0123456789';

/// A scripted NetDisco: [reply] answers each request.
class FakeNetdisco {
  final List<http.Request> requests = [];
  bool closed = false;

  http.Response Function(http.Request request) reply = (request) =>
      http.Response('[]', 200, headers: _json, request: request);

  /// When set, answers instead of [reply], so a test can hold a response.
  Future<http.Response> Function(http.Request request)? replyLater;

  late final http.Client client = _Closable(
    MockClient((request) async {
      requests.add(request);
      return replyLater?.call(request) ?? reply(request);
    }),
    () => closed = true,
  );
}

class _Closable extends http.BaseClient {
  _Closable(this._inner, this._onClose);

  final http.Client _inner;
  final void Function() _onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    _onClose();
    _inner.close();
  }
}

const _json = {'content-type': 'application/json'};

void main() {
  late FakeNetdisco server;

  setUp(() => server = FakeNetdisco());

  NetdiscoSource source({
    Map<String, Object?> options = const {},
    Uri? baseUrl,
    bool noBaseUrl = false,
    String secret = _key,
  }) => createNetdiscoSource(
    SourceConfig(
      id: 'nd',
      kind: SourceKind.netdisco,
      label: 'NetDisco',
      baseUrl: noBaseUrl
          ? null
          : baseUrl ?? Uri.parse('https://netdisco.example.edu/'),
      options: options,
      secretRef: 'netdisco',
    ),
    InMemorySecretResolver({'netdisco': secret}),
    inner: server.client,
    clock: Clock.fixed(DateTime(2026, 12, 23, 10, 20)),
  );

  http.Response json(http.Request r, Object? body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: _json, request: r);

  void expectNoLeak(Object? value) {
    expect('$value', isNot(contains(_key)));
  }

  group('answers that mean "not signed in"', () {
    final cases = <String, http.Response Function(http.Request)>{
      'JSON 401': (r) => http.Response(
        '{"error": "not authorized"}',
        401,
        headers: _json,
        request: r,
      ),
      '302 to /login': (r) =>
          http.Response('', 302, headers: {'location': '/login'}, request: r),
      'HTML 200': (r) => http.Response(
        '<html>login</html>',
        200,
        headers: {'content-type': 'text/html'},
        request: r,
      ),
      'non-JSON 200': (r) => http.Response('nope', 200, request: r),
      'JSON 403 without a role message': (r) => http.Response(
        '{"error": "forbidden"}',
        403,
        headers: _json,
        request: r,
      ),
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      test(key, () async {
        server.reply = value;
        final nd = source();
        final health = await nd.testConnection();
        expect(health.status, SourceStatus.authFailed, reason: health.message);
        expectNoLeak(health.message);
        expect(server.requests, hasLength(1));
        await nd.close();
      });
    }
  });

  test('403 for a missing role says so', () async {
    server.reply = (r) => http.Response(
      '{"error": "insufficient role for this endpoint"}',
      403,
      headers: _json,
      request: r,
    );
    final nd = source();
    final health = await nd.testConnection();
    expect(health.status, SourceStatus.authFailed);
    expect(health.message, contains('role'));
    await nd.close();
  });

  test('5xx is unreachable', () async {
    server.reply = (r) => http.Response('oops', 502, request: r);
    final nd = source(
      options: {
        'subnets': ['10.40.11.0/24'],
      },
    );
    expect((await nd.testConnection()).status, SourceStatus.unreachable);
    await expectLater(nd.poll, throwsA(isA<SourceUnreachableException>()));
    await nd.close();
  });

  test('a null body is "no data", not an error', () async {
    server.reply = (r) =>
        http.Response('null', 200, headers: _json, request: r);
    final nd = source();
    expect(await nd.lookup(ips: ['10.40.11.20']), isEmpty);
    await nd.close();
  });

  test('one failing VLAN degrades the poll, it does not fail it', () async {
    server.reply = (r) {
      if (r.url.path.contains('/vlan/212/')) {
        return http.Response('{"error": "boom"}', 500, request: r);
      }
      return http.Response(
        jsonEncode([
          {
            'mac': '00:05:a6:00:00:01',
            'switch': '10.40.11.2',
            'port': 'GigabitEthernet1/0/1',
            'vlan': '211',
            'active': true,
            'time_last': '2026-12-23 10:00:00',
            'ips': [
              {
                'mac': '00:05:a6:00:00:01',
                'ip': '10.40.11.20',
                'active': true,
                'time_last': '2026-12-23 10:00:00',
              },
            ],
          },
        ]),
        200,
        headers: _json,
        request: r,
      );
    };
    final nd = source(
      options: {
        'vlans': [211, 212],
      },
    );
    final snap = await nd.poll();
    expect(snap.health.status, SourceStatus.degraded);
    expect(snap.health.message, '1 of 2 NetDisco queries failed.');
    expect(snap.identities.single.ip, '10.40.11.20');
    await nd.close();
  });

  test(
    'requests carry the bare key and Accept, never follow redirects',
    () async {
      final nd = source();
      await nd.testConnection();
      final request = server.requests.single;
      expect(request.headers['Authorization'], _key);
      expect(request.headers['Accept'], 'application/json');
      expect(request.followRedirects, isFalse);
      expect(request.url.path, '/api/v1/search/device');
      expect(request.url.queryParameters, {
        'ip': '127.0.0.1/32',
        'limit': '1',
        'offset': '0',
      });
      await nd.close();
    },
  );

  test('a path prefix is kept and port names are percent-encoded', () async {
    server.reply = (r) {
      if (r.url.path.endsWith('/search/node') &&
          r.url.queryParameters['q'] == '00:05:a6:00:00:01') {
        return http.Response(
          jsonEncode({
            'ips': <Object?>[],
            'sightings': [
              {
                'mac': '00:05:a6:00:00:01',
                'switch': '10.40.11.2',
                'port': 'GigabitEthernet1/0/14',
                'active': true,
              },
            ],
          }),
          200,
          headers: _json,
          request: r,
        );
      }
      return http.Response(
        '{"port": "GigabitEthernet1/0/14", "up": "down", "is_uplink": false}',
        200,
        headers: _json,
        request: r,
      );
    };
    final nd = source(baseUrl: Uri.parse('https://tools.example.edu/nd/'));
    final [identity] = await nd.lookup(macs: ['00:05:A6:00:00:01']);
    expect(identity.extra['portStatus'], 'down');
    expect(
      server.requests.last.url.toString(),
      'https://tools.example.edu/nd/api/v1/object/device/10.40.11.2/port/'
      'GigabitEthernet1%2F0%2F14',
    );
    expect(server.requests.first.url.path, '/nd/api/v1/search/node');
    await nd.close();
  });

  test('a request in flight at close cannot sign in again', () async {
    final held = Completer<void>();
    server.replyLater = (r) async {
      switch (r.url.path) {
        case '/login':
          return json(r, {'api_key': 'session-1', 'permanent': false});
        case '/logout':
          return http.Response('', 302, headers: {'location': '/'}, request: r);
      }
      await held.future;
      // close() has signed out by now, so the key is refused.
      return json(r, {'error': 'not authorized'}, 401);
    };
    final nd = source(
      options: {'authMode': 'login'},
      secret: jsonEncode({'username': 'svc', 'password': 'pw'}),
    );
    final checking = nd.testConnection();
    while (!server.requests.any((r) => r.url.path.endsWith('/device'))) {
      await Future<void>.delayed(Duration.zero);
    }
    final closing = nd.close();
    await Future<void>.delayed(Duration.zero);
    held.complete();
    await closing;
    final health = await checking;
    expect(health.status, isNot(SourceStatus.ok));
    final paths = server.requests.map((r) => '${r.method} ${r.url.path}');
    expect(paths.where((p) => p == 'POST /login'), hasLength(1));
    expect(paths.where((p) => p == 'GET /logout'), hasLength(1));
    expect(
      server.requests.singleWhere((r) => r.url.path == '/logout').headers,
      containsPair('Authorization', 'session-1'),
    );
  });

  group('bulk polls pick the edge port', () {
    Map<String, Object?> sighting(String sw, String port) => {
      'mac': '00:05:a6:00:00:01',
      'switch': sw,
      'port': port,
      'vlan': '211',
      'active': true,
      'time_last': '2026-12-23 10:00:00',
      'ips': [
        {
          'mac': '00:05:a6:00:00:01',
          'ip': '10.40.11.20',
          'active': true,
          'time_last': '2026-12-23 10:00:00',
        },
      ],
    };

    test('a tie with the uplink is settled by the port records', () async {
      // One active device on the access switch: its edge port and the core
      // downlink each carry one MAC, and the core sorts first by IP.
      server.reply = (r) => switch (r.url.path) {
        '/api/v1/object/vlan/211/nodes' => json(r, [
          sighting('10.40.0.2', 'TenGigabitEthernet1/0/1'),
          sighting('10.40.11.2', 'GigabitEthernet1/0/5'),
        ]),
        '/api/v1/object/device/10.40.0.2/port/TenGigabitEthernet1%2F0%2F1' =>
          json(r, {
            'port': 'TenGigabitEthernet1/0/1',
            'up': 'up',
            'is_uplink': true,
            'remote_ip': '10.40.11.2',
          }),
        '/api/v1/object/device/10.40.11.2/port/GigabitEthernet1%2F0%2F5' =>
          json(r, {
            'port': 'GigabitEthernet1/0/5',
            'up': 'up',
            'is_uplink': false,
          }),
        '/api/v1/object/device/10.40.11.2' => json(r, {
          'ip': '10.40.11.2',
          'name': 'sci-idf1-sw1',
          'snmp_comm': 'never-kept',
        }),
        _ => json(r, {'error': 'unexpected'}, 404),
      };
      final nd = source(
        options: {
          'vlans': [211],
        },
      );
      final snap = await nd.poll();
      expect(snap.health.status, SourceStatus.ok, reason: snap.health.message);
      final identity = snap.identities.single;
      expect(identity.extra['switch'], 'sci-idf1-sw1');
      expect(identity.extra['switchIp'], '10.40.11.2');
      expect(identity.extra['port'], 'GigabitEthernet1/0/5');
      expect(identity.extra['portStatus'], 'up');
      expect(jsonEncode(snap.toJson()), isNot(contains('never-kept')));
      await nd.close();
    });

    test('no port checks when the uplink carries more MACs', () async {
      server.reply = (r) => switch (r.url.path) {
        '/api/v1/object/vlan/211/nodes' => json(r, [
          sighting('10.40.0.2', 'Te1/0/1'),
          sighting('10.40.11.2', 'Gi1/0/5'),
          {
            ...sighting('10.40.0.2', 'Te1/0/1'),
            'mac': '00:05:a6:00:00:02',
            'ips': <Object?>[],
          },
          {
            ...sighting('10.40.11.2', 'Gi1/0/6'),
            'mac': '00:05:a6:00:00:02',
            'ips': <Object?>[],
          },
        ]),
        _ => json(r, {'error': 'unexpected'}, 404),
      };
      final nd = source(
        options: {
          'vlans': [211],
        },
      );
      final snap = await nd.poll();
      expect(snap.identities.map((i) => i.extra['port']), [
        'Gi1/0/5',
        'Gi1/0/6',
      ]);
      expect(
        server.requests.where((r) => r.url.path.contains('/port/')),
        isEmpty,
      );
      await nd.close();
    });
  });

  test(
    'switch and port names from NetDisco never become dot segments',
    () async {
      server.reply = (r) {
        if (r.url.path.endsWith('/search/node')) {
          return json(r, {
            'ips': <Object?>[],
            'sightings': [
              {
                'mac': '00:05:a6:00:00:01',
                'switch': '..',
                'port': '..',
                'active': true,
              },
            ],
          });
        }
        return json(r, {'error': 'unexpected'}, 404);
      };
      final nd = source();
      final [identity] = await nd.lookup(macs: ['00:05:a6:00:00:01']);
      expect(identity.extra['port'], '..');
      expect(server.requests.map((r) => r.url.path), ['/api/v1/search/node']);
      await nd.close();
    },
  );

  group('configuration errors', () {
    test('plain http to a campus host', () async {
      final nd = source(baseUrl: Uri.parse('http://netdisco.example.edu'));
      expect((await nd.testConnection()).status, SourceStatus.misconfigured);
      await expectLater(nd.poll, throwsA(isA<SourceConfigException>()));
      expect(server.requests, isEmpty);
      await nd.close();
      expect(server.closed, isTrue);
    });

    test('no address', () async {
      final nd = source(noBaseUrl: true);
      expect((await nd.testConnection()).status, SourceStatus.misconfigured);
      expect(nd.httpClient, isNull);
      await nd.close();
    });

    test('a subnet larger than a /16', () async {
      final nd = source(
        options: {
          'subnets': ['10.0.0.0/8'],
        },
      );
      final health = await nd.testConnection();
      expect(health.status, SourceStatus.misconfigured);
      expect(health.message, contains('/16'));
      await nd.close();
    });

    test('no keychain entry', () async {
      final nd = createNetdiscoSource(
        SourceConfig(
          id: 'nd',
          kind: SourceKind.netdisco,
          label: 'NetDisco',
          baseUrl: Uri.parse('https://netdisco.example.edu'),
        ),
        InMemorySecretResolver(),
        inner: server.client,
      );
      expect((await nd.testConnection()).status, SourceStatus.misconfigured);
      expect(server.requests, isEmpty);
      await nd.close();
    });

    test('the wrong kind is a programming error', () {
      expect(
        () => createNetdiscoSource(
          SourceConfig(id: 'g', kind: SourceKind.gve, label: 'GVE'),
          InMemorySecretResolver(),
        ),
        throwsArgumentError,
      );
    });
  });

  test('closed sources refuse work', () async {
    final nd = source();
    await nd.close();
    expect(server.closed, isTrue);
    expect(nd.poll, throwsStateError);
    expect(nd.lookup(ips: ['10.40.11.20']), throwsStateError);
    expect((await nd.testConnection()).status, SourceStatus.misconfigured);
  });

  test('secrets never appear in toString or snapshots', () async {
    server.reply = (r) => http.Response(
      jsonEncode([
        {
          'mac': '00:05:a6:00:00:01',
          'switch': '10.40.11.2',
          'port': 'Gi1/0/1',
          'active': true,
          'ips': <Object?>[],
        },
      ]),
      200,
      headers: _json,
      request: r,
    );
    final nd = source(
      options: {
        'vlans': [211],
      },
    );
    final snap = await nd.poll();
    expectNoLeak(nd);
    expectNoLeak(jsonEncode(snap.toJson()));
    expectNoLeak(nd.health.toJson());
    await nd.close();
  });
}
