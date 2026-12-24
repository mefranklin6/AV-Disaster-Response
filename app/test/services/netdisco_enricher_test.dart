import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:av_disaster_response/services/netdisco_enricher.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// A control-system source that knows IPs but not MACs.
final class IpOnlySource implements DeviceSource {
  IpOnlySource(this.clock);

  final DateTime Function() clock;

  @override
  String get id => 'gve';

  @override
  SourceKind get kind => SourceKind.gve;

  @override
  Future<SourceSnapshot> poll() async {
    final now = clock();
    return SourceSnapshot(
      sourceId: id,
      fetchedAt: now,
      identities: [
        for (var n = 1; n <= 3; n++)
          DeviceIdentity(
            sourceId: id,
            kind: kind,
            nativeId: 'g$n',
            name: 'SCI 10$n Projector',
            roomHint: 'SCI 10$n',
            ip: '10.0.0.$n',
          ),
      ],
      observations: [
        for (var n = 1; n <= 3; n++)
          Observation(
            sourceId: id,
            nativeId: 'g$n',
            state: ObservedState.online,
            observedAt: now,
          ),
      ],
      health: SourceHealth(
        sourceId: id,
        status: SourceStatus.ok,
        lastAttempt: now,
        lastSuccess: now,
      ),
    );
  }

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {}
}

/// A NetDisco stand-in: polls nothing, answers lookups for two IPs.
final class FakeNetdisco implements DeviceSource, AddressLookup {
  final List<List<String>> asked = [];

  /// When set, lookups throw it.
  Object? fail;

  @override
  String get id => 'nd';

  @override
  SourceKind get kind => SourceKind.netdisco;

  @override
  Future<List<DeviceIdentity>> lookup({
    Iterable<String> ips = const [],
    Iterable<String> macs = const [],
  }) async {
    asked.add(ips.toList());
    final f = fail;
    if (f != null) throw f;
    return [
      for (final ip in ips)
        if (ip != '10.0.0.3')
          DeviceIdentity(
            sourceId: id,
            kind: kind,
            nativeId: 'aa:bb:cc:00:00:0${ip.split('.').last}',
            mac: 'aa:bb:cc:00:00:0${ip.split('.').last}',
            ip: ip,
          ),
    ];
  }

  @override
  Future<SourceSnapshot> poll() async => SourceSnapshot(
    sourceId: id,
    fetchedAt: DateTime.now(),
    identities: const [],
    observations: const [],
    health: SourceHealth(sourceId: id, status: SourceStatus.ok),
  );

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {}
}

void main() {
  test('asks NetDisco once for MAC-less IPs and links the answers', () {
    fakeAsync((async) {
      final clock = async.getClock(DateTime(2026, 12, 23, 10));
      final netdisco = FakeNetdisco();
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(
        testCampus(
          sources: [
            gveConfig(),
            SourceConfig(
              id: 'nd',
              kind: SourceKind.netdisco,
              label: 'NetDisco',
              baseUrl: Uri.parse('https://netdisco.example.edu'),
            ),
          ],
        ),
        force: true,
      );
      async.flushMicrotasks();
      final monitor = MonitorService(
        store: store,
        registry: SourceRegistry(
          secrets: MemorySecretStore(),
          deviceFactories: {
            SourceKind.gve: (_, _) => IpOnlySource(clock.now),
            SourceKind.netdisco: (_, _) => netdisco,
          },
        ),
        config: config,
        clock: clock,
      );
      final enricher = NetdiscoEnricher(monitor: monitor, clock: clock)
        ..start();
      monitor.start();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));

      expect(netdisco.asked, hasLength(1));
      expect(
        netdisco.asked.single,
        unorderedEquals(['10.0.0.1', '10.0.0.2', '10.0.0.3']),
      );
      final devices = monitor.latest!.devices;
      expect(devices, hasLength(3), reason: 'linked, not duplicated');
      final g1 = devices.firstWhere(
        (d) => d.identities.any((i) => i.nativeId == 'g1'),
      );
      expect(g1.macs, {'AA:BB:CC:00:00:01'});

      // Not asked again before the retry period, even after more polls.
      async.elapse(const Duration(minutes: 10));
      expect(netdisco.asked, hasLength(1));
      async.elapse(const Duration(hours: 6));
      expect(netdisco.asked.length, 2);
      expect(netdisco.asked.last, ['10.0.0.3']);

      enricher.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('a failed lookup is retried after minutes, not hours', () {
    fakeAsync((async) {
      final clock = async.getClock(DateTime(2026, 12, 23, 10));
      final netdisco = FakeNetdisco()
        ..fail = SourceUnreachableException('NetDisco is down.');
      final store = MemoryLocalStore();
      final config = ConfigService(store);
      config.save(
        testCampus(
          sources: [
            gveConfig(),
            SourceConfig(
              id: 'nd',
              kind: SourceKind.netdisco,
              label: 'NetDisco',
              baseUrl: Uri.parse('https://netdisco.example.edu'),
            ),
          ],
        ),
        force: true,
      );
      async.flushMicrotasks();
      final monitor = MonitorService(
        store: store,
        registry: SourceRegistry(
          secrets: MemorySecretStore(),
          deviceFactories: {
            SourceKind.gve: (_, _) => IpOnlySource(clock.now),
            SourceKind.netdisco: (_, _) => netdisco,
          },
        ),
        config: config,
        clock: clock,
      );
      final enricher = NetdiscoEnricher(monitor: monitor, clock: clock)
        ..start();
      monitor.start();
      async.elapse(const Duration(seconds: 1));
      expect(netdisco.asked, hasLength(1));

      netdisco.fail = null;
      async.elapse(const Duration(minutes: 10));
      expect(netdisco.asked, hasLength(1), reason: 'not hammered');
      async.elapse(const Duration(minutes: 6));
      expect(netdisco.asked, hasLength(2), reason: 'retried after 15 min');
      final g1 = monitor.latest!.devices.firstWhere(
        (d) => d.identities.any((i) => i.nativeId == 'g1'),
      );
      expect(g1.macs, {'AA:BB:CC:00:00:01'});

      enricher.dispose();
      monitor.dispose();
      async.flushMicrotasks();
    });
  });
}
