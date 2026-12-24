import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

final t0 = DateTime.utc(2026, 9, 1, 8);

NetworkBaseline sampleBaseline({List<String>? ips}) => NetworkBaseline(
  id: 'fall',
  createdAt: t0,
  subnets: [SubnetSpec(cidr: '10.20.30.0/24', label: 'Science Hall AV')],
  entries: [
    for (final ip in ips ?? ['10.20.30.11', '10.20.30.12'])
      BaselineEntry(
        ip: ip,
        mac: '00:00:5A:00:00:${ip.split('.').last}',
        hostname: 'sci-${ip.split('.').last}-proj',
        ouiVendor: 'Example Networks Inc.',
        firstSeen: t0,
        lastSeen: t0,
      ),
  ],
);

LocalNetwork connected({List<String> gateways = const ['10.20.0.1']}) =>
    LocalNetwork(
      interfaces: [
        LocalInterface(
          address: '10.20.0.50',
          subnet: Ipv4Cidr.tryParse('10.20.0.0/24'),
        ),
      ],
      defaultGateways: gateways,
    );

Map<String, ObservedState> states(SourceSnapshot snapshot) => {
  for (final o in snapshot.observations) o.nativeId: o.state,
};

void main() {
  late FakePinger pinger;
  late FakeTime time;
  late NetworkBaseline? current;
  late LocalNetwork local;

  PingSource source({PingSourceSettings? settings, bool withLocal = true}) =>
      createPingSource(
        id: 'ping-main',
        baseline: () => current,
        pinger: pinger,
        settings: settings ?? const PingSourceSettings(packetsPerSecond: 0),
        localNetwork: withLocal ? _DynamicLocal(() => local) : null,
        clock: time.clock,
        sleep: time.sleep,
      );

  setUp(() {
    pinger = FakePinger(reachable: {'10.20.0.1'});
    time = FakeTime();
    current = sampleBaseline();
    local = connected();
  });

  test('identities come from the monitored baseline entries', () async {
    current = current!.copyWith(
      entries: [
        ...current!.entries,
        BaselineEntry(
          ip: '10.20.30.13',
          firstSeen: t0,
          lastSeen: t0,
          retired: true,
        ),
        BaselineEntry(
          ip: '10.20.30.14',
          firstSeen: t0,
          lastSeen: t0,
          coveredBySourceIds: {'gve'},
        ),
      ],
    );
    final snapshot = await source().poll();
    expect(snapshot.identities.map((i) => i.nativeId), [
      '10.20.30.11',
      '10.20.30.12',
    ]);
    final identity = snapshot.identities.first;
    expect(identity.kind, SourceKind.ping);
    expect(identity.sourceId, 'ping-main');
    expect(identity.ip, '10.20.30.11');
    expect(identity.mac, '00:00:5A:00:00:11');
    expect(identity.hostname, 'sci-11-proj');
    expect(identity.manufacturer, 'Example Networks Inc.');
    expect(pinger.pinged, isNot(contains('10.20.30.13')));
    expect(pinger.pinged, isNot(contains('10.20.30.14')));
  });

  test('a host is Offline only after the miss threshold', () async {
    final s = source();
    pinger.reachable.add('10.20.30.11');

    var snap = await s.poll();
    expect(states(snap), {
      '10.20.30.11': ObservedState.online,
      '10.20.30.12': ObservedState.unknown, // first miss, no history
    });
    expect(snap.health.status, SourceStatus.ok);
    expect(snap.health.message, '1 of 2 monitored hosts answered a ping.');

    pinger.reachable.remove('10.20.30.11');
    snap = await s.poll();
    expect(states(snap), {
      '10.20.30.11': ObservedState.online, // first miss keeps the old state
      '10.20.30.12': ObservedState.offline, // second miss
    });

    snap = await s.poll();
    expect(states(snap)['10.20.30.11'], ObservedState.offline);
    expect(snap.observations.first.detail, 'No reply to 2 pings in a row.');

    pinger.reachable.add('10.20.30.11');
    snap = await s.poll();
    expect(states(snap)['10.20.30.11'], ObservedState.online);
  });

  test('a threshold of 1 reports Offline at once', () async {
    final snap = await source(
      settings: const PingSourceSettings(packetsPerSecond: 0, missThreshold: 1),
    ).poll();
    expect(states(snap).values, everyElement(ObservedState.offline));
  });

  test('gateway silent: everything Unknown, misses not counted', () async {
    final s = source();
    pinger.reachable.remove('10.20.0.1');
    var snap = await s.poll();
    expect(states(snap).values, everyElement(ObservedState.unknown));
    expect(snap.health.status, SourceStatus.degraded);
    expect(
      snap.health.message,
      'The gateway 10.20.0.1 did not answer a ping from this PC. '
      'Ping status is Unknown for 2 monitored hosts.',
    );
    snap = await s.poll();
    expect(states(snap).values, everyElement(ObservedState.unknown));

    // Network back: the two outage polls did not count as misses.
    pinger.reachable.add('10.20.0.1');
    snap = await s.poll();
    expect(states(snap).values, everyElement(ObservedState.unknown));
    snap = await s.poll();
    expect(states(snap).values, everyElement(ObservedState.offline));
  });

  test('a configured gateway overrides the detected one', () async {
    pinger.reachable = {'10.20.0.254'};
    final snap = await source(
      settings: const PingSourceSettings(
        packetsPerSecond: 0,
        gatewayIp: '10.20.0.254',
      ),
    ).poll();
    expect(snap.health.status, SourceStatus.ok);
    expect(pinger.pinged.first, '10.20.0.254');
  });

  test('no gateway and every host silent: Unknown, not Offline', () async {
    local = connected(gateways: const []);
    current = sampleBaseline(ips: ['10.20.30.1', '10.20.30.2', '10.20.30.3']);
    final s = source();
    for (var i = 0; i < 3; i++) {
      final snap = await s.poll();
      expect(states(snap).values, everyElement(ObservedState.unknown));
      expect(snap.health.status, SourceStatus.degraded);
      expect(snap.health.message, contains('None of the 3 monitored hosts'));
    }
  });

  test('network-down details say whether hosts were pinged', () async {
    pinger.reachable.remove('10.20.0.1');
    var snap = await source().poll();
    expect(
      snap.observations.map((o) => o.detail),
      everyElement(startsWith('Not pinged')),
    );
    expect(pinger.pinged, everyElement('10.20.0.1'));

    local = connected(gateways: const []);
    current = sampleBaseline(ips: ['10.20.30.1', '10.20.30.2', '10.20.30.3']);
    snap = await source().poll();
    expect(
      snap.observations.map((o) => o.detail),
      everyElement(startsWith('No reply')),
    );
  });

  test('the all-silent minimum comes from the options', () async {
    local = connected(gateways: const []);
    final s = source(
      settings: PingSourceSettings.fromOptions({
        'packetsPerSecond': 0,
        'allSilentMinimumHosts': 2,
      }),
    );
    final snap = await s.poll();
    expect(snap.health.status, SourceStatus.degraded);
  });

  test('no gateway, too few hosts for the all-silent rule', () async {
    local = connected(gateways: const []);
    final s = source(withLocal: false);
    await s.poll();
    final snap = await s.poll();
    expect(states(snap).values, everyElement(ObservedState.offline));
  });

  test('no local network connection: Unknown', () async {
    local = LocalNetwork();
    final snap = await source().poll();
    expect(states(snap).values, everyElement(ObservedState.unknown));
    expect(snap.health.status, SourceStatus.degraded);
    expect(snap.health.message, contains('no active IPv4 network connection'));
    expect(pinger.pinged, isEmpty);
  });

  test('no baseline: poll throws a config error, test says so', () async {
    current = null;
    final s = source();
    await expectLater(s.poll(), throwsA(isA<SourceConfigException>()));
    final health = await s.testConnection();
    expect(health.status, SourceStatus.misconfigured);
    expect(health.message, contains('No network baseline'));
  });

  test('ping unavailable: poll throws unreachable, test reports it', () async {
    pinger.error = NetscanException(
      'The Windows ping service could not be used.',
    );
    final s = source();
    await expectLater(s.poll(), throwsA(isA<SourceUnreachableException>()));
    expect((await s.testConnection()).status, SourceStatus.unreachable);
  });

  test('any other pinger failure is a SourceUnreachableException', () async {
    pinger.error = StateError('pinger closed');
    final s = source();
    await expectLater(
      s.poll(),
      throwsA(
        isA<SourceUnreachableException>().having(
          (e) => e.message,
          'message',
          isNot(contains('closed')),
        ),
      ),
    );
  });

  test('testConnection pings this PC and counts hosts', () async {
    pinger.reachable.add('127.0.0.1');
    final health = await source().testConnection();
    expect(health.status, SourceStatus.ok);
    expect(health.message, contains('2 monitored hosts'));
  });

  test('every host retired or covered: ok with no observations', () async {
    current = current!.copyWith(
      entries: [for (final e in current!.entries) e.retire(t0)],
    );
    final snap = await source().poll();
    expect(snap.identities, isEmpty);
    expect(snap.health.status, SourceStatus.ok);
  });

  test('respects the concurrency limit', () async {
    current = sampleBaseline(
      ips: [for (var i = 1; i <= 40; i++) '10.20.30.$i'],
    );
    pinger.delay = const Duration(milliseconds: 1);
    await source(
      settings: const PingSourceSettings(packetsPerSecond: 0, concurrency: 4),
    ).poll();
    expect(pinger.maxInFlight, 4);
  });

  test('close closes the pinger; watch is null', () async {
    final s = source();
    expect(s.watch(), isNull);
    expect(s.kind, SourceKind.ping);
    await s.close();
    expect(pinger.closed, isTrue);
    await expectLater(s.poll(), throwsStateError);
  });

  group('settings', () {
    test('read from source options, which survive secret stripping', () {
      final config = SourceConfig(
        id: 'ping-main',
        kind: SourceKind.ping,
        label: 'Ping',
        options: {
          'concurrency': 8,
          'packetsPerSecond': 20,
          'timeoutMs': '500',
          'missThreshold': 3,
          'gatewayIp': '10.20.0.1',
          'baselineId': 'fall',
        },
      );
      expect(config.options, hasLength(6));
      final settings = PingSourceSettings.fromOptions(config.options);
      expect(settings.concurrency, 8);
      expect(settings.packetsPerSecond, 20);
      expect(settings.timeout, const Duration(milliseconds: 500));
      expect(settings.missThreshold, 3);
      expect(settings.gatewayIp, '10.20.0.1');
    });

    test('invalid values take defaults or are clamped', () {
      final settings = PingSourceSettings.fromOptions({
        'concurrency': 0,
        'missThreshold': 'lots',
        'gatewayIp': 'router',
      });
      expect(settings.concurrency, 1);
      expect(settings.missThreshold, 2);
      expect(settings.gatewayIp, isNull);
      expect(PingSourceSettings.fromOptions({}), const PingSourceSettings());
    });

    test('non-finite and negative numbers take defaults, never throw', () {
      const defaults = PingSourceSettings();
      for (final bad in <Object>[
        double.infinity,
        double.nan,
        'NaN',
        'Infinity',
        '-Infinity',
      ]) {
        final settings = PingSourceSettings.fromOptions({
          'concurrency': bad,
          'packetsPerSecond': bad,
          'timeoutMs': bad,
          'missThreshold': bad,
        });
        expect(settings, defaults, reason: '$bad');
      }
      expect(
        PingSourceSettings.fromOptions({'packetsPerSecond': -3})
            .packetsPerSecond,
        defaults.packetsPerSecond,
      );
      expect(
        PingSourceSettings.fromOptions({'packetsPerSecond': '0'})
            .packetsPerSecond,
        0,
      );
      expect(
        PingSourceSettings.fromOptions({'concurrency': 7.6}).concurrency,
        8,
      );
    });

    test('pingSourceFactory refuses a config of another kind', () {
      final factory = pingSourceFactory(
        baselines: (_) => sampleBaseline(),
        pinger: () => pinger,
      );
      expect(
        () => factory(
          SourceConfig(id: 'gve', kind: SourceKind.gve, label: 'GVE'),
          InMemorySecretResolver(),
        ),
        throwsArgumentError,
      );
    });

    test('pingSourceFactory builds a source for a config', () async {
      String? asked;
      final factory = pingSourceFactory(
        baselines: (id) {
          asked = id;
          return sampleBaseline();
        },
        pinger: () => pinger,
        localNetwork: StaticLocalNetworkInfo(connected()),
      );
      final s = factory(
        SourceConfig(
          id: 'ping-main',
          kind: SourceKind.ping,
          label: 'Ping',
          options: {'baselineId': 'fall', 'packetsPerSecond': 0},
        ),
        InMemorySecretResolver(),
      );
      expect(s.id, 'ping-main');
      final snap = await s.poll();
      expect(asked, 'fall');
      expect(snap.identities, hasLength(2));
    });
  });
}

class _DynamicLocal implements LocalNetworkInfo {
  _DynamicLocal(this._read);
  final LocalNetwork Function() _read;

  @override
  Future<LocalNetwork> read() async => _read();
}
