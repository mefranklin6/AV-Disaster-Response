import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  late MockServersHandle mocks;
  late Uri base;
  const gve = GveMockSource();

  Future<void> start({
    String scenario = 'healthy',
    GveMockSource source = gve,
  }) async {
    mocks = await startMockServers(
      seed: 42,
      scenario: scenario,
      timeoutDelay: const Duration(milliseconds: 50),
      sources: [source],
    );
    base = mocks.uriFor(source);
  }

  tearDown(() => mocks.close());

  Uri api(String path) => base.replace(path: '${base.path}/GVE/api/$path');

  Future<http.Response> signIn({
    String user = 'mock-gve-user',
    String password = 'mock-gve-password',
    bool asJson = false,
  }) => asJson
      ? http.post(
          api('auth'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'UserName': user, 'Password': password}),
        )
      : http.post(api('auth'), body: {'UserName': user, 'Password': password});

  /// The `name=value` pairs of the response's cookies, as a Cookie header.
  String cookieHeader(http.Response response) {
    final header = response.headers['set-cookie']!;
    // package:http folds several Set-Cookie headers into one, separated by
    // commas; a comma also appears inside Expires dates.
    final parts = header.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'));
    return parts.map((p) => p.split(';').first.trim()).join('; ');
  }

  Future<String> session() async {
    final res = await signIn();
    expect(res.statusCode, 200);
    return cookieHeader(res);
  }

  Future<Map<String, Object?>> getList(String path, String cookie) async {
    final res = await http.get(api(path), headers: {'cookie': cookie});
    expect(res.statusCode, 200, reason: res.body);
    expect(res.headers['content-type'], startsWith('application/json'));
    return jsonDecode(res.body) as Map<String, Object?>;
  }

  List<Map<String, Object?>> records(Map<String, Object?> body, String key) => [
    for (final r in body[key] as List) (r as Map).cast<String, Object?>(),
  ];

  group('sign-in', () {
    setUp(start);

    test('the fake credentials set a session cookie', () async {
      final res = await signIn();
      expect(res.statusCode, 200);
      final cookie = cookieHeader(res);
      expect(cookie, contains('${GveMockSource.sessionCookieName}='));
      expect(cookie, contains('MockGveLocale=en-US'));
    });

    test('JSON sign-in is accepted too', () async {
      final res = await signIn(asJson: true);
      expect(res.statusCode, 200);
    });

    test('a wrong password is 401 with no cookie', () async {
      final res = await signIn(password: 'wrong');
      expect(res.statusCode, 401);
      expect(res.headers['set-cookie'], isNull);
    });

    test('GET on the auth path is not allowed', () async {
      final res = await http.get(api('auth'));
      expect(res.statusCode, 405);
    });

    test('reads need a session', () async {
      for (final path in ['rooms', 'devices', 'controllers', 'locations']) {
        final res = await http.get(api(path));
        expect(res.statusCode, 401, reason: path);
      }
      final bad = await http.get(
        api('rooms'),
        headers: {'cookie': '${GveMockSource.sessionCookieName}=forged'},
      );
      expect(bad.statusCode, 401);
    });

    test('writes are refused even with a session', () async {
      final cookie = await session();
      final res = await http.delete(
        api('devices/80001'),
        headers: {'cookie': cookie},
      );
      expect(res.statusCode, 405);
    });
  });

  group('session lifetime', () {
    test('a session ends after the idle timeout in simulated time', () async {
      await start(
        source: const GveMockSource(sessionIdleTimeout: Duration(minutes: 5)),
      );
      final cookie = await session();
      mocks.sim.advance(const Duration(minutes: 4));
      expect(
        (await http.get(api('rooms'), headers: {'cookie': cookie})).statusCode,
        200,
      );
      // Each request renews the session.
      mocks.sim.advance(const Duration(minutes: 4));
      expect(
        (await http.get(api('rooms'), headers: {'cookie': cookie})).statusCode,
        200,
      );
      mocks.sim.advance(const Duration(minutes: 6));
      expect(
        (await http.get(api('rooms'), headers: {'cookie': cookie})).statusCode,
        401,
      );
    });

    test('loginRedirect sends unauthenticated reads to an HTML page', () async {
      await start(source: const GveMockSource(loginRedirect: true));
      final request = http.Request('GET', api('rooms'))
        ..followRedirects = false;
      final res = await http.Response.fromStream(await request.send());
      expect(res.statusCode, 302);
      final location = res.headers['location']!;
      expect(location, startsWith('/gve/GVE/Login'));
      final page = await http.get(base.resolve(location));
      expect(page.statusCode, 200);
      expect(page.headers['content-type'], startsWith('text/html'));
    });
  });

  group('healthy', () {
    setUp(start);

    test('rooms are the rooms GVE knows, spelled the GVE way', () async {
      final cookie = await session();
      final rooms = records(await getList('rooms', cookie), 'Rooms');
      final known = mocks.sim.campus.roomsKnownTo(CampusSource.gve).toList();
      expect(rooms, hasLength(known.length));
      expect(
        rooms.map((r) => r['RoomName']),
        known.map((r) => r.names[CampusSource.gve]),
      );
      expect(rooms.map((r) => r['RoomId']).toSet(), hasLength(rooms.length));
      for (final r in rooms) {
        expect(r['RoomId'], isA<int>());
        expect(r['Status'], 'Active');
      }
    });

    test('devices carry the documented fields', () async {
      final cookie = await session();
      final devices = records(await getList('devices', cookie), 'Devices');
      final known = mocks.sim.campus
          .devicesKnownTo(CampusSource.gve)
          .where((d) => d.role != DeviceRole.controlProcessor)
          .toList();
      final active = devices.where((d) => d['Status'] == 'Active').toList();
      expect(active, hasLength(known.length));
      final retired = devices.singleWhere(
        (d) => d['DeviceId'] == GveMockSource.retiredDeviceId,
      );
      expect(retired['Status'], 'Inactive');
      for (final d in active) {
        expect(d['DeviceId'], isA<int>());
        expect(d['RoomId'], isA<int>());
        expect(d['ControllerId'], isA<int>());
        expect(d['DeviceType'], isA<String>());
        final live = d['LiveStatus'] as Map;
        expect(live['Connection'], anyOf('Connected', 'Disconnected'));
      }
      expect(
        active.map((d) => d['DeviceType']).toSet(),
        containsAll(['Video_Projector', 'Touch_Panel']),
      );
    });

    test('controllers carry IP, MAC, model and firmware', () async {
      final cookie = await session();
      final controllers = records(
        await getList('controllers', cookie),
        'Controllers',
      );
      final known = mocks.sim.campus
          .devicesKnownTo(CampusSource.gve)
          .where((d) => d.role == DeviceRole.controlProcessor)
          .toList();
      expect(controllers, hasLength(known.length));
      for (final (i, c) in controllers.indexed) {
        final truth = known[i];
        expect((c['NetworkSettings'] as Map)['IPAddress'], truth.ip);
        expect(c['MacAddress'], truth.mac.replaceAll(':', '-'));
        expect(c['ModelName'], truth.model);
        expect(c['FirmwareVersion'], truth.firmware);
        expect(c['IsOnline'], mocks.sim.stateOf(truth) == DeviceState.online);
      }
    });

    test('Connection follows the simulation', () async {
      final cookie = await session();
      final devices = records(await getList('devices', cookie), 'Devices');
      final disconnected = devices
          .where(
            (d) =>
                d['Status'] == 'Active' &&
                (d['LiveStatus'] as Map)['Connection'] == 'Disconnected',
          )
          .length;
      final offline = mocks.sim.campus
          .devicesKnownTo(CampusSource.gve)
          .where(
            (d) =>
                d.role != DeviceRole.controlProcessor &&
                mocks.sim.stateOf(d) == DeviceState.offline,
          )
          .length;
      expect(disconnected, offline);
    });

    test('model and manufacturer lookups resolve', () async {
      final cookie = await session();
      final devices = records(await getList('devices', cookie), 'Devices');
      final modelId = devices.first['ModelId'];
      final model =
          (await getList('devices/model/$modelId', cookie))['Model'] as Map;
      expect(model['ModelId'], modelId);
      expect(model['ModelName'], isA<String>());
      final maker =
          (await getList(
                'devices/manufacturer/${model['ManufacturerId']}',
                cookie,
              ))['Manufacturer']
              as Map;
      expect(maker['ManufacturerName'], isA<String>());
      final missing = await http.get(
        api('devices/model/999999'),
        headers: {'cookie': cookie},
      );
      expect(missing.statusCode, 404);
    });

    test('locations list the campus and its buildings', () async {
      final cookie = await session();
      final locations = records(
        await getList('locations', cookie),
        'Locations',
      );
      expect(locations.first['LocationName'], FakeCampus.campusName);
      expect(locations, hasLength(mocks.sim.campus.buildings.length + 1));
    });

    test('paths are case-insensitive, as on IIS', () async {
      final cookie = await session();
      final res = await http.get(
        base.replace(path: '${base.path}/gve/API/Rooms'),
        headers: {'cookie': cookie},
      );
      expect(res.statusCode, 200);
    });
  });

  group('scenarios', () {
    test('building-power: controllers go offline and their devices keep '
        'their last reading', () async {
      await start(scenario: 'building-power');
      final cookie = await session();
      mocks.sim.advance(const Duration(minutes: 3));
      final controllers = records(
        await getList('controllers', cookie),
        'Controllers',
      );
      final devices = records(await getList('devices', cookie), 'Devices');
      final sci = mocks.sim.campus
          .buildingByCode(buildingPowerTarget)!
          .rooms
          .where((r) => r.names.containsKey(CampusSource.gve))
          .map((r) => r.names[CampusSource.gve])
          .toSet();
      final rooms = records(await getList('rooms', cookie), 'Rooms');
      final sciRoomIds = {
        for (final r in rooms)
          if (sci.contains(r['RoomName'])) r['RoomId'],
      };
      expect(sciRoomIds, isNotEmpty);
      final sciControllers = controllers.where(
        (c) => sciRoomIds.contains(c['RoomId']),
      );
      expect(sciControllers.every((c) => c['IsOnline'] == false), isTrue);
      final sciDevices = devices.where(
        (d) => d['Status'] == 'Active' && sciRoomIds.contains(d['RoomId']),
      );
      // Stale: most still say Connected although the building is dark.
      final stillConnected = sciDevices.where(
        (d) => (d['LiveStatus'] as Map)['Connection'] == 'Connected',
      );
      expect(stillConnected, isNotEmpty);
      final elsewhere = controllers.where(
        (c) => !sciRoomIds.contains(c['RoomId']) && c['IsOnline'] == true,
      );
      expect(elsewhere, isNotEmpty);
    });

    test('source-down: 503, then 504 after the delay, then back', () async {
      await start(scenario: 'source-down');
      final cookie = await session();
      mocks.sim.advance(const Duration(minutes: 2));
      expect(
        (await http.get(api('rooms'), headers: {'cookie': cookie})).statusCode,
        503,
      );
      expect((await signIn()).statusCode, 503);
      mocks.sim.advance(const Duration(minutes: 9));
      expect(
        (await http.get(api('rooms'), headers: {'cookie': cookie})).statusCode,
        504,
      );
      mocks.sim.advance(const Duration(minutes: 15));
      // Signing in works again once the source is back.
      final fresh = await session();
      expect(
        (await http.get(api('rooms'), headers: {'cookie': fresh})).statusCode,
        200,
      );
    });
  });
}
