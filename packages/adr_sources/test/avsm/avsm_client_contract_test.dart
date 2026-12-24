// Runs the real avsm_client against the AVSM mock, through
// ReadOnlyHttpClient, to check that the mock's JSON and SSE match what the
// client parses, and that ReadOnlyHttpClient passes streamed, abortable
// requests through.

import 'dart:async';
import 'dart:convert';

import 'package:adr_sources/adr_sources.dart';
import 'package:avsm_client/avsm_client.dart';
import 'package:mock_servers/mock_servers.dart' hide DeviceStatus;
import 'package:test/test.dart';

void main() {
  late MockServersHandle mocks;
  late AvsmMockStats stats;
  late AvsmClient client;

  setUp(() async {
    stats = AvsmMockStats();
    mocks = await startMockServers(
      // The server notices a closed connection on its next write.
      sources: [
        AvsmMockSource(
          stats: stats,
          keepAliveInterval: const Duration(milliseconds: 100),
        ),
      ],
    );
    addTearDown(mocks.close);
    final http = ReadOnlyHttpClient(
      allowInsecureLoopback: true,
      deniedPaths: AvsmSource.deniedPaths,
    );
    addTearDown(http.close);
    client = AvsmClient(
      baseUrl: mocks.uriFor(const AvsmMockSource()),
      token: AvsmMockSource.token,
      httpClient: http,
      timeout: const Duration(seconds: 5),
    );
  });

  test('snapshot endpoints parse', () async {
    expect(await client.health(), isTrue);
    final info = await client.info();
    expect(info.monitor.isLive, isTrue);
    expect(info.tlsMode, 'off');

    final clients = await client.statusClients();
    final rooms = mocks.sim.campus.roomsKnownTo(CampusSource.avsm).length;
    expect(clients.clients, hasLength(rooms));
    expect(clients.serverTime.isUtc, isTrue);

    final attention = await client.statusAttention();
    expect(attention.position, clients.position);
    expect(attention.attention, isNotEmpty);
    final sorted = [...attention.attention]..sort(AttentionItem.compare);
    expect(
      attention.attention.map((a) => a.id),
      sorted.map((a) => a.id),
      reason: 'the server order',
    );

    for (final c in clients.clients.where((c) => c.devices.total > 0)) {
      final detail = await client.statusClient(c.clientName);
      expect(detail.client.clientName, c.clientName);
      expect(detail.devices, hasLength(c.devices.total));
      expect(detail.attention, hasLength(c.attentionCount));
    }
  });

  test('wrong token and unknown room map to ApiException kinds', () async {
    client.token = 'not-the-mock-token';
    await expectLater(
      client.statusClients(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiErrorKind.forbidden)
            .having((e) => e.needsSignIn, 'needsSignIn', isTrue),
      ),
    );
    client.token = null;
    await expectLater(
      client.info(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.kind,
          'kind',
          ApiErrorKind.unauthorized,
        ),
      ),
    );
    client.token = AvsmMockSource.token;
    await expectLater(
      client.statusClient('No/Such Room'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.kind,
          'kind',
          ApiErrorKind.notFound,
        ),
      ),
    );
  });

  test('sign-in is blocked before it leaves the PC', () async {
    await expectLater(
      client.login('mock-avsm-user', 'mock-avsm-password'),
      throwsA(isA<ApiException>()),
    );
    expect(stats.requests.where((r) => r.contains('auth')), isEmpty);
  });

  test('the stream parses, and closing it aborts the request', () async {
    final start = await client.statusClients();
    final connection = await client.openStream(
      lastEventId: start.position.toString(),
    );
    final events = <SseEvent>[];
    final done = Completer<void>();
    connection.frames.listen(
      (f) {
        if (f is SseEvent) events.add(f);
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    await _eventually(() => stats.openStreams == 1);

    mocks.sim.setScenario('building-power');
    mocks.sim.advance(const Duration(minutes: 6));
    await _eventually(() => events.length >= 2);
    for (final e in events) {
      final data = JsonReader(jsonDecode(e.data), e.type);
      switch (e.type) {
        case 'client':
          expect(ClientStatus.fromJson(data).presence.state, 'offline');
        case 'attention':
          expect(data.string('op'), 'opened');
          expect(
            AttentionItem.fromJson(data.object('item')).kind,
            AttentionKind.roomOffline,
          );
        default:
          fail('unexpected ${e.type}');
      }
      expect(StreamPosition.tryParse(e.id)?.instance, start.position.instance);
    }

    connection.close();
    // The abort reaches the response stream through ReadOnlyHttpClient.
    await done.future.timeout(const Duration(seconds: 5));
    await _eventually(() => stats.openStreams == 0);
  });

  test('LiveStatusSync stays consistent with fresh snapshots', () async {
    final sync = LiveStatusSync(client);
    addTearDown(sync.dispose);
    await sync.start();
    await _eventually(() => sync.link == LinkState.live);

    mocks.sim.setScenario('staged-recovery');
    for (final minutes in [2, 5, 3, 10, 12]) {
      mocks.sim.advance(Duration(minutes: minutes));
      final fresh = await client.statusClients();
      final attention = await client.statusAttention();
      String key(ClientStatus c) =>
          '${c.clientName} ${c.presence.state} ${c.devices.connected}/'
          '${c.devices.disconnected} ${c.attentionCount}';
      await _eventually(
        () =>
            sync.clients.values.map(key).join('|') ==
                fresh.clients.map(key).join('|') &&
            sync.attention.keys.toSet().containsAll(
              attention.attention.map((a) => a.id),
            ) &&
            sync.attention.length == attention.attention.length,
      );
    }
    expect(stats.resetsSent, 0);
  });

  test('LiveStatusSync reloads after a reset', () async {
    final sync = LiveStatusSync(
      client,
      retryDelay: (_) => const Duration(milliseconds: 20),
    );
    addTearDown(sync.dispose);
    await sync.start();
    await _eventually(() => sync.link == LinkState.live);
    // Restart the mock: the stream drops, and the resume position belongs
    // to the old server start.
    final port = mocks.server.port;
    final scenario = mocks.sim.scenario.name;
    await mocks.close();
    stats = AvsmMockStats();
    mocks = await startMockServers(
      port: port,
      scenario: scenario,
      sources: [AvsmMockSource(stats: stats)],
    );
    await _eventually(() => stats.resetsSent == 1);
    await _eventually(() => sync.link == LinkState.live);
    final fresh = await client.statusClients();
    expect(sync.clients.length, fresh.clients.length);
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
