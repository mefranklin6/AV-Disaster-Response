import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/change_feed.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

/// Builds a monitor over one fake GVE source inside [async].
({
  MonitorService monitor,
  FakeDeviceSource gve,
  MemoryLocalStore store,
  ConfigService config,
  ChangeFeed feed,
})
setUpMonitor(
  FakeAsync async, {
  int devices = 6,
  ObservedState initial = ObservedState.online,
}) {
  final clock = async.getClock(start);
  final gve = FakeDeviceSource('gve', clock: clock.now);
  for (var n = 101; n < 101 + devices; n++) {
    gve.devices['g$n'] = 'SCI $n';
    gve.states['g$n'] = initial;
  }
  final store = MemoryLocalStore();
  final config = ConfigService(store);
  config.save(testCampus(sources: [gveConfig()]), force: true);
  async.flushMicrotasks();
  final feed = ChangeFeed(clock: clock);
  final monitor = MonitorService(
    store: store,
    registry: fakeRegistry(devices: {'gve': gve}),
    config: config,
    changes: feed,
    clock: clock,
  );
  monitor.start();
  async.flushMicrotasks();
  return (monitor: monitor, gve: gve, store: store, config: config, feed: feed);
}

void dispose(FakeAsync async, MonitorService monitor) {
  monitor.dispose();
  async.flushMicrotasks();
}

/// Starts a second monitor over [store] and [config], as after a restart,
/// with a GVE source reporting six devices in [state].
({MonitorService monitor, FakeDeviceSource gve}) restart(
  FakeAsync async,
  MemoryLocalStore store,
  ConfigService config, {
  ObservedState state = ObservedState.online,
  SourceException? fail,
}) {
  final clock = async.getClock(start);
  final gve = FakeDeviceSource('gve', clock: clock.now)..fail = fail;
  for (var n = 101; n < 107; n++) {
    gve.devices['g$n'] = 'SCI $n';
    gve.states['g$n'] = state;
  }
  final monitor = MonitorService(
    store: store,
    registry: fakeRegistry(devices: {'gve': gve}),
    config: config,
    clock: clock,
  );
  monitor.start();
  async.flushMicrotasks();
  return (monitor: monitor, gve: gve);
}

/// Collects every detection result [monitor] publishes.
List<DetectionResult> detections(MonitorService monitor) {
  final out = <DetectionResult>[];
  monitor.snapshots.listen((s) {
    if (s.detection != null) out.add(s.detection!);
  });
  return out;
}

void main() {
  test('polls on the normal interval, then the incident interval', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      expect(m.gve.polls, 1);
      async.elapse(const Duration(minutes: 1, seconds: 59));
      expect(m.gve.polls, 1);
      async.elapse(const Duration(seconds: 1));
      expect(m.gve.polls, 2);
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 3);

      // GVE's incident interval is 30 seconds.
      m.monitor.incidentMode = true;
      async.elapse(const Duration(seconds: 30));
      expect(m.gve.polls, 4);
      async.elapse(const Duration(seconds: 30));
      expect(m.gve.polls, 5);
      dispose(async, m.monitor);
    });
  });

  test('never overlaps polls of one source, even past the timeout', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      m.gve.holdPolls();
      async.elapse(const Duration(minutes: 2)); // second poll starts, hangs
      expect(m.gve.polls, 2);
      async.elapse(const Duration(minutes: 20));
      expect(m.gve.polls, 2, reason: 'no new poll while one is running');
      expect(m.gve.maxRunning, 1);
      expect(
        m.monitor.latest!.health['gve']!.status,
        SourceStatus.unreachable,
        reason: 'the hung poll timed out',
      );
      // A manual poll joins the running one.
      unawaited(m.monitor.pollNow('gve'));
      async.flushMicrotasks();
      expect(m.gve.polls, 2);

      m.gve.release();
      async.flushMicrotasks();
      expect(m.monitor.latest!.health['gve']!.status, SourceStatus.ok);
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 3);
      expect(m.gve.maxRunning, 1);
      dispose(async, m.monitor);
    });
  });

  test('backs off after failures and recovers', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final alerts = <SourceAlert>[];
      m.monitor.alerts.listen(alerts.add);
      m.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 2)); // fail 1
      expect(m.gve.polls, 2);
      async.elapse(const Duration(minutes: 2)); // fail 2, then waits 4 min
      expect(m.gve.polls, 3);
      expect(alerts.single.failing, isTrue);
      async.elapse(const Duration(minutes: 3, seconds: 59));
      expect(m.gve.polls, 3);
      async.elapse(const Duration(seconds: 1)); // fail 3, then waits 5 (cap)
      expect(m.gve.polls, 4);
      async.elapse(const Duration(minutes: 5));
      expect(m.gve.polls, 5);
      m.gve.fail = null;
      async.elapse(const Duration(minutes: 5));
      expect(m.gve.polls, 6);
      expect(alerts.last.failing, isFalse);
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 7, reason: 'back to the normal interval');
      dispose(async, m.monitor);
    });
  });

  test('pausing monitoring stops polling; resuming polls at once', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      m.monitor.pauseMonitoring();
      async.elapse(const Duration(minutes: 30));
      expect(m.gve.polls, 1);
      expect(m.monitor.latest!.monitoringPaused, isTrue);
      m.monitor.resumeMonitoring();
      async.flushMicrotasks();
      expect(m.gve.polls, 2);
      expect(m.monitor.latest!.monitoringPaused, isFalse);
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 3);
      dispose(async, m.monitor);
    });
  });

  test('devices are merged, matched to rooms and fused', () {
    fakeAsync((async) {
      final m = setUpMonitor(async, devices: 3);
      final snap = m.monitor.latest!;
      expect(snap.devices, hasLength(3));
      expect(
        {for (final d in snap.devices) d.roomId},
        {'sci-101', 'sci-102', 'sci-103'},
      );
      expect(snap.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.online,
      });
      dispose(async, m.monitor);
    });
  });

  test('a source going down gives Unknown, never Offline, and no '
      'incident', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final detections = <DetectionResult>[];
      m.monitor.snapshots.listen((s) {
        if (s.detection != null) detections.add(s.detection!);
      });
      async.elapse(const Duration(minutes: 2));
      m.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 30));

      final snap = m.monitor.latest!;
      expect(snap.devices, hasLength(6), reason: 'devices stay on the board');
      expect(snap.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      });
      expect(detections, isNotEmpty);
      expect(detections.any((d) => d.isNewIncidentSuggested), isFalse);
      expect(detections.last.offlineDeviceIds, isEmpty);
      dispose(async, m.monitor);
    });
  });

  test('devices going offline raise a suggestion and a batched change '
      'summary', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final summaries = <ChangeSummary>[];
      m.feed.summaries.listen(summaries.add);
      final suggestions = <DetectionResult>[];
      m.monitor.snapshots.listen((s) {
        if (s.detection?.isNewIncidentSuggested ?? false) {
          suggestions.add(s.detection!);
        }
      });
      async.elapse(const Duration(minutes: 2));
      for (final id in m.gve.devices.keys) {
        m.gve.states[id] = ObservedState.offline;
      }
      async.elapse(const Duration(minutes: 2)); // first offline poll
      expect(suggestions, isEmpty, reason: 'debounced: two polls needed');
      async.elapse(const Duration(minutes: 2));
      expect(suggestions, hasLength(1));
      expect(suggestions.single.affectedDeviceIds, hasLength(6));
      expect(summaries.single.wentOffline, 6);
      expect(summaries.single.text, '6 devices went offline.');
      dispose(async, m.monitor);
    });
  });

  test('detection runs once a minute, not after every poll, so the '
      'debounce is real time', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final detections = <DetectionResult>[];
      m.monitor.snapshots.listen((s) {
        if (s.detection != null) detections.add(s.detection!);
      });
      for (final id in m.gve.devices.keys) {
        m.gve.states[id] = ObservedState.offline;
      }
      // Many fast polls within a few seconds: no detection runs at all.
      for (var i = 0; i < 5; i++) {
        unawaited(m.monitor.pollNow());
        async.elapse(const Duration(seconds: 2));
      }
      expect(m.gve.polls, 6);
      expect(detections, isEmpty, reason: 'polls do not drive detection');

      async.elapse(const Duration(seconds: 50)); // 1:00, the first round
      expect(detections, hasLength(1));
      expect(detections.single.isNewIncidentSuggested, isFalse);
      async.elapse(const Duration(minutes: 1)); // 2:00, held for 2 rounds
      expect(detections, hasLength(2));
      expect(detections.last.isNewIncidentSuggested, isTrue);
      expect(
        detections.last.evaluatedAt,
        start.add(const Duration(minutes: 2)),
      );

      m.monitor.pauseMonitoring();
      async.elapse(const Duration(minutes: 5));
      expect(detections, hasLength(2), reason: 'no detection while paused');
      dispose(async, m.monitor);
    });
  });

  test('state survives a restart through the store', () {
    fakeAsync((async) {
      final m = setUpMonitor(async, devices: 2);
      final ids = {for (final d in m.monitor.latest!.devices) d.id};
      dispose(async, m.monitor);

      final gve2 = FakeDeviceSource('gve')
        ..fail = SourceUnreachableException('down');
      final again = MonitorService(
        store: m.store,
        registry: fakeRegistry(devices: {'gve': gve2}),
        config: m.config,
        clock: async.getClock(start),
      );
      again.start();
      async.flushMicrotasks();
      expect({for (final d in again.latest!.devices) d.id}, ids);
      expect(again.latest!.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      }, reason: 'the source is down after the restart');
      dispose(async, again);
    });
  });

  test('offline devices turn Unknown, not Offline, when their source then '
      'goes down', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      for (final id in m.gve.devices.keys) {
        m.gve.states[id] = ObservedState.offline;
      }
      async.elapse(const Duration(minutes: 2));
      expect(m.monitor.latest!.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.offline,
      });

      m.gve.fail = SourceAuthException('Sign-in rejected.');
      async.elapse(const Duration(minutes: 2));
      final snap = m.monitor.latest!;
      expect(snap.health['gve']!.status, SourceStatus.authFailed);
      expect(snap.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      }, reason: 'a source that cannot be read says nothing about devices');
      dispose(async, m.monitor);
    });
  });

  test('an adapter that throws before returning counts as a failed poll', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      m.gve.throwSync = StateError('adapter bug');
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 2);
      final health = m.monitor.latest!.health['gve']!;
      expect(health.status, SourceStatus.unreachable);
      expect(health.message, isNot(contains('adapter bug')));
      expect(m.monitor.latest!.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      });

      m.gve.throwSync = null;
      async.elapse(const Duration(minutes: 2));
      expect(m.gve.polls, 3, reason: 'polling carries on');
      expect(m.monitor.latest!.health['gve']!.status, SourceStatus.ok);
      dispose(async, m.monitor);
    });
  });

  group('devices already offline', () {
    test('devices offline from the first poll never suggest an incident', () {
      fakeAsync((async) {
        final m = setUpMonitor(async, initial: ObservedState.offline);
        final seen = detections(m.monitor);
        async.elapse(const Duration(minutes: 15));
        expect(seen, hasLength(15));
        expect(seen.any((d) => d.isNewIncidentSuggested), isFalse);
        expect(seen.any((d) => d.isFiring), isFalse);
        expect(seen.last.offlineDeviceIds, hasLength(6), reason: 'listed');

        // Once they have been seen working, a new failure counts.
        for (final id in m.gve.devices.keys) {
          m.gve.states[id] = ObservedState.online;
        }
        async.elapse(const Duration(minutes: 2));
        for (final id in m.gve.devices.keys) {
          m.gve.states[id] = ObservedState.offline;
        }
        async.elapse(const Duration(minutes: 4));
        expect(seen.where((d) => d.isNewIncidentSuggested), hasLength(1));
        dispose(async, m.monitor);
      });
    });

    test('a quick restart: devices online at shutdown and offline now count '
        'as newly offline', () {
      fakeAsync((async) {
        final m = setUpMonitor(async);
        async.elapse(const Duration(minutes: 2));
        dispose(async, m.monitor);

        async.elapse(const Duration(minutes: 1));
        final again = restart(
          async,
          m.store,
          m.config,
          state: ObservedState.offline,
        );
        final seen = detections(again.monitor);
        async.elapse(const Duration(minutes: 3));
        final suggested = seen.where((d) => d.isNewIncidentSuggested);
        expect(suggested, hasLength(1));
        expect(
          suggested.single.firingRules.map((r) => r.ruleId),
          contains(DetectionRuleIds.newOffline),
        );
        dispose(async, again.monitor);
      });
    });

    test('a quick restart: devices already offline at shutdown do not '
        'suggest again', () {
      fakeAsync((async) {
        final m = setUpMonitor(async);
        async.elapse(const Duration(minutes: 2));
        for (final id in m.gve.devices.keys) {
          m.gve.states[id] = ObservedState.offline;
        }
        final first = detections(m.monitor);
        async.elapse(const Duration(minutes: 4));
        expect(first.where((d) => d.isNewIncidentSuggested), hasLength(1));
        dispose(async, m.monitor);

        async.elapse(const Duration(minutes: 1));
        final again = restart(
          async,
          m.store,
          m.config,
          state: ObservedState.offline,
        );
        final seen = detections(again.monitor);
        async.elapse(const Duration(minutes: 10));
        expect(seen, isNotEmpty);
        expect(seen.any((d) => d.isNewIncidentSuggested), isFalse);
        expect(seen.last.offlineDeviceIds, hasLength(6));
        dispose(async, again.monitor);
      });
    });

    test('after a long gap, devices found offline count as already '
        'offline', () {
      fakeAsync((async) {
        final m = setUpMonitor(async);
        async.elapse(const Duration(minutes: 2));
        dispose(async, m.monitor);

        // Longer than the 10-minute new-offline window: when they went
        // offline is not known.
        async.elapse(const Duration(hours: 3));
        final again = restart(
          async,
          m.store,
          m.config,
          state: ObservedState.offline,
        );
        final seen = detections(again.monitor);
        async.elapse(const Duration(minutes: 10));
        expect(seen.any((d) => d.isNewIncidentSuggested), isFalse);
        dispose(async, again.monitor);
      });
    });

    test('a recent schedule read does not make old device data look '
        'recent', () {
      fakeAsync((async) {
        final m = setUpMonitor(async);
        async.elapse(const Duration(minutes: 2));
        dispose(async, m.monitor);

        async.elapse(const Duration(hours: 3));
        // The schedule service shares the store and read a minute ago.
        final clock = async.getClock(start);
        m.store.saveSourceHealth(
          SourceHealth(
            sourceId: 'astra',
            status: SourceStatus.ok,
            lastAttempt: clock.now().subtract(const Duration(minutes: 1)),
            lastSuccess: clock.now().subtract(const Duration(minutes: 1)),
          ),
        );
        async.flushMicrotasks();
        final again = restart(
          async,
          m.store,
          m.config,
          state: ObservedState.offline,
        );
        final seen = detections(again.monitor);
        async.elapse(const Duration(minutes: 10));
        expect(seen, isNotEmpty);
        expect(seen.any((d) => d.isNewIncidentSuggested), isFalse);
        dispose(async, again.monitor);
      });
    });
  });

  test('a source that is down keeps its devices and their flags, as '
      'Unknown, also after a restart', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final device = m.monitor.latest!.devices.first;
      m.monitor.setDeviceFlags(device.id, critical: true);
      async.flushMicrotasks();

      m.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 10));
      var snap = m.monitor.latest!;
      expect(snap.devices, hasLength(6));
      expect(
        snap.devices.firstWhere((d) => d.id == device.id).critical,
        isTrue,
      );
      expect(snap.statuses[device.id]!.state, DeviceState.unknown);
      dispose(async, m.monitor);

      final again = restart(
        async,
        m.store,
        m.config,
        fail: SourceUnreachableException('Could not connect.'),
      );
      async.elapse(const Duration(minutes: 5));
      snap = again.monitor.latest!;
      expect(snap.devices, hasLength(6));
      expect(
        snap.devices.firstWhere((d) => d.id == device.id).critical,
        isTrue,
      );
      expect(snap.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      });
      dispose(async, again.monitor);
    });
  });

  test('links and splits are saved and applied, also after a restart', () {
    fakeAsync((async) {
      final m = setUpMonitor(async);
      final ids = m.monitor.identities.map((i) => i.key).toList()..sort();
      m.monitor.setDecisions(
        ReviewDecisions(
          links: [
            ManualLink([ids[0], ids[1]]),
          ],
          splits: [
            ManualSplit([ids[2], ids[3]]),
          ],
        ),
      );
      async.flushMicrotasks();
      expect(m.monitor.latest!.devices, hasLength(5), reason: 'two linked');

      ReviewDecisions? saved;
      m.store.loadDecisions().then((d) => saved = d);
      async.flushMicrotasks();
      expect(saved!.links.single.identityKeys, {ids[0], ids[1]});
      expect(saved!.splits.single.identityKeys, {ids[2], ids[3]});
      dispose(async, m.monitor);

      final again = restart(async, m.store, m.config);
      expect(again.monitor.decisions.links, hasLength(1));
      expect(again.monitor.latest!.devices, hasLength(5));
      final linked = again.monitor.latest!.devices.singleWhere(
        (d) => d.identities.length == 2,
      );
      expect({for (final i in linked.identities) i.key}, {ids[0], ids[1]});
      dispose(async, again.monitor);
    });
  });
}
