import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  const source = NetdiscoMockSource();
  late MockServersHandle mocks;
  late NetdiscoMockState state;
  final creds = source.fakeCredentials;

  setUp(() async {
    mocks = await startMockServers(seed: 42);
    state = NetdiscoMockSource.stateOf(mocks.sim)!;
  });

  tearDown(() => mocks.close());

  Uri url(String path, [Map<String, String>? query]) => mocks.baseUri.replace(
    path: '${source.mountPrefix}$path',
    queryParameters: query,
  );

  String basic(String user, String pass) =>
      'Basic ${base64Encode(utf8.encode('$user:$pass'))}';

  Future<http.Response> login([String? user, String? pass]) => http.post(
    url('/login'),
    headers: {
      'Accept': 'application/json',
      'Authorization': basic(
        user ?? creds['username']!,
        pass ?? creds['password']!,
      ),
    },
  );

  Future<http.Response> get(
    String path, {
    Map<String, String>? query,
    String? key,
    bool json = true,
  }) => http.get(
    url(path, query),
    headers: {
      if (json) 'Accept': 'application/json',
      'Authorization': ?(key ?? creds['apiKey']),
    },
  );

  Future<Object?> getJson(String path, {Map<String, String>? query}) async {
    final res = await get(path, query: query);
    expect(res.statusCode, 200, reason: res.body);
    expect(res.headers['content-type'], contains('application/json'));
    return jsonDecode(res.body);
  }

  NetdiscoMockAttachment firstAttachment() => state.network.attachments.first;

  group('authentication', () {
    test('login returns an API key that later requests accept', () async {
      final res = await login();
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map;
      final key = body['api_key'] as String;
      expect(key, isNotEmpty);
      expect(body['permanent'], isFalse);
      expect(state.isKeyValid(key), isTrue);
      expect(state.sessionKey, key);

      final search = await get(
        '/api/v1/search/device',
        key: key,
        query: {'q': 'sw1'},
      );
      expect(search.statusCode, 200);
    });

    test('wrong password is 401 with a JSON error', () async {
      final res = await login(null, 'wrong');
      expect(res.statusCode, 401);
      expect(jsonDecode(res.body), {'error': 'authentication failed'});
      expect(state.sessionKey, isNull);
    });

    test(
      'signing in again returns the same key and resets its timer',
      () async {
        final first = jsonDecode((await login()).body)['api_key'];
        mocks.sim.advance(const Duration(minutes: 50));
        final second = jsonDecode((await login()).body)['api_key'];
        expect(second, first);
        mocks.sim.advance(const Duration(minutes: 50));
        expect(state.isKeyValid(first as String), isTrue);
        mocks.sim.advance(const Duration(minutes: 11));
        expect(state.isKeyValid(first), isFalse);
        final third = jsonDecode((await login()).body)['api_key'];
        expect(third, isNot(first));
      },
    );

    test('a missing or unknown key is a JSON 401', () async {
      final res = await http.get(
        url('/api/v1/search/device', {'q': 'sw1'}),
        headers: {'Accept': 'application/json'},
      );
      expect(res.statusCode, 401);
      expect((jsonDecode(res.body) as Map)['error'], isNotNull);
      expect(
        (await get(
          '/api/v1/search/device',
          key: 'nope',
          query: {'q': 'x'},
        )).statusCode,
        401,
      );
    });

    test('Apikey and Bearer prefixes are accepted', () async {
      for (final prefix in ['Apikey ', 'Bearer ']) {
        final res = await get(
          '/api/v1/search/device',
          key: '$prefix${creds['apiKey']}',
          query: {'q': 'sw1'},
        );
        expect(res.statusCode, 200, reason: prefix);
      }
    });

    test('legacy mode redirects to /login instead', () async {
      state.legacyAuthRedirects = true;
      final client = http.Client();
      addTearDown(client.close);
      final request = http.Request('GET', url('/api/v1/search/device'))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final res = await client.send(request);
      expect(res.statusCode, 302);
      expect(res.headers['location'], '${source.mountPrefix}/login');
    });

    test('without Accept: application/json the answer is HTML', () async {
      final res = await get('/api/v1/search/device', json: false);
      expect(res.statusCode, 200);
      expect(res.headers['content-type'], contains('text/html'));
    });

    test('logout destroys the key it is sent with', () async {
      final key = jsonDecode((await login()).body)['api_key'] as String;
      final client = http.Client();
      addTearDown(client.close);
      final request = http.Request('GET', url('/logout'))
        ..followRedirects = false
        ..headers['Authorization'] = key;
      final res = await client.send(request);
      expect(res.statusCode, 302);
      expect(state.logoutCount, 1);
      expect(state.isKeyValid(key), isFalse);
      expect(state.isKeyValid(creds['apiKey']!), isTrue);
      expect(
        (await get(
          '/api/v1/search/device',
          key: key,
          query: {'q': 'x'},
        )).statusCode,
        401,
      );
    });

    test('a permanent key comes back from login as permanent', () async {
      state.loginUserHasPermanentKey = true;
      final res = await login();
      expect(res.statusCode, 200);
      final body = jsonDecode(res.body) as Map;
      expect(body['api_key'], creds['apiKey']);
      expect(body['permanent'], isTrue);
      expect(state.sessionKey, isNull);
      // NetDisco's /logout would destroy it, as for any key.
      final client = http.Client();
      addTearDown(client.close);
      await client.send(
        http.Request('GET', url('/logout'))
          ..followRedirects = false
          ..headers['Authorization'] = creds['apiKey']!,
      );
      expect(state.isKeyValid(creds['apiKey']!), isFalse);
      expect((await login(null, 'wrong')).statusCode, 401);
    });

    test('writes to API paths are refused and counted', () async {
      final res = await http.put(
        url('/api/v1/object/device/10.40.11.2/nodes'),
        headers: {'Authorization': creds['apiKey']!},
      );
      expect(res.statusCode, 405);
      expect(state.writeAttempts, 1);
    });

    test('forcedStatus answers every request with that status', () async {
      state.forcedStatus = 503;
      expect((await login()).statusCode, 503);
      expect((await get('/api/v1/search/device')).statusCode, 503);
    });
  });

  group('device search', () {
    test('ip= finds the access switch of a building subnet', () async {
      final building = mocks.sim.campus.buildingByCode('SCI')!;
      final rows = await getJson(
        '/api/v1/search/device',
        query: {'ip': building.subnet},
      ) as List;
      expect(rows, hasLength(1));
      final row = rows.single as Map;
      expect(row['ip'], '${building.subnetPrefix}.2');
      expect(row['name'], 'sci-idf1-sw1');
      expect(
        row.keys,
        unorderedEquals([
          'ip',
          'dns',
          'name',
          'location',
          'model',
          'os_ver',
          'serial',
          'chassis_id',
        ]),
      );
    });

    test('pages with limit and offset', () async {
      final all = await getJson(
        '/api/v1/search/device',
        query: {'ip': '10.40.0.0/16'},
      ) as List;
      expect(all.length, state.network.switches.length);
      final page1 = await getJson(
        '/api/v1/search/device',
        query: {'ip': '10.40.0.0/16', 'limit': '5', 'offset': '0'},
      ) as List;
      final page2 = await getJson(
        '/api/v1/search/device',
        query: {'ip': '10.40.0.0/16', 'limit': '5', 'offset': '5'},
      ) as List;
      expect(page1, hasLength(5));
      expect([...page1, ...page2], all.take(page1.length + page2.length));

      state.supportsPaging = false;
      final ignored = await getJson(
        '/api/v1/search/device',
        query: {'ip': '10.40.0.0/16', 'limit': '5', 'offset': '5'},
      ) as List;
      expect(ignored, hasLength(all.length));
    });

    test('limit and offset are required without a filter', () async {
      final res = await get('/api/v1/search/device');
      expect(res.statusCode, 400);
      final ok = await get(
        '/api/v1/search/device',
        query: {'limit': '2', 'offset': '0'},
      );
      expect(ok.statusCode, 200);
    });

    test('never returns an SNMP community', () async {
      final body = await get(
        '/api/v1/search/device',
        query: {'q': 'sw', 'fields': 'all'},
      );
      expect(body.body, isNot(contains('snmp')));
      final device = await get('/api/v1/object/device/10.40.0.2');
      expect(device.body, isNot(contains('snmp')));
    });
  });

  group('node search', () {
    test('by IP returns the ARP row with DNS name', () async {
      final a = firstAttachment();
      final body = await getJson(
        '/api/v1/search/node',
        query: {'q': a.device.ip, 'deviceports': 'false'},
      ) as Map;
      final rows = body['macs'] as List;
      expect(rows, hasLength(1));
      final row = rows.single as Map;
      expect(row['mac'], a.device.mac.toLowerCase());
      expect(row['active'], isTrue);
      expect(row['dns'], a.device.labels[CampusSource.netdisco]);
      expect(row['time_last'], '2026-12-23 10:00:00.000000');
    });

    test('by MAC returns IPs and sightings on edge and core', () async {
      final a = firstAttachment();
      final body = await getJson(
        '/api/v1/search/node',
        query: {'q': a.device.mac.replaceAll(':', '-')},
      ) as Map;
      expect((body['ips'] as List).first['ip'], a.device.ip);
      final sightings = (body['sightings'] as List).cast<Map>();
      expect(sightings.map((s) => s['switch']), [a.access.ip, '10.40.0.2']);
      expect(sightings.first['port'], a.edgePort);
      expect(sightings.first['vlan'], a.vlan);
      expect((sightings.first['device'] as Map)['name'], a.access.name);
      expect(body['ports'], isEmpty);
    });

    test('by hostname matches the short DNS name', () async {
      final a = state.network.attachments.firstWhere(
        (a) => a.device.labels.containsKey(CampusSource.netdisco),
      );
      final short = a.device.labels[CampusSource.netdisco]!.split('.').first;
      final body =
          await getJson('/api/v1/search/node', query: {'q': short}) as Map;
      expect((body['macs'] as List).single['ip'], a.device.ip);
    });

    test('no match is an empty list', () async {
      expect(
        await getJson('/api/v1/search/node', query: {'q': '10.99.99.99'}),
        isEmpty,
      );
      expect(
        await getJson('/api/v1/search/node', query: {'q': '02:00:00:00:00:01'}),
        isEmpty,
      );
    });

    test('stale IPs appear only with archived=true', () async {
      final a = state.network.attachments.firstWhere(
        (a) => a.device.staleIp != null,
      );
      final stale = a.device.staleIp!;
      expect(
        await getJson('/api/v1/search/node', query: {'q': stale}),
        isEmpty,
      );
      final body = await getJson(
        '/api/v1/search/node',
        query: {'q': stale, 'archived': 'true'},
      ) as Map;
      final rows = (body['macs'] as List).cast<Map>();
      expect(rows.map((r) => r['mac']), contains(a.macLower));
      expect(rows.every((r) => r['active'] == false), isTrue);
    });

    test('a device that loses power goes inactive at the next poll', () async {
      mocks.sim.setScenario('building-power');
      final a = state.network.attachments.firstWhere(
        (a) => a.device.building.code == buildingPowerTarget,
      );
      mocks.sim.advance(const Duration(minutes: 5));
      // NetDisco has not polled since the outage: still active.
      var body = await getJson(
        '/api/v1/search/node',
        query: {'q': a.device.ip, 'archived': 'true'},
      ) as Map;
      expect((body['macs'] as List).first['active'], isTrue);

      mocks.sim.advance(const Duration(hours: 1));
      body = await getJson(
        '/api/v1/search/node',
        query: {'q': a.device.ip, 'archived': 'true'},
      ) as Map;
      final row = (body['macs'] as List).first as Map;
      expect(row['active'], isFalse);
      expect(row['time_last'], '2026-12-23 10:00:00.000000');
      final port = await getJson(
        '/api/v1/object/device/${a.access.ip}/port/'
        '${Uri.encodeComponent(a.edgePort)}',
      ) as Map;
      expect(port['up'], 'down');
    });
  });

  group('objects', () {
    test('port names with slashes are percent-encoded', () async {
      final a = firstAttachment();
      final port = await getJson(
        '/api/v1/object/device/${a.access.ip}/port/'
        '${Uri.encodeComponent(a.edgePort)}',
      ) as Map;
      expect(port['port'], a.edgePort);
      expect(port['is_uplink'], isFalse);
      expect(port['remote_ip'], isNull);
      expect(port['up'], 'up');

      final core = await getJson(
        '/api/v1/object/device/10.40.0.2/port/'
        '${Uri.encodeComponent(a.corePort)}',
      ) as Map;
      expect(core['is_uplink'], isTrue);
      expect(core['remote_ip'], a.access.ip);
    });

    test('vlan nodes include IPs and both sightings', () async {
      final a = firstAttachment();
      final rows = (await getJson(
        '/api/v1/object/vlan/${a.vlan}/nodes',
        query: {'active_only': 'true', 'include': 'ips'},
      ) as List).cast<Map>();
      final mine = rows.where((r) => r['mac'] == a.macLower).toList();
      expect(mine.map((r) => r['switch']), [a.access.ip, '10.40.0.2']);
      expect((mine.first['ips'] as List).first['ip'], a.device.ip);
    });

    test('include=ips is a 400 on older versions', () async {
      state.supportsInclude = false;
      final a = firstAttachment();
      final res = await get(
        '/api/v1/object/vlan/${a.vlan}/nodes',
        query: {'include': 'ips'},
      );
      expect(res.statusCode, 400);
      final plain =
          await getJson('/api/v1/object/vlan/${a.vlan}/nodes') as List;
      expect((plain.first as Map).containsKey('ips'), isFalse);
    });

    test('device nodes list the access switch edge ports', () async {
      final a = firstAttachment();
      final rows = (await getJson(
        '/api/v1/object/device/${a.access.ip}/nodes',
      ) as List).cast<Map>();
      expect(rows.every((r) => r['switch'] == a.access.ip), isTrue);
      expect(rows.map((r) => r['port']), contains(a.edgePort));
    });

    test('tenant routes work under /t/campus', () async {
      final rows = await getJson(
        '/t/campus/api/v1/search/device',
        query: {'q': 'core'},
      ) as List;
      expect(rows, hasLength(1));
      expect((await get('/t/other/api/v1/search/device')).statusCode, 404);
    });
  });

  test('a UTC simulation clock still prints local wall-clock times', () async {
    await mocks.close();
    final local = DateTime(2026, 12, 23, 10, 20);
    mocks = await startMockServers(seed: 42, start: local.toUtc());
    state = NetdiscoMockSource.stateOf(mocks.sim)!;
    final a = state.network.attachments.firstWhere(
      (a) => !a.device.baselineOffline,
    );
    final body =
        await getJson('/api/v1/search/node', query: {'q': a.device.ip}) as Map;
    final row = (body['macs'] as List).first as Map;
    // The last hourly poll, in this PC's local time with no zone.
    final poll = local.toUtc().subtract(const Duration(minutes: 20)).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      row['time_last'],
      '${poll.year}-${two(poll.month)}-${two(poll.day)} '
      '${two(poll.hour)}:${two(poll.minute)}:00.000000',
    );
  });

  test('the network is deterministic for a seed', () async {
    final again = await startMockServers(seed: 42);
    addTearDown(again.close);
    final other = NetdiscoMockSource.stateOf(again.sim)!;
    expect(
      other.network.attachments.map((a) => '${a.macLower} ${a.edgePort}'),
      state.network.attachments.map((a) => '${a.macLower} ${a.edgePort}'),
    );
    final netdiscoDevices = mocks.sim.campus
        .devicesKnownTo(CampusSource.netdisco)
        .length;
    expect(state.network.attachments, hasLength(netdiscoDevices));
  });

  test('requests are logged with method and path', () async {
    await get('/api/v1/search/device', query: {'q': 'x'});
    expect(state.requests.last.method, 'GET');
    expect(state.requests.last.path, '/api/v1/search/device');
    expect(state.requests.last.authorized, isTrue);
  });
}
