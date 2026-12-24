import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart' hide Room, SourceStatus;
import 'package:mock_servers/mock_servers.dart' as mock show Room;
import 'package:test/test.dart';

const _mock = AvsmMockSource();
const _tokenRef = 'avsm-token';

/// Records every request that leaves the adapter, then sends it on
/// unchanged (so abortable, streamed requests keep working).
final class _Recorder extends http.BaseClient {
  final http.Client _inner = http.Client();
  final List<String> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add('${request.method} ${request.url.path}');
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

void main() {
  late MockServersHandle mocks;
  late _Recorder recorder;

  Future<MockServersHandle> start({
    String scenario = 'healthy',
    AvsmMockSource source = _mock,
  }) async {
    final handle = await startMockServers(
      scenario: scenario,
      sources: [source],
    );
    addTearDown(handle.close);
    return handle;
  }

  SourceConfig config({
    Map<String, Object?> options = const {},
    Uri? baseUrl,
    String? secretRef = _tokenRef,
  }) => SourceConfig(
    id: 'avsm-main',
    kind: SourceKind.avsm,
    label: 'AV-System-Metrics (mock)',
    baseUrl: baseUrl ?? mocks.uriFor(_mock),
    options: options,
    secretRef: secretRef,
  );

  AvsmSource source({
    Map<String, Object?> options = const {},
    String? token = AvsmMockSource.token,
    Uri? baseUrl,
    bool allowInsecureLoopback = true,
  }) {
    final s = AvsmSource(
      config(options: options, baseUrl: baseUrl),
      InMemorySecretResolver({_tokenRef: ?token}),
      inner: recorder,
      allowInsecureLoopback: allowInsecureLoopback,
      watchInterval: const Duration(milliseconds: 100),
      roomDetailSpacing: Duration.zero,
      retryDelay: (_) => const Duration(milliseconds: 50),
    );
    addTearDown(s.close);
    return s;
  }

  List<String> avsmNames(bool Function(mock.Room room) where) => [
    for (final room in mocks.sim.campus.roomsKnownTo(CampusSource.avsm))
      if (where(room)) room.names[CampusSource.avsm]!,
  ];

  ObservedState roomState(SourceSnapshot s, String client) => s.observations
      .singleWhere((o) => o.nativeId == AvsmIds.room(client))
      .state;

  void expectOnlyGets() {
    expect(recorder.requests, isNotEmpty);
    for (final r in recorder.requests) {
      expect(r, startsWith('GET '));
    }
  }

  setUp(() async {
    recorder = _Recorder();
    mocks = await start();
  });

  test('factory fits DeviceSourceFactory', () {
    final DeviceSourceFactory factory = createAvsmSource;
    final s = factory(config(), InMemorySecretResolver());
    addTearDown(s.close);
    expect(s.kind, SourceKind.avsm);
    expect(s.id, 'avsm-main');
  });

  group('poll', () {
    test('healthy: every room and its named devices', () async {
      final s = await source().poll();
      expect(s.health.status, SourceStatus.ok);
      expect(s.sourceId, 'avsm-main');

      final campus = mocks.sim.campus;
      final rooms = campus.roomsKnownTo(CampusSource.avsm).toList();
      final roomIdentities = s.identities.where(
        (i) => i.nativeId.startsWith('room:'),
      );
      expect(roomIdentities, hasLength(rooms.length));
      expect(s.observations, hasLength(s.identities.length));

      var namedOffline = 0;
      for (final room in rooms) {
        final name = room.names[CampusSource.avsm]!;
        final cp = room.devices.firstWhere(
          (d) => d.role == DeviceRole.controlProcessor,
        );
        expect(
          roomState(s, name),
          cp.baselineOffline ? ObservedState.offline : ObservedState.online,
          reason: name,
        );
        // Devices that are down on a normal day are named by attention.
        for (final d in room.devices) {
          if (d == cp || !d.knownTo(CampusSource.avsm)) continue;
          if (!d.baselineOffline || cp.baselineOffline) continue;
          final id = AvsmIds.device(name, d.labels[CampusSource.avsm]!);
          final obs = s.observations.singleWhere((o) => o.nativeId == id);
          expect(obs.state, ObservedState.offline);
          final identity = s.identities.singleWhere((i) => i.nativeId == id);
          expect(identity.roomHint, name);
          namedOffline++;
        }
      }
      expect(namedOffline, greaterThan(0), reason: 'the seed has some');
      expect(recorder.requests.toSet(), {
        'GET /avsm/api/v1/status/clients',
        'GET /avsm/api/v1/status/attention',
      });
    });

    test('building-power: the building\'s rooms go offline', () async {
      final avsm = source();
      mocks.sim.setScenario('building-power');
      var s = await avsm.poll();
      final sci = avsmNames((r) => r.building.code == buildingPowerTarget);
      expect(sci, isNotEmpty);
      for (final name in sci) {
        expect(roomState(s, name), ObservedState.online);
      }

      mocks.sim.advance(const Duration(minutes: 6));
      s = await avsm.poll();
      for (final name in sci) {
        final obs = s.observations.singleWhere(
          (o) => o.nativeId == AvsmIds.room(name),
        );
        expect(obs.state, ObservedState.offline);
        expect(obs.detail, 'Has not reported for more than 3 minutes.');
      }
      final others = avsmNames(
        (r) =>
            r.building.code != buildingPowerTarget &&
            !r.devices.first.baselineOffline,
      );
      for (final name in others) {
        expect(roomState(s, name), ObservedState.online);
      }
      expectOnlyGets();
    });

    test('source-down (GVE) leaves AVSM readable', () async {
      final avsm = source();
      mocks.sim.setScenario('source-down');
      mocks.sim.advance(const Duration(minutes: 12));
      final s = await avsm.poll();
      expect(s.health.status, SourceStatus.ok);
      expect(s.identities, isNotEmpty);
    });

    test('a stopped server is unreachable, never offline data', () async {
      final avsm = source();
      await avsm.poll();
      await mocks.close();
      await expectLater(
        avsm.poll(),
        throwsA(
          isA<SourceUnreachableException>().having(
            (e) => e.status,
            'status',
            SourceStatus.unreachable,
          ),
        ),
      );
      final health = await avsm.testConnection();
      expect(health.status, SourceStatus.unreachable);
      expect(health.lastSuccess, isNotNull);
    });

    test('room details are read one room at a time', () async {
      final stats = AvsmMockStats();
      mocks = await start(
        source: AvsmMockSource(
          stats: stats,
          responseDelay: const Duration(milliseconds: 5),
        ),
      );
      final avsm = source(options: {AvsmSource.loadRoomDetailsOption: true});
      // A watch runs at the same time and shares the limit.
      final sub = avsm.watch()!.listen((_) {});
      addTearDown(sub.cancel);
      final s = await avsm.poll();

      final withDevices = mocks.sim.campus
          .roomsKnownTo(CampusSource.avsm)
          .where(
            (r) =>
                r.devices.where((d) => d.knownTo(CampusSource.avsm)).length > 1,
          )
          .toList();
      expect(withDevices, isNotEmpty);
      for (final room in withDevices) {
        final name = room.names[CampusSource.avsm]!;
        final panel = room.devices.firstWhere(
          (d) => d.role == DeviceRole.touchPanel,
        );
        final id = AvsmIds.device(name, panel.labels[CampusSource.avsm]!);
        final obs = s.observations.singleWhere((o) => o.nativeId == id);
        expect(
          obs.state,
          panel.baselineOffline ? ObservedState.offline : ObservedState.online,
        );
      }
      expect(
        stats.requests.where((r) => r.contains('/status/clients/')),
        hasLength(withDevices.length),
      );
      expect(stats.peakInFlight, lessThanOrEqualTo(3));
      expect(stats.rateLimited, 0);
      expectOnlyGets();
    });

    test('answers from the live stream without requests', () async {
      final avsm = source();
      final first = Completer<void>();
      final sub = avsm.watch()!.listen((s) {
        if (!first.isCompleted && s.identities.isNotEmpty) first.complete();
      });
      addTearDown(sub.cancel);
      await first.future.timeout(const Duration(seconds: 10));
      // Let the stream connect.
      await _eventually(
        () => recorder.requests.any((r) => r.endsWith('/stream')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final before = recorder.requests.length;
      final s = await avsm.poll();
      expect(s.identities, isNotEmpty);
      expect(recorder.requests.length, before);
    });
  });

  group('credentials and configuration', () {
    test('a missing token is misconfigured and nothing is sent', () async {
      // A token that was never entered is a setup problem; authFailed is
      // kept for a token the server refused.
      final avsm = source(token: null);
      await expectLater(
        avsm.poll(),
        throwsA(
          isA<SourceConfigException>().having(
            (e) => e.status,
            'status',
            SourceStatus.misconfigured,
          ),
        ),
      );
      expect((await avsm.testConnection()).status, SourceStatus.misconfigured);
      await expectLater(avsm.watch(), emitsError(isA<SourceConfigException>()));
      expect(recorder.requests, isEmpty);
    });

    test('no secret reference is misconfigured too', () async {
      final avsm = AvsmSource(
        config(secretRef: null),
        InMemorySecretResolver(),
        inner: recorder,
        allowInsecureLoopback: true,
      );
      addTearDown(avsm.close);
      expect((await avsm.testConnection()).status, SourceStatus.misconfigured);
    });

    test('a rejected token is authFailed and never echoed', () async {
      const wrong = 'Zq7wrongTokenValue0123456789abcdefXYZ';
      final avsm = source(token: wrong);
      Object? error;
      try {
        await avsm.poll();
      } on SourceException catch (e) {
        error = e;
      }
      expect(error, isA<SourceAuthException>());
      expect(error.toString(), isNot(contains(wrong)));
      final health = await avsm.testConnection();
      expect(health.status, SourceStatus.authFailed);
      expect(health.message, isNot(contains(wrong)));
      expect(health.toJson().toString(), isNot(contains(wrong)));
      expect(avsm.toString(), isNot(contains(wrong)));

      final watched = avsm.watch()!;
      await expectLater(watched, emitsError(isA<SourceAuthException>()));
    });

    test('plain http needs loopback and the mock switch', () async {
      final remote = source(baseUrl: Uri.parse('http://avsm.example.edu'));
      expect(
        (await remote.testConnection()).status,
        SourceStatus.misconfigured,
      );
      final strict = source(allowInsecureLoopback: false);
      expect(
        (await strict.testConnection()).status,
        SourceStatus.misconfigured,
      );
      await expectLater(strict.poll(), throwsA(isA<SourceConfigException>()));
      expect(recorder.requests, isEmpty);
    });

    test('a missing address is misconfigured', () async {
      final avsm = AvsmSource(
        SourceConfig(
          id: 'x',
          kind: SourceKind.avsm,
          label: 'x',
          secretRef: _tokenRef,
        ),
        InMemorySecretResolver({_tokenRef: AvsmMockSource.token}),
      );
      addTearDown(avsm.close);
      expect((await avsm.testConnection()).status, SourceStatus.misconfigured);
    });

    test('sign-in paths are denied whatever the method', () {
      final client = ReadOnlyHttpClient(
        deniedPaths: AvsmSource.deniedPaths,
        allowInsecureLoopback: true,
      );
      addTearDown(client.close);
      for (final path in ['/auth/login', '/avsm/auth/logout', '/auth']) {
        expect(
          () => client.checkAllowed('GET', Uri.parse('https://h$path')),
          throwsA(isA<ReadOnlyViolation>()),
        );
      }
      client.checkAllowed(
        'GET',
        Uri.parse('https://h/api/v1/status/attention'),
      );
    });

    test('testConnection reports facts', () async {
      final health = await source().testConnection();
      expect(health.status, SourceStatus.ok);
      final rooms = mocks.sim.campus.roomsKnownTo(CampusSource.avsm).length;
      expect(health.message, 'Connected. 127.0.0.1 reports $rooms rooms.');
      expect(recorder.requests, ['GET /avsm/health', 'GET /avsm/api/v1/info']);
    });
  });

  group('watch', () {
    test('emits a change after sim.advance', () async {
      mocks.sim.setScenario('building-power');
      final avsm = source();
      final snapshots = _SnapshotQueue(avsm.watch()!);
      addTearDown(snapshots.cancel);

      final first = await snapshots.next.timeout(const Duration(seconds: 10));
      expect(first.health.status, SourceStatus.ok);
      final sci = avsmNames((r) => r.building.code == buildingPowerTarget);
      expect(roomState(first, sci.first), ObservedState.online);
      // Wait for the stream itself, so the change arrives over SSE.
      await _eventually(
        () => recorder.requests.any((r) => r.endsWith('/stream')),
      );
      final requestsBefore = recorder.requests.length;

      mocks.sim.advance(const Duration(minutes: 6));
      SourceSnapshot? changed;
      while (changed == null) {
        final s = await snapshots.next.timeout(const Duration(seconds: 10));
        if (s.identities.isNotEmpty &&
            sci.every((n) => roomState(s, n) == ObservedState.offline)) {
          changed = s;
        }
      }
      expect(changed.health.status, SourceStatus.ok);
      expect(
        recorder.requests.length,
        requestsBefore,
        reason: 'the change came over the open stream',
      );
      expectOnlyGets();
    });

    test('losing the server emits degraded, then unreachable', () async {
      final avsm = source(options: {AvsmSource.staleAfterSecondsOption: 1});
      final snapshots = _SnapshotQueue(avsm.watch()!);
      addTearDown(snapshots.cancel);
      final first = await snapshots.next.timeout(const Duration(seconds: 10));
      expect(first.health.status, SourceStatus.ok);
      await _eventually(
        () => recorder.requests.any((r) => r.endsWith('/stream')),
      );

      await mocks.close();
      var s = await snapshots.next.timeout(const Duration(seconds: 10));
      while (s.health.status == SourceStatus.ok) {
        s = await snapshots.next.timeout(const Duration(seconds: 10));
      }
      expect(s.health.status, SourceStatus.degraded);
      expect(s.health.message, contains('Lost the live connection'));
      expect(s.identities, isNotEmpty, reason: 'last readings are kept');

      while (s.health.status != SourceStatus.unreachable) {
        s = await snapshots.next.timeout(const Duration(seconds: 10));
      }
      expect(s.identities, isEmpty);
      expect(s.observations, isEmpty);
    });

    test('close stops the stream', () async {
      final stats = AvsmMockStats();
      // The server notices a closed connection on its next write.
      mocks = await start(
        source: AvsmMockSource(
          stats: stats,
          keepAliveInterval: const Duration(milliseconds: 100),
        ),
      );
      final avsm = source();
      final sub = avsm.watch()!.listen((_) {});
      await _eventually(() => stats.openStreams == 1);
      await avsm.close();
      await sub.cancel();
      await _eventually(() => stats.openStreams == 0);
      expect(() => avsm.poll(), throwsStateError);
    });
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

/// Pulls events from a stream one at a time.
final class _SnapshotQueue<T> {
  _SnapshotQueue(Stream<T> stream) {
    _subscription = stream.listen(
      (e) => _deliver(e, null),
      onError: (Object e) => _deliver(null, e),
    );
  }

  late final StreamSubscription<T> _subscription;
  final List<(T?, Object?)> _ready = [];
  final List<Completer<T>> _waiting = [];

  void _deliver(T? value, Object? error) {
    if (_waiting.isNotEmpty) {
      final c = _waiting.removeAt(0);
      error == null ? c.complete(value as T) : c.completeError(error);
    } else {
      _ready.add((value, error));
    }
  }

  /// The next event.
  Future<T> get next {
    if (_ready.isNotEmpty) {
      final (value, error) = _ready.removeAt(0);
      return error == null ? Future.value(value as T) : Future.error(error);
    }
    final c = Completer<T>();
    _waiting.add(c);
    return c.future;
  }

  /// Stops listening.
  Future<void> cancel() => _subscription.cancel();
}
