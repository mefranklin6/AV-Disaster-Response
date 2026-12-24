// The status board's network baseline facts: per enabled ping source, how
// many baseline hosts are not answering, and Unknown (never Offline) while
// the ping source is failing.

import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/status_state.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

const String gateway = '10.20.0.1';

NetworkBaseline baseline(String id, {String? label, int hosts = 4}) =>
    NetworkBaseline(
      id: id,
      label: label,
      createdAt: DateTime.utc(2026, 12, 1),
      entries: [
        for (var i = 0; i < hosts; i++)
          BaselineEntry(
            ip: '10.20.0.${10 + i}',
            firstSeen: DateTime.utc(2026, 12, 1),
            lastSeen: DateTime.utc(2026, 12, 1),
          ),
        // Neither is pinged, so neither counts.
        BaselineEntry(
          ip: '10.20.0.200',
          firstSeen: DateTime.utc(2026, 12, 1),
          lastSeen: DateTime.utc(2026, 12, 1),
          retired: true,
        ),
        BaselineEntry(
          ip: '10.20.0.201',
          firstSeen: DateTime.utc(2026, 12, 1),
          lastSeen: DateTime.utc(2026, 12, 1),
          coveredBySourceIds: const {'gve'},
        ),
      ],
    );

SourceConfig ping(
  String id, {
  String? baselineId,
  bool enabled = true,
  String label = 'Ping',
}) => SourceConfig(
  id: id,
  kind: SourceKind.ping,
  label: label,
  enabled: enabled,
  options: {PingSourceSettings.baselineIdOption: ?baselineId},
);

final class FakePinger implements Pinger {
  final Set<String> silent = {};
  Object? fail;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    final f = fail;
    if (f != null) throw f;
    return silent.contains(ip)
        ? PingResult.unreachable(ip)
        : PingResult(ip: ip, reachable: true);
  }

  @override
  Future<void> close() async {}
}

typedef _App = ({AppServices app, FakePinger pinger});

_App _open(
  FakeAsync async, {
  required List<SourceConfig> sources,
  List<NetworkBaseline> baselines = const [],
}) {
  final clock = async.getClock(start);
  final gve = FakeDeviceSource('gve', clock: clock.now);
  gve.devices['g101'] = 'SCI 101';
  final pinger = FakePinger();
  final store = MemoryLocalStore();
  store.saveConfig(
    testCampus(sources: [gveConfig(), ...sources])
        .copyWith(baselines: baselines),
  );
  late AppServices app;
  NetworkBaseline? find(String? id) {
    final saved = app.config.current.baselines;
    if (id == null) return saved.firstOrNull;
    return saved.where((b) => b.id == id).firstOrNull;
  }

  AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: SourceRegistry(
      secrets: MemorySecretStore(),
      deviceFactories: {
        SourceKind.gve: (_, _) => gve,
        SourceKind.ping: (c, _) {
          final id = c.options[PingSourceSettings.baselineIdOption];
          return createPingSource(
            id: c.id,
            baseline: () => find(id is String ? id : null),
            pinger: pinger,
            settings: const PingSourceSettings(
              missThreshold: 1,
              packetsPerSecond: 0,
              gatewayIp: gateway,
            ),
            clock: clock,
            closePinger: false,
          );
        },
      },
    ),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: clock,
  ).then((a) => app = a);
  async.flushMicrotasks();
  app.start();
  async.flushMicrotasks();
  return (app: app, pinger: pinger);
}

void _poll(FakeAsync async, AppServices app) {
  async.elapse(const Duration(minutes: 1));
  app.status.refresh();
  async.flushMicrotasks();
}

void _close(FakeAsync async, AppServices app) {
  app.dispose();
  async.flushMicrotasks();
}

PingBaselineCheck _only(AppServices app) =>
    app.status.pingBaselineChecks.single;

void main() {
  test('no ping source: no checks, saved baselines counted', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: const [],
        baselines: [baseline('fall'), baseline('spring')],
      );
      expect(a.app.status.pingBaselineChecks, isEmpty);
      expect(a.app.status.savedBaselineCount, 2);
      _close(async, a.app);
    });
  });

  test('a turned-off ping source is not checked', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall', enabled: false)],
        baselines: [baseline('fall')],
      );
      expect(a.app.status.pingBaselineChecks, isEmpty);
      _close(async, a.app);
    });
  });

  test('counts hosts not answering, from the ping readings', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall', label: 'Ping (Fall)')],
        baselines: [baseline('fall', label: 'Fall term')],
      );
      var check = _only(a.app);
      expect(check.sourceId, 'ping');
      expect(check.label, 'Ping (Fall)');
      expect(check.baselineLabel, 'Fall term');
      expect(check.status, SourceStatus.ok);
      expect(check.hosts, 4, reason: 'retired and covered hosts left out');
      expect(check.notAnswering, 0);
      expect(check.unknown, 0);
      expect(check.answering, 4);

      a.pinger.silent.addAll(['10.20.0.10', '10.20.0.11']);
      _poll(async, a.app);
      check = _only(a.app);
      expect(check.notAnswering, 2);
      expect(check.answering, 2);
      expect(check.lastSuccess, isNotNull);
      _close(async, a.app);
    });
  });

  test('a retired device is not counted', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall')],
        baselines: [baseline('fall')],
      );
      a.pinger.silent.add('10.20.0.10');
      _poll(async, a.app);
      expect(_only(a.app).notAnswering, 1);
      final device = a.app.status.devices.firstWhere(
        (d) => d.identities.any((i) => i.nativeId == '10.20.0.10'),
      );
      a.app.status.setRetired(device.id, true);
      async.flushMicrotasks();
      expect(_only(a.app).hosts, 3);
      expect(_only(a.app).notAnswering, 0);
      _close(async, a.app);
    });
  });

  test('every device retired: no hosts, not the baseline as Unknown', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall')],
        baselines: [baseline('fall', hosts: 2)],
      );
      _poll(async, a.app);
      expect(_only(a.app).hosts, 2);
      for (final d in a.app.status.devices.toList()) {
        if (d.identities.any((i) => i.sourceId == 'ping')) {
          a.app.status.setRetired(d.id, true);
        }
      }
      async.flushMicrotasks();
      final check = _only(a.app);
      expect(check.status, SourceStatus.ok);
      // The source has reported; the commander retired what it sent.
      expect(check.hosts, 0);
      expect(check.unknown, 0);
      expect(check.notAnswering, 0);
      _close(async, a.app);
    });
  });

  test('a failing ping source makes its hosts Unknown, never Offline', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall')],
        baselines: [baseline('fall')],
      );
      a.pinger.silent.add('10.20.0.10');
      _poll(async, a.app);
      expect(_only(a.app).notAnswering, 1);

      a.pinger.fail = NetscanException('ICMP is not available.');
      _poll(async, a.app);
      final check = _only(a.app);
      expect(check.status, SourceStatus.unreachable);
      expect(check.hosts, 4);
      expect(check.notAnswering, 0, reason: 'the last reading is stale');
      expect(check.unknown, 4);
      _close(async, a.app);
    });
  });

  test("when this PC's own network is down every host is Unknown", () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall')],
        baselines: [baseline('fall')],
      );
      a.pinger.silent.addAll(['10.20.0.10', gateway]);
      _poll(async, a.app);
      final check = _only(a.app);
      expect(check.status, SourceStatus.degraded);
      expect(check.notAnswering, 0);
      expect(check.unknown, 4);
      _close(async, a.app);
    });
  });

  test('a ping source whose baseline is gone has no baseline', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'gone')],
        baselines: [baseline('fall')],
      );
      final check = _only(a.app);
      expect(check.baselineLabel, isNull);
      expect(check.status, SourceStatus.misconfigured);
      expect(check.hosts, 0);
      _close(async, a.app);
    });
  });

  test('a ping source naming no baseline watches the first one', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping')],
        baselines: [baseline('fall', hosts: 2), baseline('spring')],
      );
      final check = _only(a.app);
      expect(check.baselineLabel, 'fall', reason: 'the ID when unlabelled');
      expect(check.hosts, 2);
      _close(async, a.app);
    });
  });

  test('before the first ping, hosts come from the baseline as Unknown', () {
    fakeAsync((async) {
      final a = _open(
        async,
        sources: [ping('ping', baselineId: 'fall')],
        baselines: [baseline('fall')],
      );
      a.app.status.pauseMonitoring();
      // A configured source that has not reported yet.
      a.pinger.fail = NetscanException('ICMP is not available.');
      final config = a.app.config.current;
      a.app.config.save(
        config.copyWith(
          sources: [
            ...config.sources,
            ping('ping-2', baselineId: 'fall', label: 'Ping 2'),
          ],
        ),
      );
      async.flushMicrotasks();
      final second = a.app.status.pingBaselineChecks.firstWhere(
        (c) => c.sourceId == 'ping-2',
      );
      expect(second.status, SourceStatus.neverRun);
      expect(second.hosts, 4);
      expect(second.unknown, 4);
      expect(second.notAnswering, 0);
      _close(async, a.app);
    });
  });
}
