// AvsmSource against a scripted in-process AVSM (package:http/testing),
// for server behaviour the mock servers do not simulate: a monitor that
// stays reconnecting, and transport failures the read-only client raises.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _tokenRef = 'avsm-token';
const _token = 'scripted-token-0123456789abcdefghijklmnop';
final _base = Uri.parse('https://avsm.example.test');

String _ts(DateTime t) => t.toUtc().toIso8601String();

Map<String, Object?> _monitor(String state, DateTime since) => {
  'state': state,
  'since': _ts(since),
  'rooms': 1,
};

Map<String, Object?> _room(String name, DateTime now) => {
  'clientname': name,
  'contract': 1,
  'presence': {
    'state': 'online',
    'last_seen_at': _ts(now),
    'last_heartbeat_at': _ts(now),
    'heartbeat_interval_seconds': 60,
    'interval_source': 'declared',
    'offline_after_seconds': 180,
  },
  'system_power': null,
  'devices': {'total': 0, 'connected': 0, 'disconnected': 0},
  'attention_count': 0,
  'client_version': 'test/1.0',
};

AvsmSource _source(
  http.Client inner, {
  Map<String, Object?> options = const {},
}) {
  final s = AvsmSource(
    SourceConfig(
      id: 'avsm-scripted',
      kind: SourceKind.avsm,
      label: 'AVSM (scripted)',
      baseUrl: _base,
      secretRef: _tokenRef,
      options: options,
    ),
    InMemorySecretResolver({_tokenRef: _token}),
    inner: inner,
    watchInterval: const Duration(milliseconds: 50),
    retryDelay: (_) => const Duration(milliseconds: 20),
  );
  addTearDown(s.close);
  return s;
}

void main() {
  test('a monitor that stays reconnecting turns readings unknown on time '
      'without any stream message', () async {
    final since = DateTime.now().toUtc();
    final streamBody = StreamController<List<int>>();
    addTearDown(streamBody.close);
    final inner = MockClient.streaming((request, _) async {
      final now = DateTime.now().toUtc();
      Map<String, Object?> envelope() => {
        'server_time': _ts(now),
        'monitor': _monitor('reconnecting', since),
        'stream_position': 'abc-1',
      };
      http.StreamedResponse json(Object body) => http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        200,
        headers: {'content-type': 'application/json'},
      );
      switch (request.url.path) {
        case '/api/v1/status/clients':
          return json({
            ...envelope(),
            'clients': [_room('SCI-101', now)],
          });
        case '/api/v1/status/attention':
          return json({...envelope(), 'attention': <Object?>[]});
        case '/api/v1/stream':
          // Open, and silent apart from the first retry field.
          streamBody.add(utf8.encode('retry: 5000\n\n'));
          return http.StreamedResponse(
            streamBody.stream,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
      }
      return http.StreamedResponse(const Stream.empty(), 404);
    });
    final avsm = _source(
      inner,
      options: {AvsmSource.staleAfterSecondsOption: 0.6},
    );

    final snapshots = <SourceSnapshot>[];
    final sub = avsm.watch()!.listen(snapshots.add);
    addTearDown(sub.cancel);

    final roomId = AvsmIds.room('SCI-101');
    ObservedState? state(SourceSnapshot s) =>
        s.observations.where((o) => o.nativeId == roomId).firstOrNull?.state;

    await _eventually(() => snapshots.any((s) => state(s) != null));
    final first = snapshots.firstWhere((s) => state(s) != null);
    expect(first.health.status, SourceStatus.degraded);
    expect(state(first), ObservedState.online);
    expect(
      first.observations.single.observedAt,
      since,
      reason: 'readings are dated when AVSM last re-evaluated status',
    );

    await _eventually(
      () => snapshots.any((s) => state(s) == ObservedState.unknown),
    );
    final stale = snapshots.firstWhere(
      (s) => state(s) == ObservedState.unknown,
    );
    expect(
      stale.observations.single.detail,
      startsWith('AV-System-Metrics has not updated room status for'),
    );
  });

  test('each failure is reported with its own cause', () async {
    // Poll 1: status/clients cannot connect at once; status/attention is
    // refused by the transport later, after poll 1 has failed. Poll 2:
    // status/clients cannot connect again. Poll 2 must not be blamed on
    // poll 1's refused request.
    var poll = 1;
    final attentionRefused = Completer<void>();
    final inner = MockClient.streaming((request, _) async {
      if (request.url.path.endsWith('/status/clients')) {
        throw const SocketException('connection refused');
      }
      if (poll == 1) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        attentionRefused.complete();
        throw SourceConfigException(
          'The certificate of avsm.example.test does not match the pin.',
        );
      }
      return http.StreamedResponse(const Stream.empty(), 503);
    });
    final avsm = _source(inner);

    await expectLater(avsm.poll(), throwsA(isA<SourceUnreachableException>()));
    await attentionRefused.future;
    await Future<void>.delayed(Duration.zero);
    poll = 2;
    await expectLater(avsm.poll(), throwsA(isA<SourceUnreachableException>()));
  });

  test('a refused transport stops the watch with that cause', () async {
    var requests = 0;
    final inner = MockClient.streaming((request, _) async {
      requests++;
      throw SourceConfigException(
        'The certificate of avsm.example.test does not match the pin.',
      );
    });
    final avsm = _source(inner);

    await expectLater(
      avsm.watch(),
      emitsError(
        isA<SourceConfigException>().having(
          (e) => e.status,
          'status',
          SourceStatus.misconfigured,
        ),
      ),
    );
    final after = requests;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      requests,
      after,
      reason: 'retrying cannot fix a refused request, so the sync stops',
    );
  });

  test('a failed health check is stated as a fact', () async {
    final inner = MockClient(
      (request) async => http.Response('', 503, headers: {'retry-after': '5'}),
    );
    final health = await _source(inner).testConnection();
    expect(health.status, SourceStatus.unreachable);
    expect(
      health.message,
      'avsm.example.test answered its health check as not ready.',
    );
  });
}

Future<void> _eventually(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition not met within 10 s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
