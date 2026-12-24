import 'dart:async';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const password = 'Correct-Horse-9';
const cookieValue = 'c00kie-s3ssion-value';

/// A scriptable fake GVE that records every request.
final class FakeGve {
  final List<http.Request> requests = [];
  bool loggedIn = false;
  int signIns = 0;

  /// Answers by path suffix; defaults below.
  final Map<String, http.Response Function(http.Request)> routes = {};

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    for (final MapEntry(:key, :value) in routes.entries) {
      if (path.endsWith(key)) return value(request);
    }
    if (path.endsWith('/GVE/api/auth')) {
      signIns++;
      final fields = Uri.splitQueryString(request.body);
      if (fields['Password'] != password) {
        return http.Response('{"Message":"bad"}', 401, request: request);
      }
      loggedIn = true;
      return http.Response(
        '{}',
        200,
        request: request,
        headers: {
          'set-cookie':
              'S=$cookieValue; Path=/; HttpOnly,L=en; Expires=Wed, 01 Jan '
              '2031 00:00:00 GMT',
        },
      );
    }
    if (!loggedIn ||
        request.headers['Cookie'] != 'S=$cookieValue; L=en' &&
            request.headers['cookie'] != 'S=$cookieValue; L=en') {
      return http.Response('{"Message":"denied"}', 401, request: request);
    }
    if (path.endsWith('/rooms')) return json(request, {'Rooms': rooms});
    if (path.endsWith('/devices')) return json(request, {'Devices': devices});
    if (path.endsWith('/controllers')) {
      return json(request, {'Controllers': controllers});
    }
    final model = RegExp(r'/devices/model/(\w+)$').firstMatch(path);
    if (model != null) {
      return json(request, {
        'Model': {
          'ModelId': model[1],
          'ModelName': 'PJ-${model[1]}',
          'ManufacturerId': 12,
        },
      });
    }
    if (path.endsWith('/devices/manufacturer/12')) {
      return json(request, {
        'Manufacturer': {'ManufacturerId': 12, 'ManufacturerName': 'Acme'},
      });
    }
    return http.Response('{}', 404, request: request);
  });

  List<Object?> rooms = [
    {'RoomId': 1, 'RoomName': 'SCI 101'},
  ];
  List<Object?> devices = [
    {
      'DeviceId': 7,
      'RoomId': 1,
      'ControllerId': 3,
      'ModelId': 311,
      'DeviceName': 'Projector',
      'DeviceType': 'Video_Projector',
      'Status': 'Active',
      'LiveStatus': {'Connection': 'Disconnected'},
    },
  ];
  List<Object?> controllers = [
    {
      'ControllerId': 3,
      'RoomId': 1,
      'IsOnline': true,
      'NetworkSettings': {'IPAddress': '10.20.31.15'},
    },
  ];

  static http.Response json(http.Request request, Object body) => http.Response(
    jsonEncode(body),
    200,
    request: request,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  /// `METHOD path` of every request.
  List<String> get log => [
    for (final r in requests) '${r.method} ${r.url.path}',
  ];

  int count(String suffix) =>
      requests.where((r) => r.url.path.endsWith(suffix)).length;
}

final class MutableSecrets implements SecretResolver {
  MutableSecrets(this.value);
  String? value;

  @override
  Future<String?> read(String secretRef) async =>
      secretRef == 'gve-password' ? value : null;
}

SourceConfig gveConfig({
  String base = 'https://gve.example.edu',
  Map<String, Object?> options = const {},
  String? secretRef = 'gve-password',
}) => SourceConfig(
  id: 'gve-main',
  kind: SourceKind.gve,
  label: 'GVE',
  baseUrl: Uri.parse(base),
  options: {'username': 'svc-adr', 'lookupModels': false, ...options},
  secretRef: secretRef,
);

void main() {
  late FakeGve server;
  late MutableSecrets secrets;
  late DateTime now;
  late Clock testClock;

  setUp(() {
    server = FakeGve();
    secrets = MutableSecrets(password);
    now = DateTime.utc(2026, 12, 23, 18);
    testClock = Clock(() => now);
  });

  GveSource source({
    SourceConfig? config,
    Duration timeout = const Duration(seconds: 5),
  }) => GveSource(
    config ?? gveConfig(),
    secrets,
    inner: server.client,
    clock: testClock,
    timeout: timeout,
  );

  test('signs in with a form, then reads with every session cookie', () async {
    final gve = source();
    final snapshot = await gve.poll();
    final auth = server.requests.first;
    expect(auth.method, 'POST');
    expect(auth.url.toString(), 'https://gve.example.edu/GVE/api/auth');
    expect(
      auth.headers['content-type'],
      startsWith('application/x-www-form-urlencoded'),
    );
    expect(Uri.splitQueryString(auth.body), {
      'UserName': 'svc-adr',
      'Password': password,
    });
    expect(server.log.skip(1), [
      'GET /GVE/api/rooms',
      'GET /GVE/api/devices',
      'GET /GVE/api/controllers',
    ]);
    for (final r in server.requests.skip(1)) {
      expect(
        r.headers['Cookie'] ?? r.headers['cookie'],
        'S=$cookieValue; L=en',
      );
      expect(r.headers['Accept'], 'application/json');
    }
    expect(snapshot.health.status, SourceStatus.ok);
    expect(snapshot.fetchedAt, now);
    expect(snapshot.identities.map((i) => i.key), [
      'gve-main/controller:3',
      'gve-main/device:7',
    ]);
    expect(snapshot.observations.last.state, ObservedState.offline);
    expect(gve.health.status, SourceStatus.ok);
    expect(gve.watch(), isNull);
    await gve.close();
  });

  test('reuses the session across polls', () async {
    final gve = source();
    await gve.poll();
    await gve.poll();
    expect(server.signIns, 1);
    expect(server.requests.where((r) => r.method != 'GET'), hasLength(1));
  });

  test('accepts a base URL that already ends in /GVE/api/', () async {
    final gve = source(
      config: gveConfig(base: 'https://gve.example.edu:8443/GVE/api/'),
    );
    await gve.poll();
    expect(
      server.requests.first.url.toString(),
      'https://gve.example.edu:8443/GVE/api/auth',
    );
  });

  group('session renewal', () {
    test('signs in once more when the session has ended', () async {
      final gve = source();
      await gve.poll();
      server.loggedIn = false;
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      expect(server.signIns, 2);
      expect(server.log.sublist(4), [
        'GET /GVE/api/rooms',
        'POST /GVE/api/auth',
        'GET /GVE/api/rooms',
        'GET /GVE/api/devices',
        'GET /GVE/api/controllers',
      ]);
    });

    test('an HTML login page counts as an ended session', () async {
      final gve = source();
      await gve.poll();
      var served = false;
      server.routes['/rooms'] = (request) {
        if (served) {
          return FakeGve.json(request, {'Rooms': server.rooms});
        }
        served = true;
        return http.Response(
          '<!DOCTYPE html><html><body>Sign in</body></html>',
          200,
          request: request,
          headers: {'content-type': 'text/html'},
        );
      };
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      expect(server.signIns, 2);
    });

    test('a redirect is not followed and counts as an ended session', () async {
      final gve = source();
      await gve.poll();
      var redirected = false;
      server.routes['/rooms'] = (request) {
        if (redirected) return FakeGve.json(request, {'Rooms': server.rooms});
        redirected = true;
        return http.Response(
          '',
          302,
          request: request,
          headers: {'location': 'https://sso.example.org/login?app=gve'},
        );
      };
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      expect(server.signIns, 2);
      expect(server.requests.map((r) => r.url.host).toSet(), {
        'gve.example.edu',
      }, reason: 'no request leaves the configured server');
    });

    test('a refusal after signing in again is an auth failure', () async {
      final gve = source();
      await gve.poll();
      server.routes['/devices'] = (request) =>
          http.Response('{}', 403, request: request);
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      // rooms OK, devices 403 -> sign in -> rooms OK, devices 403 -> fail.
      expect(server.signIns, 2);
      expect(gve.health.status, SourceStatus.authFailed);
      expect(gve.health.lastSuccess, now);
    });
  });

  group('rejected password', () {
    test('fails with authFailed and is not retried for 15 minutes', () async {
      secrets.value = 'wrong';
      final gve = source();
      await expectLater(
        gve.poll(),
        throwsA(
          isA<SourceAuthException>().having(
            (e) => e.message,
            'message',
            contains('rejected'),
          ),
        ),
      );
      expect(server.signIns, 1);
      expect(gve.health.status, SourceStatus.authFailed);

      now = now.add(const Duration(minutes: 14));
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      expect(server.signIns, 1, reason: 'same password, inside the backoff');

      now = now.add(const Duration(minutes: 2));
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      expect(server.signIns, 2, reason: 'backoff over');
    });

    test('a new password is tried at once', () async {
      secrets.value = 'wrong';
      final gve = source();
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      secrets.value = password;
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      expect(server.signIns, 2);
    });

    test(
      'testConnection, which the user starts, ignores the backoff',
      () async {
        secrets.value = 'wrong';
        final gve = source();
        await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
        final health = await gve.testConnection();
        expect(health.status, SourceStatus.authFailed);
        expect(server.signIns, 2);
      },
    );

    test(
      'rooms without a "Rooms" list after signing in is a rejection',
      () async {
        // The vendor doc's rule: a sign-in worked only if /rooms then answers
        // with a Rooms array.
        server.routes['/rooms'] = (request) =>
            FakeGve.json(request, {'Message': 'Authorization denied.'});
        final gve = source();
        await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
        expect(gve.health.status, SourceStatus.authFailed);
        await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
        expect(server.signIns, 1, reason: 'not sent again inside the backoff');
      },
    );

    test('a later success with the same password ends the backoff', () async {
      var accountLocked = true;
      server.routes['/GVE/api/auth'] = (request) {
        server.signIns++;
        if (accountLocked) {
          return http.Response('{}', 401, request: request);
        }
        server.loggedIn = true;
        return http.Response(
          '{}',
          200,
          request: request,
          headers: {'set-cookie': 'S=$cookieValue,L=en'},
        );
      };
      final gve = source();
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      // The administrator unlocks the account and the user tests again.
      accountLocked = false;
      expect((await gve.testConnection()).status, SourceStatus.ok);
      // The session ends within 15 minutes of the rejection.
      now = now.add(const Duration(minutes: 5));
      server.loggedIn = false;
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      expect(server.signIns, 3);
    });

    test('a 200 sign-in followed by a login page counts as rejected', () async {
      server.routes['/GVE/api/auth'] = (request) {
        server.signIns++;
        return http.Response('{"error":"bad"}', 200, request: request);
      };
      final gve = source();
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
      expect(server.signIns, 1);
    });
  });

  group('failures', () {
    test('a list without its top-level key fails the poll', () async {
      server.routes['/devices'] = (request) =>
          FakeGve.json(request, {'Items': []});
      final gve = source();
      await expectLater(
        gve.poll(),
        throwsA(
          isA<SourceProtocolException>().having(
            (e) => e.message,
            'message',
            contains('"Devices"'),
          ),
        ),
      );
      expect(gve.health.status, SourceStatus.degraded);
    });

    test('a body that is not JSON fails the poll', () async {
      server.routes['/rooms'] = (request) =>
          http.Response('not json', 200, request: request);
      await expectLater(
        source().poll(),
        throwsA(isA<SourceProtocolException>()),
      );
    });

    test('5xx is unreachable', () async {
      server.routes['/controllers'] = (request) =>
          http.Response('busy', 503, request: request);
      final gve = source();
      await expectLater(gve.poll(), throwsA(isA<SourceUnreachableException>()));
      expect(gve.health.status, SourceStatus.unreachable);
    });

    test('a sign-in that hangs is unreachable', () async {
      final hanging = MockClient(
        (request) => Completer<http.Response>().future,
      );
      final gve = GveSource(
        gveConfig(),
        secrets,
        inner: hanging,
        timeout: const Duration(milliseconds: 50),
      );
      await expectLater(gve.poll(), throwsA(isA<SourceUnreachableException>()));
    });

    test('a missing sign-in endpoint says to check the address', () async {
      server.routes['/GVE/api/auth'] = (request) =>
          http.Response('', 404, request: request);
      final health = await source().testConnection();
      expect(health.status, SourceStatus.degraded);
      expect(health.message, contains('Check the server address'));
    });

    test('an unexpected error still fails as a SourceException', () async {
      final gve = source();
      server.routes['/devices'] = (request) => throw StateError('boom');
      await expectLater(
        gve.poll(),
        throwsA(
          isA<SourceProtocolException>().having(
            (e) => e.message,
            'message',
            isNot(contains('boom')),
          ),
        ),
      );
      expect(gve.health.status, SourceStatus.degraded);
    });

    test('malformed records make the snapshot degraded', () async {
      server.devices = [...server.devices, 'junk'];
      final snapshot = await source().poll();
      expect(snapshot.health.status, SourceStatus.degraded);
      expect(snapshot.health.message, contains('Skipped 1 record'));
      expect(snapshot.identities, hasLength(2));
    });
  });

  group('configuration', () {
    for (final (name, config, secret) in [
      ('plain http', gveConfig(base: 'http://gve.example.edu'), password),
      ('no user name', gveConfig(options: {'username': null}), password),
      ('no secret reference', gveConfig(secretRef: null), password),
      ('no saved password', gveConfig(), null),
      (
        'a malformed TLS pin',
        gveConfig(options: {TlsTrust.pinnedSha256Option: 'abc'}),
        password,
      ),
    ]) {
      test('$name is misconfigured and sends nothing', () async {
        secrets.value = secret;
        final gve = GveSource(
          config,
          secrets,
          // A malformed pin is only detected when the TLS client is built.
          inner: name.contains('TLS') ? null : server.client,
          clock: testClock,
        );
        final health = await gve.testConnection();
        expect(health.status, SourceStatus.misconfigured);
        expect(health.sourceId, 'gve-main');
        await expectLater(
          gve.poll(),
          throwsA(
            isA<SourceConfigException>().having(
              (e) => e.sourceId,
              'sourceId',
              'gve-main',
            ),
          ),
        );
        expect(server.requests, isEmpty);
        await gve.close();
      });
    }

    test('a closed source refuses to poll', () async {
      final gve = source();
      await gve.close();
      await expectLater(gve.poll(), throwsA(isA<SourceConfigException>()));
    });
  });

  group('testConnection', () {
    test('signs in fresh and counts rooms', () async {
      final gve = source();
      await gve.poll();
      final health = await gve.testConnection();
      expect(health.status, SourceStatus.ok);
      expect(health.message, 'Signed in. GVE lists 1 room.');
      expect(server.signIns, 2);
      expect(server.log.last, 'GET /GVE/api/rooms');
    });

    test('never throws', () async {
      server.routes['/rooms'] = (request) => throw StateError('boom');
      final health = await source().testConnection();
      expect(health.status, isNot(SourceStatus.ok));
    });
  });

  group('model lookups', () {
    test('are made once per ID and fill model and manufacturer', () async {
      server.devices = [
        for (final (id, model) in [(1, 311), (2, 311), (3, 'ABC'), (4, '../x')])
          {
            'DeviceId': id,
            'RoomId': 1,
            'ModelId': model,
            'DeviceType': 'Video_Projector',
            'Status': 'Active',
            'LiveStatus': {'Connection': 'Connected'},
          },
      ];
      final gve = source(config: gveConfig(options: {'lookupModels': true}));
      var snapshot = await gve.poll();
      final byId = {for (final i in snapshot.identities) i.nativeId: i};
      expect(byId['device:1']!.model, 'PJ-311');
      expect(byId['device:1']!.manufacturer, 'Acme');
      expect(byId['device:3']!.model, 'PJ-ABC');
      expect(byId['device:4']!.model, isNull, reason: 'unsafe ID skipped');
      expect(server.count('/devices/model/311'), 1);
      expect(server.count('/devices/manufacturer/12'), 1);

      snapshot = await gve.poll();
      expect(server.count('/devices/model/311'), 1);
      expect(server.count('/devices/model/ABC'), 1);
      expect(
        snapshot.identities.firstWhere((i) => i.nativeId == 'device:2').model,
        'PJ-311',
      );
    });

    test('a lookup GVE does not offer never fails the poll', () async {
      server.routes['/devices/model/311'] = (request) =>
          http.Response('nope', 404, request: request);
      final gve = source(config: gveConfig(options: {'lookupModels': true}));
      final snapshot = await gve.poll();
      expect(snapshot.health.status, SourceStatus.ok);
      await gve.poll();
      expect(server.count('/devices/model/311'), 1, reason: 'cached miss');
    });

    test('a refused lookup keeps the session', () async {
      // Signing in again on every poll because the optional lookups need a
      // permission the account lacks would flood GVE with sign-ins.
      server.routes['/devices/model/311'] = (request) =>
          http.Response('{}', 403, request: request);
      final gve = source(config: gveConfig(options: {'lookupModels': true}));
      await gve.poll();
      await gve.poll();
      await gve.poll();
      expect(server.signIns, 1);
    });

    test('lookups are only made for devices that are reported', () async {
      server.rooms = [
        {'RoomId': 1, 'RoomName': 'SCI 101'},
        {'RoomId': 2, 'RoomName': 'ART 220'},
      ];
      server.devices = [
        for (final (id, room, type, model) in [
          (1, 1, 'Video_Projector', 311),
          (2, 1, 'Switcher', 400),
          (3, 2, 'Video_Projector', 500),
        ])
          {
            'DeviceId': id,
            'RoomId': room,
            'ModelId': model,
            'DeviceType': type,
            'Status': 'Active',
            'LiveStatus': {'Connection': 'Connected'},
          },
      ];
      final gve = source(
        config: gveConfig(
          options: {
            'lookupModels': true,
            'deviceTypes': ['Video_Projector'],
            'ignoreRooms': ['art-220'],
          },
        ),
      );
      await gve.poll();
      expect(server.count('/devices/model/311'), 1);
      expect(server.count('/devices/model/400'), 0);
      expect(server.count('/devices/model/500'), 0);
    });

    test('an outage during lookups is retried next poll', () async {
      var down = true;
      server.routes['/devices/model/311'] = (request) => down
          ? http.Response('busy', 503, request: request)
          : FakeGve.json(request, {
              'Model': {'ModelName': 'PJ-311'},
            });
      final gve = source(config: gveConfig(options: {'lookupModels': true}));
      expect((await gve.poll()).health.status, SourceStatus.ok);
      down = false;
      final snapshot = await gve.poll();
      expect(server.count('/devices/model/311'), 2);
      expect(
        snapshot.identities.firstWhere((i) => i.nativeId == 'device:7').model,
        'PJ-311',
      );
    });
  });

  group('read-only and secrets', () {
    test('only GET is sent, apart from the one sign-in POST', () async {
      final gve = source(config: gveConfig(options: {'lookupModels': true}));
      await gve.poll();
      server.loggedIn = false;
      await gve.poll();
      await gve.testConnection();
      for (final r in server.requests) {
        if (r.method == 'POST') {
          expect(r.url.path, '/GVE/api/auth');
        } else {
          expect(r.method, 'GET');
        }
      }
    });

    test('password and cookie never appear in text the app shows', () async {
      final gve = source();
      final texts = <String>[];
      final snapshot = await gve.poll();
      texts
        ..add(jsonEncode(snapshot.toJson()))
        ..add('$gve')
        ..add('${gve.health}')
        ..add(gve.health.message ?? '');
      server.routes['/devices'] = (request) =>
          http.Response('{}', 403, request: request);
      try {
        await gve.poll();
      } on SourceException catch (e) {
        texts
          ..add('$e')
          ..add(jsonEncode(e.toHealth('x', attemptedAt: now).toJson()));
      }
      secrets.value = 'wrong';
      server.loggedIn = false;
      texts.add(jsonEncode((await gve.testConnection()).toJson()));
      for (final text in texts) {
        expect(text, isNot(contains(password)));
        expect(text, isNot(contains(cookieValue)));
        expect(text, isNot(contains('wrong')));
      }
    });
  });

  test('timestamps are UTC even with a local clock', () async {
    testClock = Clock(() => DateTime(2026, 12, 23, 9));
    final snapshot = await source().poll();
    expect(snapshot.fetchedAt.isUtc, isTrue);
    expect(snapshot.observations.every((o) => o.observedAt.isUtc), isTrue);
    expect(snapshot.health.lastAttempt!.isUtc, isTrue);
  });

  test('createGveSource builds a GveSource', () async {
    final gve = createGveSource(gveConfig(), secrets, inner: server.client);
    expect(gve.id, 'gve-main');
    expect(gve.kind, SourceKind.gve);
    final DeviceSourceFactory factory = createGveSource;
    expect(factory, isNotNull);
    await gve.close();
  });
}
