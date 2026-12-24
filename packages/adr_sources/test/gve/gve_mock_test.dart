import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart' as mock;
import 'package:test/test.dart';

/// Records `METHOD path` of every request that leaves the adapter.
final class RecordingClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  final List<String> log = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    log.add('${request.method} ${request.url.path}');
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

final class MutableSecrets implements SecretResolver {
  MutableSecrets(this.value);
  String value;

  @override
  Future<String?> read(String secretRef) async => value;
}

void main() {
  late mock.MockServersHandle mocks;
  late RecordingClient recorder;
  late MutableSecrets secrets;
  late GveSource gve;
  const fake = mock.GveMockSource();

  Future<void> start({
    String scenario = 'healthy',
    mock.GveMockSource source = fake,
    Map<String, Object?> options = const {},
    String? password,
  }) async {
    mocks = await mock.startMockServers(
      seed: 42,
      scenario: scenario,
      timeoutDelay: const Duration(milliseconds: 50),
      sources: [source],
    );
    recorder = RecordingClient();
    secrets = MutableSecrets(password ?? source.fakeCredentials['password']!);
    gve = createGveSource(
      SourceConfig(
        id: 'gve-mock',
        kind: SourceKind.gve,
        label: 'GVE (mock)',
        baseUrl: mocks.uriFor(source),
        options: {'username': source.fakeCredentials['username'], ...options},
        secretRef: 'gve-mock-password',
      ),
      secrets,
      inner: recorder,
      allowInsecureLoopback: true,
    );
  }

  tearDown(() async {
    await gve.close();
    await mocks.close();
  });

  mock.FakeCampus campus() => mocks.sim.campus;

  Iterable<mock.Device> gveDevices() => campus()
      .devicesKnownTo(mock.CampusSource.gve)
      .where((d) => d.role != mock.DeviceRole.controlProcessor);

  Iterable<mock.Device> gveControllers() => campus()
      .devicesKnownTo(mock.CampusSource.gve)
      .where((d) => d.role == mock.DeviceRole.controlProcessor);

  mock.Device controllerOf(mock.Device d) => d.room.devices.firstWhere(
    (x) =>
        x.role == mock.DeviceRole.controlProcessor &&
        x.knownTo(mock.CampusSource.gve),
  );

  bool online(mock.Device d) => mocks.sim.stateOf(d) == mock.DeviceState.online;

  /// What the adapter should report for [d] right now.
  ObservedState expected(mock.Device d) {
    if (d.role == mock.DeviceRole.controlProcessor) {
      return online(d) ? ObservedState.online : ObservedState.offline;
    }
    if (!online(controllerOf(d))) return ObservedState.unknown;
    return online(d) ? ObservedState.online : ObservedState.offline;
  }

  /// Pairs each campus device GVE knows with the adapter's identity and
  /// observation for it.
  Map<mock.Device, (DeviceIdentity, Observation)> match(SourceSnapshot s) {
    final observations = {for (final o in s.observations) o.nativeId: o};
    final result = <mock.Device, (DeviceIdentity, Observation)>{};
    for (final identity in s.identities) {
      final mock.Device truth;
      if (identity.nativeId.startsWith('controller:')) {
        truth = gveControllers().singleWhere((d) => d.ip == identity.ip);
      } else {
        truth = gveDevices().singleWhere(
          (d) =>
              d.room.names[mock.CampusSource.gve] == identity.roomHint &&
              d.labels[mock.CampusSource.gve] == identity.name,
        );
      }
      expect(result.containsKey(truth), isFalse, reason: '$truth twice');
      result[truth] = (identity, observations[identity.nativeId]!);
    }
    return result;
  }

  void expectOnlyReads() {
    for (final line in recorder.log) {
      if (line.startsWith('POST ')) {
        expect(line, 'POST /gve/GVE/api/auth');
      } else {
        expect(line, startsWith('GET '));
      }
    }
  }

  test('healthy: every GVE device and controller, in its true state', () async {
    await start();
    final snapshot = await gve.poll();
    expect(snapshot.health.status, SourceStatus.ok);
    final matched = match(snapshot);
    expect(matched.length, gveDevices().length + gveControllers().length);
    expect(snapshot.identities, hasLength(matched.length));
    for (final MapEntry(key: truth, value: (identity, observation))
        in matched.entries) {
      expect(observation.state, expected(truth), reason: '$truth');
      expect(identity.roomHint, truth.room.names[mock.CampusSource.gve]);
      if (truth.role == mock.DeviceRole.controlProcessor) {
        expect(identity.macKey, truth.mac);
        expect(identity.model, truth.model);
        expect(identity.firmware, truth.firmware);
        expect(identity.hostnameKey, truth.hostname.toLowerCase());
      } else {
        expect(identity.model, truth.model);
        expect(identity.manufacturer, truth.manufacturer);
      }
    }
    expect(
      snapshot.identities.any(
        (i) => i.nativeId == 'device:${mock.GveMockSource.retiredDeviceId}',
      ),
      isFalse,
      reason: 'the inactive device is not tracked',
    );
    expectOnlyReads();
    expect(recorder.log.where((l) => l.startsWith('POST')), hasLength(1));
  });

  test('testConnection signs in and counts rooms', () async {
    await start();
    final health = await gve.testConnection();
    expect(health.status, SourceStatus.ok);
    final rooms = campus().roomsKnownTo(mock.CampusSource.gve).length;
    expect(health.message, 'Signed in. GVE lists $rooms rooms.');
  });

  test('building-power: controllers offline, their devices unknown', () async {
    await start(scenario: 'building-power');
    await gve.poll();
    mocks.sim.advance(const Duration(minutes: 3));
    final snapshot = await gve.poll();
    final matched = match(snapshot);
    final sci = matched.entries.where(
      (e) => e.key.building.code == mock.buildingPowerTarget,
    );
    expect(sci, isNotEmpty);
    for (final MapEntry(key: truth, value: (_, observation)) in sci) {
      if (truth.role == mock.DeviceRole.controlProcessor) {
        expect(observation.state, ObservedState.offline);
      } else {
        // GVE still says many of these are Connected; the adapter does not
        // trust that while the controller is offline.
        expect(observation.state, ObservedState.unknown);
        expect(observation.detail, contains('controller is offline'));
      }
    }
    for (final MapEntry(key: truth, value: (_, observation))
        in matched.entries) {
      expect(observation.state, expected(truth), reason: '$truth');
    }
    expect(snapshot.health.message, contains('controllers are offline'));
    expectOnlyReads();
  });

  test('firmware-brick: bricked touch panels are offline', () async {
    await start(scenario: 'firmware-brick');
    mocks.sim.advance(const Duration(minutes: 3));
    final matched = match(await gve.poll());
    final bricked = matched.entries.where(
      (e) =>
          e.key.model == mock.FakeCampus.brickModel &&
          e.key.firmware == mock.FakeCampus.brickFirmware &&
          online(controllerOf(e.key)),
    );
    expect(bricked, isNotEmpty);
    for (final MapEntry(value: (identity, observation)) in bricked) {
      expect(observation.state, ObservedState.offline);
      expect(identity.model, mock.FakeCampus.brickModel);
    }
  });

  test('source-down: unreachable, never offline, then recovers', () async {
    await start(scenario: 'source-down');
    final before = await gve.poll();
    expect(before.health.status, SourceStatus.ok);

    mocks.sim.advance(const Duration(minutes: 2));
    await expectLater(
      gve.poll(),
      throwsA(isA<SourceUnreachableException>()),
      reason: 'HTTP 503',
    );
    expect(gve.health.status, SourceStatus.unreachable);
    expect(gve.health.lastSuccess, before.health.lastSuccess);
    expect(gve.health.status.isUsable, isFalse);

    mocks.sim.advance(const Duration(minutes: 9));
    await expectLater(
      gve.poll(),
      throwsA(isA<SourceUnreachableException>()),
      reason: 'HTTP 504 after hanging',
    );
    final down = await gve.testConnection();
    expect(down.status, SourceStatus.unreachable);

    mocks.sim.advance(const Duration(minutes: 15));
    final after = await gve.poll();
    expect(after.health.status, SourceStatus.ok);
    expect(
      after.observations.where((o) => o.state == ObservedState.offline).length,
      before.observations.where((o) => o.state == ObservedState.offline).length,
    );
    expectOnlyReads();
  });

  test('bad password: authFailed, and not retried automatically', () async {
    await start(password: 'not-the-password');
    await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
    expect(gve.health.status, SourceStatus.authFailed);
    await expectLater(gve.poll(), throwsA(isA<SourceAuthException>()));
    expect(
      recorder.log.where((l) => l.startsWith('POST')),
      hasLength(1),
      reason: 'the rejected password is not sent again',
    );
    expect(recorder.log.where((l) => l.startsWith('GET')), isEmpty);

    secrets.value = fake.fakeCredentials['password']!;
    final snapshot = await gve.poll();
    expect(snapshot.health.status, SourceStatus.ok);
    expectOnlyReads();
  });

  test('re-signs in when the session expires', () async {
    const shortLived = mock.GveMockSource(
      sessionIdleTimeout: Duration(minutes: 1),
    );
    await start(source: shortLived);
    await gve.poll();
    mocks.sim.advance(const Duration(minutes: 2));
    recorder.log.clear();
    final snapshot = await gve.poll();
    expect(snapshot.health.status, SourceStatus.ok);
    expect(recorder.log.take(5), [
      'GET /gve/GVE/api/rooms',
      'POST /gve/GVE/api/auth',
      'GET /gve/GVE/api/rooms',
      'GET /gve/GVE/api/devices',
      'GET /gve/GVE/api/controllers',
    ]);
    expectOnlyReads();
  });

  test('re-signs in after a redirect to a login page', () async {
    const redirecting = mock.GveMockSource(
      sessionIdleTimeout: Duration(minutes: 1),
      loginRedirect: true,
    );
    await start(source: redirecting);
    await gve.poll();
    mocks.sim.advance(const Duration(minutes: 2));
    recorder.log.clear();
    final snapshot = await gve.poll();
    expect(snapshot.health.status, SourceStatus.ok);
    // The redirect to the login page is not followed: a 3xx alone means the
    // session ended.
    expect(recorder.log.take(3), [
      'GET /gve/GVE/api/rooms',
      'POST /gve/GVE/api/auth',
      'GET /gve/GVE/api/rooms',
    ]);
    expect(recorder.log, isNot(contains('GET /gve/GVE/Login')));
    expectOnlyReads();
  });

  test('filters: device types, ignored rooms and controllers', () async {
    await start(
      options: {
        'deviceTypes': ['Video_Projector'],
        'includeControllers': false,
        'lookupModels': false,
      },
    );
    final firstRoom = campus().roomsKnownTo(mock.CampusSource.gve).first;
    final name = firstRoom.names[mock.CampusSource.gve]!;
    await gve.close();
    gve = createGveSource(
      SourceConfig(
        id: 'gve-mock',
        kind: SourceKind.gve,
        label: 'GVE (mock)',
        baseUrl: mocks.uriFor(fake),
        options: {
          'username': fake.fakeCredentials['username'],
          'deviceTypes': ['Video_Projector'],
          'includeControllers': false,
          'lookupModels': false,
          // Spelled differently from GVE on purpose.
          'ignoreRooms': [name.toLowerCase().replaceAll(' ', '-')],
        },
        secretRef: 'gve-mock-password',
      ),
      secrets,
      inner: recorder = RecordingClient(),
      allowInsecureLoopback: true,
    );
    final snapshot = await gve.poll();
    final projectors = gveDevices().where(
      (d) => d.role == mock.DeviceRole.projector && d.room != firstRoom,
    );
    expect(snapshot.identities, hasLength(projectors.length));
    expect(
      snapshot.identities.every((i) => i.deviceType == 'Video_Projector'),
      isTrue,
    );
    expect(snapshot.identities.any((i) => i.roomHint == name), isFalse);
    expect(recorder.log.any((l) => l.contains('/model/')), isFalse);
  });
}
