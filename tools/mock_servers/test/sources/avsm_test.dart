import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

const _auth = {'Authorization': 'Bearer ${AvsmMockSource.token}'};
final _timestamp = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z$');

void main() {
  late MockServersHandle mocks;
  late AvsmMockStats stats;
  late http.Client client;

  Future<MockServersHandle> start({
    String scenario = 'healthy',
    AvsmMockSource? source,
  }) async {
    final handle = await startMockServers(
      scenario: scenario,
      sources: [source ?? AvsmMockSource(stats: stats)],
    );
    addTearDown(handle.close);
    return handle;
  }

  Uri url(String path, [Map<String, String>? query]) =>
      mocks.baseUri.replace(path: '/avsm$path', queryParameters: query);

  Future<Map<String, Object?>> getJson(String path) async {
    final res = await client.get(url(path), headers: _auth);
    expect(res.statusCode, 200, reason: res.body);
    expect(res.headers['content-type'], startsWith('application/json'));
    return jsonDecode(res.body) as Map<String, Object?>;
  }

  Map<String, Object?> clientNamed(Map<String, Object?> body, String name) =>
      (body['clients']! as List).cast<Map<String, Object?>>().singleWhere(
        (c) => c['clientname'] == name,
      );

  setUp(() async {
    stats = AvsmMockStats();
    client = http.Client();
    addTearDown(client.close);
    mocks = await start();
  });

  group('auth and errors', () {
    test('/health needs no token', () async {
      final res = await client.get(url('/health'));
      expect(res.statusCode, 200);
      expect(jsonDecode(res.body), {'ok': true});
    });

    test('a missing token is 401 with WWW-Authenticate', () async {
      final res = await client.get(url('/api/v1/status/clients'));
      expect(res.statusCode, 401);
      expect(res.headers['www-authenticate'], 'Bearer realm="avsm-api"');
      expect(res.headers['content-type'], 'application/problem+json');
      expect((jsonDecode(res.body) as Map)['code'], 'unauthorized');
    });

    test('a wrong token is 403', () async {
      final res = await client.get(
        url('/api/v1/info'),
        headers: {'Authorization': 'Bearer not-the-token'},
      );
      expect(res.statusCode, 403);
      expect((jsonDecode(res.body) as Map)['code'], 'forbidden');
    });

    test('writes are 405, unknown paths 401 or 404', () async {
      final post = await client.post(url('/auth/login'), headers: _auth);
      expect(post.statusCode, 405);
      expect((await client.get(url('/nope'))).statusCode, 401);
      final missing = await client.get(url('/api/v1/nope'), headers: _auth);
      expect(missing.statusCode, 404);
      expect((jsonDecode(missing.body) as Map)['code'], 'not_found');
    });

    test('live status routes reject query parameters', () async {
      final res = await client.get(
        url('/api/v1/status/clients', {'limit': '5'}),
        headers: _auth,
      );
      expect(res.statusCode, 400);
      expect((jsonDecode(res.body) as Map)['code'], 'bad_request');
    });
  });

  group('snapshots', () {
    test('status/clients lists every AVSM room by its AVSM name', () async {
      final body = await getJson('/api/v1/status/clients');
      final rooms = mocks.sim.campus.roomsKnownTo(CampusSource.avsm).toList();
      final clients = (body['clients']! as List).cast<Map<String, Object?>>();
      expect(
        clients.map((c) => c['clientname']).toSet(),
        rooms.map((r) => r.names[CampusSource.avsm]).toSet(),
      );
      expect(body['server_time'], matches(_timestamp));
      expect(body['stream_position'], matches(RegExp(r'^[0-9a-f]+-\d+$')));
      final monitor = body['monitor']! as Map;
      expect(monitor['state'], 'live');
      expect(monitor['rooms'], rooms.length);

      final first = clients.first;
      final presence = first['presence']! as Map;
      expect(presence['last_seen_at'], matches(_timestamp));
      expect(presence['heartbeat_interval_seconds'], 60);
      expect(presence['offline_after_seconds'], 180);
      final counts = first['devices']! as Map;
      expect(
        counts['total'],
        (counts['connected']! as int) + (counts['disconnected']! as int),
      );
    });

    test('healthy baseline: offline devices are attention items', () async {
      final body = await getJson('/api/v1/status/attention');
      final items = (body['attention']! as List).cast<Map<String, Object?>>();
      final expected = <String>{};
      for (final room in mocks.sim.campus.roomsKnownTo(CampusSource.avsm)) {
        final name = room.names[CampusSource.avsm]!;
        for (final d in room.devices) {
          if (!d.knownTo(CampusSource.avsm) || !d.baselineOffline) continue;
          expected.add(
            d.role == DeviceRole.controlProcessor
                ? 'room_offline/${Uri.encodeComponent(name)}'
                : 'device_disconnected/${Uri.encodeComponent(name)}/'
                      '${Uri.encodeComponent(d.labels[CampusSource.avsm]!)}',
          );
        }
      }
      expect(expected, isNotEmpty, reason: 'seed 42 has baseline faults');
      expect(items.map((i) => i['id']).toSet(), expected);
      for (final item in items) {
        expect(item['opened_at'], matches(_timestamp));
        expect(item['facts'], isA<Map<String, Object?>>());
      }
    });

    test('room detail lists AVSM devices with connection state', () async {
      final room = mocks.sim.campus
          .roomsKnownTo(CampusSource.avsm)
          .firstWhere(
            (r) => r.devices.any(
              (d) =>
                  d.knownTo(CampusSource.avsm) &&
                  d.role == DeviceRole.touchPanel,
            ),
          );
      final name = room.names[CampusSource.avsm]!;
      final body = await getJson(
        '/api/v1/status/clients/${Uri.encodeComponent(name)}',
      );
      expect((body['client']! as Map)['clientname'], name);
      final devices = (body['devices']! as List).cast<Map<String, Object?>>();
      final panel = room.devices.firstWhere(
        (d) => d.role == DeviceRole.touchPanel,
      );
      final reported = devices.singleWhere(
        (d) => d['name'] == panel.labels[CampusSource.avsm],
      );
      expect(
        (reported['connection']! as Map)['state'],
        anyOf('Connected', 'Disconnected'),
      );
      expect(reported['in_snapshot'], isTrue);
      expect(body['recent_events'], isEmpty);

      final missing = await client.get(
        url('/api/v1/status/clients/No%2FSuch%20Room'),
        headers: _auth,
      );
      expect(missing.statusCode, 404);
    });

    test('building-power: rooms turn offline 180 s after silence', () async {
      mocks.sim.setScenario('building-power');
      final sci = mocks.sim.campus
          .roomsKnownTo(CampusSource.avsm)
          .where((r) => r.building.code == buildingPowerTarget)
          .map((r) => r.names[CampusSource.avsm]!)
          .toList();
      expect(sci, isNotEmpty);

      // Power fails at +2 min; at +5 min the rooms have been silent for
      // exactly 180 s, which is not yet "more than" the limit.
      mocks.sim.advance(const Duration(minutes: 5));
      var body = await getJson('/api/v1/status/clients');
      for (final name in sci) {
        expect(
          (clientNamed(body, name)['presence']! as Map)['state'],
          'online',
        );
      }

      mocks.sim.advance(const Duration(minutes: 1));
      body = await getJson('/api/v1/status/clients');
      for (final name in sci) {
        final c = clientNamed(body, name);
        final presence = c['presence']! as Map;
        expect(presence['state'], 'offline');
        expect(
          DateTime.parse(presence['last_seen_at']! as String),
          mocks.sim.scenarioStartedAt.add(const Duration(minutes: 2)).toUtc(),
        );
        expect(c['attention_count'], greaterThanOrEqualTo(1));
      }
      final attention = await getJson('/api/v1/status/attention');
      final ids = [
        for (final i in attention['attention']! as List) (i as Map)['id'],
      ];
      for (final name in sci) {
        expect(ids, contains('room_offline/${Uri.encodeComponent(name)}'));
      }
    });
  });

  group('stream', () {
    test('resumes from a snapshot position and stays consistent', () async {
      final before = await getJson('/api/v1/status/clients');
      final position = before['stream_position']! as String;
      final stream = await _SseStream.open(
        client,
        url('/api/v1/stream', {'last_event_id': position}),
      );
      addTearDown(stream.close);
      expect(stream.retry, 5000);

      mocks.sim.setScenario('building-power');
      mocks.sim.advance(const Duration(minutes: 6));
      final sciCount = mocks.sim.campus
          .roomsKnownTo(CampusSource.avsm)
          .where((r) => r.building.code == buildingPowerTarget)
          .length;
      // One client message and one room_offline item per SCI room.
      final events = await stream.take(sciCount * 2);
      final types = events.map((e) => e.type).toSet();
      expect(types, containsAll(['client', 'attention']));
      final sequences = [
        for (final e in events) int.parse(e.id.split('-').last),
      ];
      expect(sequences, orderedEquals([...sequences]..sort()));
      expect(sequences.first, int.parse(position.split('-').last) + 1);
      final client0 = events.firstWhere((e) => e.type == 'client');
      expect(
        ((jsonDecode(client0.data) as Map)['presence'] as Map)['state'],
        'offline',
      );

      // A snapshot now is at the last message sent.
      final after = await getJson('/api/v1/status/clients');
      expect(after['stream_position'], events.last.id);
    });

    test('a position from another server start gets reset', () async {
      final stream = await _SseStream.open(
        client,
        url('/api/v1/stream'),
        lastEventId: 'deadbeef0000-12',
      );
      addTearDown(stream.close);
      final [reset] = await stream.take(1);
      expect(reset.type, 'reset');
      expect(jsonDecode(reset.data), {'reason': 'resume_unavailable'});
      expect(stats.resetsSent, 1);
    });

    test('a position older than the buffer gets reset', () async {
      mocks = await start(source: AvsmMockSource(stats: stats, bufferLimit: 2));
      final before = await getJson('/api/v1/status/attention');
      mocks.sim.setScenario('building-power');
      mocks.sim.advance(const Duration(minutes: 6));
      await getJson('/api/v1/status/attention'); // records the changes
      final stream = await _SseStream.open(
        client,
        url('/api/v1/stream', {
          'last_event_id': before['stream_position']! as String,
        }),
      );
      addTearDown(stream.close);
      final [reset] = await stream.take(1);
      expect(reset.type, 'reset');
    });

    test('sends keep-alive comments', () async {
      mocks = await start(
        source: AvsmMockSource(
          stats: stats,
          keepAliveInterval: const Duration(milliseconds: 30),
        ),
      );
      final stream = await _SseStream.open(client, url('/api/v1/stream'));
      addTearDown(stream.close);
      await stream.comments.first.timeout(const Duration(seconds: 5));
      expect(stats.openStreams, 1);
    });

    test('unknown stream parameters are 400', () async {
      final res = await client.get(
        url('/api/v1/stream', {'since': '1'}),
        headers: _auth,
      );
      expect(res.statusCode, 400);
    });
  });

  group('limits', () {
    test('more than 3 requests at once get 429 with Retry-After', () async {
      mocks = await start(
        source: AvsmMockSource(
          stats: stats,
          responseDelay: const Duration(milliseconds: 200),
        ),
      );
      final responses = await Future.wait([
        for (var i = 0; i < 5; i++)
          client.get(url('/api/v1/status/clients'), headers: _auth),
      ]);
      final codes = responses.map((r) => r.statusCode).toList();
      expect(codes.where((c) => c == 200), hasLength(3));
      final limited = responses.where((r) => r.statusCode == 429).toList();
      expect(limited, hasLength(2));
      expect(limited.first.headers['retry-after'], '1');
      expect(stats.peakInFlight, 3);
    });

    test('streams beyond the limit get 429', () async {
      mocks = await start(source: AvsmMockSource(stats: stats, maxStreams: 1));
      final first = await _SseStream.open(client, url('/api/v1/stream'));
      addTearDown(first.close);
      final second = await client.get(url('/api/v1/stream'), headers: _auth);
      expect(second.statusCode, 429);
      expect(second.headers['retry-after'], '5');
    });
  });

  test('timestamps are UTC with six fractional digits', () {
    expect(
      avsmTimestamp(DateTime.utc(2026, 11, 11, 0, 22, 9, 709, 41)),
      '2026-11-11T00:22:09.709041Z',
    );
  });
}

final class _SseEvent {
  _SseEvent(this.id, this.type, this.data);
  final String id;
  final String type;
  final String data;
}

/// A minimal event-stream reader for these tests.
final class _SseStream {
  _SseStream._(this._response, this._client);

  static Future<_SseStream> open(
    http.Client client,
    Uri url, {
    String? lastEventId,
  }) async {
    final request = http.Request('GET', url)
      ..headers.addAll(_auth)
      ..headers['Accept'] = 'text/event-stream';
    if (lastEventId != null) request.headers['Last-Event-ID'] = lastEventId;
    final streamClient = http.Client();
    final response = await streamClient.send(request);
    expect(response.statusCode, 200);
    expect(response.headers['content-type'], startsWith('text/event-stream'));
    final stream = _SseStream._(response, streamClient).._listen();
    await stream._retrySeen.future.timeout(const Duration(seconds: 5));
    return stream;
  }

  final http.StreamedResponse _response;
  final http.Client _client;
  final _events = StreamController<_SseEvent>();
  final _comments = StreamController<String>.broadcast();
  final _retrySeen = Completer<void>();
  late final _EventQueue _queue = _EventQueue(_events.stream);
  StreamSubscription<String>? _subscription;
  int? retry;

  Stream<String> get comments => _comments.stream;

  void _listen() {
    var id = '';
    var type = '';
    String? data;
    _subscription = _response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.isEmpty) {
            if (data != null) _events.add(_SseEvent(id, type, data!));
            type = '';
            data = null;
          } else if (line.startsWith(':')) {
            _comments.add(line.substring(1).trim());
          } else {
            final colon = line.indexOf(':');
            final field = line.substring(0, colon);
            final value = line.substring(colon + 1).trimLeft();
            switch (field) {
              case 'id':
                id = value;
              case 'event':
                type = value;
              case 'data':
                data = value;
              case 'retry':
                retry = int.parse(value);
                if (!_retrySeen.isCompleted) _retrySeen.complete();
            }
          }
        });
  }

  Future<List<_SseEvent>> take(int count) =>
      _queue.take(count).timeout(const Duration(seconds: 5));

  Future<void> close() async {
    await _subscription?.cancel();
    _client.close();
  }
}

/// Hands out events in order across several [take] calls.
final class _EventQueue {
  _EventQueue(Stream<_SseEvent> stream) {
    stream.listen((e) {
      if (_waiting.isNotEmpty) {
        _waiting.first.$2.add(e);
        if (_waiting.first.$2.length == _waiting.first.$1) {
          final (_, list, done) = _waiting.removeAt(0);
          done.complete(list);
        }
      } else {
        _buffer.add(e);
      }
    });
  }

  final List<_SseEvent> _buffer = [];
  final List<(int, List<_SseEvent>, Completer<List<_SseEvent>>)> _waiting = [];

  Future<List<_SseEvent>> take(int count) {
    final got = <_SseEvent>[];
    while (got.length < count && _buffer.isNotEmpty) {
      got.add(_buffer.removeAt(0));
    }
    if (got.length == count) return Future.value(got);
    final done = Completer<List<_SseEvent>>();
    _waiting.add((count, got, done));
    return done.future;
  }
}
