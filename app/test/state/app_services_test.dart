import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/desktop/desktop_integration.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/ui/shell/shell_models.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

typedef _App = ({
  AppServices app,
  FakeDeviceSource gve,
  MemoryLocalStore store,
  HeadlessDesktopIntegration desktop,
});

_App _open(
  FakeAsync async, {
  List<SourceConfig>? sources,
  List<Incident> incidents = const [],
}) {
  final clock = async.getClock(start);
  final gve = FakeDeviceSource('gve', clock: clock.now);
  for (var n = 101; n <= 106; n++) {
    gve.devices['g$n'] = 'SCI $n';
  }
  final store = MemoryLocalStore();
  store.saveConfig(testCampus(sources: sources ?? [gveConfig()]));
  for (final i in incidents) {
    store.saveIncident(i);
  }
  final desktop = HeadlessDesktopIntegration();
  late AppServices app;
  AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: fakeRegistry(devices: {'gve': gve}),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    desktop: desktop,
    clock: clock,
  ).then((a) => app = a);
  async.flushMicrotasks();
  app.start();
  async.flushMicrotasks();
  return (app: app, gve: gve, store: store, desktop: desktop);
}

void _close(FakeAsync async, AppServices app) {
  app.dispose();
  async.flushMicrotasks();
}

String _deviceOf(AppServices app, String nativeId) => app.status.devices
    .firstWhere((d) => d.identities.any((i) => i.nativeId == nativeId))
    .id;

void main() {
  test('the status board shows devices, counts and freshness', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      expect(status.freshness, FreshnessState.live);
      expect(status.lastUpdated, start);
      expect(status.activeDevices, hasLength(6));
      expect(status.countsFor('sci').online, 6);
      expect(status.countsFor('lib').total, 0);

      a.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 2));
      expect(status.freshness, FreshnessState.reconnecting);
      expect(status.statuses.values.map((s) => s.state).toSet(), {
        DeviceState.unknown,
      }, reason: 'a source that is down gives Unknown, never Offline');
      _close(async, a.app);
    });
  });

  test('without device sources the board reads not configured', () {
    fakeAsync((async) {
      final a = _open(async, sources: const []);
      expect(a.app.status.freshness, FreshnessState.notConfigured);
      _close(async, a.app);
    });
  });

  test('pausing updates freezes the board while polling continues', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      final g101 = _deviceOf(a.app, 'g101');
      var notified = 0;
      status.addListener(() => notified++);

      status.pause();
      expect(status.paused, isTrue);
      expect(status.freshness, FreshnessState.paused);
      a.gve.states['g101'] = ObservedState.offline;
      notified = 0;
      async.elapse(const Duration(minutes: 2));
      expect(a.gve.polls, 2, reason: 'polling carries on');
      expect(status.stateOf(g101), DeviceState.online, reason: 'frozen');
      expect(status.hasPendingUpdate, isTrue);
      expect(notified, 0, reason: 'nothing on screen changes while paused');
      expect(a.app.monitor.latest!.statuses[g101]!.state, DeviceState.offline);

      status.resume();
      expect(status.paused, isFalse);
      expect(status.stateOf(g101), DeviceState.offline);
      expect(status.hasPendingUpdate, isFalse);
      _close(async, a.app);
    });
  });

  test('the tray pauses monitoring and declares incidents', () {
    fakeAsync((async) {
      final a = _open(async);
      a.desktop.pick(TrayCommand.togglePause);
      async.flushMicrotasks();
      expect(a.app.monitor.monitoringPaused, isTrue);
      expect(a.desktop.paused, isTrue);
      expect(a.app.status.freshness, FreshnessState.paused);
      async.elapse(const Duration(minutes: 10));
      expect(a.gve.polls, 1, reason: 'no polls while monitoring is paused');

      a.desktop.pick(TrayCommand.togglePause);
      async.flushMicrotasks();
      expect(a.app.monitor.monitoringPaused, isFalse);
      expect(a.desktop.paused, isFalse);
      expect(a.gve.polls, 2, reason: 'resuming polls at once');

      a.desktop.pick(TrayCommand.declareIncident);
      async.flushMicrotasks();
      expect(a.app.incident.hasOpenIncident, isTrue);
      expect(a.app.status.openIncident, isNotNull);
      expect(a.app.status.openIncident!.state, IncidentState.active);

      a.desktop.pick(TrayCommand.quit);
      async.elapse(const Duration(seconds: 1));
      expect(a.desktop.quitCalled, isTrue);
      expect(a.store.isClosed, isTrue);
      _close(async, a.app);
    });
  });

  test('after delete all, the tray still opens the window and quits', () {
    fakeAsync((async) {
      final a = _open(async);
      unawaited(a.app.deleteAllLocalData());
      async.elapse(const Duration(seconds: 1));
      expect(a.app.isShutDown, isTrue);

      a.desktop.pick(TrayCommand.declareIncident);
      async.flushMicrotasks();
      expect(a.app.incident.hasOpenIncident, isFalse);

      a.desktop.pick(TrayCommand.quit);
      async.flushMicrotasks();
      expect(a.desktop.quitCalled, isTrue);
      _close(async, a.app);
    });
  });

  test('failing sources and suggestions raise neutral notifications', () {
    fakeAsync((async) {
      final a = _open(async);
      a.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 7));
      expect(
        a.desktop.notices.map((n) => n.title),
        contains('Data source not answering'),
      );
      expect(a.app.incident.suggestion, isNull, reason: 'no incident');

      a.gve.fail = null;
      async.elapse(const Duration(minutes: 5));
      expect(
        a.desktop.notices.map((n) => n.title),
        contains('Data source answering again'),
      );

      for (final id in a.gve.devices.keys) {
        a.gve.states[id] = ObservedState.offline;
      }
      async.elapse(const Duration(minutes: 4));
      expect(a.app.incident.suggestion, isNotNull);
      final notice = a.desktop.notices.last;
      expect(notice.title, 'Possible AV incident');
      expect(
        notice.body,
        '6 devices offline in 1 building. Open AV Disaster Response to '
        'review.',
      );
      _close(async, a.app);
    });
  });

  test('turning notifications off silences them', () {
    fakeAsync((async) {
      final a = _open(async);
      a.app.desktopState.setNotificationsEnabled(false);
      async.flushMicrotasks();
      a.gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 7));
      expect(a.desktop.notices, isEmpty);
      _close(async, a.app);
    });
  });

  test('desktop options are saved and launch at login starts off', () {
    fakeAsync((async) {
      final a = _open(async);
      final desktop = a.app.desktopState;
      expect(desktop.closeToTray, isTrue);
      expect(desktop.launchAtLogin, isFalse);
      desktop.setCloseToTray(false);
      async.flushMicrotasks();
      expect(a.desktop.closeToTray, isFalse);
      Map<String, Object?>? saved;
      a.store.loadPreferences('desktop').then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved!['closeToTray'], isFalse);
      _close(async, a.app);
    });
  });

  test('review decisions move a device and dismissals are kept', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      final device = status.deviceById(_deviceOf(a.app, 'g101'))!;
      expect(device.roomId, 'sci-101');

      status.assignRoom(device, buildingId: 'lib', roomId: 'lib-104');
      async.flushMicrotasks();
      final moved = status.deviceById(device.id)!;
      expect(moved.roomId, 'lib-104');
      expect(moved.buildingId, 'lib');
      expect(moved.manualRoomAssignment, isTrue);

      status.clearRoomAssignment(moved);
      async.flushMicrotasks();
      expect(status.deviceById(device.id)!.roomId, 'sci-101');

      status.dismissReview('some-review-id');
      async.flushMicrotasks();
      Map<String, Object?>? saved;
      a.store.loadPreferences('review').then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved!['dismissed'], ['some-review-id']);
      _close(async, a.app);
    });
  });

  test('display preferences go to the local store', () {
    fakeAsync((async) {
      final a = _open(async);
      a.app.uiPrefsStore.save({'theme': 'dark'});
      async.flushMicrotasks();
      Map<String, Object?>? saved;
      a.app.uiPrefsStore.load().then((v) => saved = v);
      async.flushMicrotasks();
      expect(saved, {'theme': 'dark'});
      _close(async, a.app);
    });
  });

  test('pausing updates freezes the room priorities too', () {
    fakeAsync((async) {
      final a = _open(async);
      final schedule = a.app.scheduleState;
      final shown = schedule.computedAt;
      expect(shown, isNotNull);
      a.app.status.pause();
      expect(schedule.updatesPaused, isTrue);
      async.elapse(const Duration(minutes: 3)); // the service recomputes
      expect(a.app.schedule.latest!.at.isAfter(shown!), isTrue);
      expect(schedule.computedAt, shown, reason: 'frozen while paused');
      a.app.status.resume();
      expect(schedule.updatesPaused, isFalse);
      expect(schedule.computedAt, a.app.schedule.latest!.at);
      _close(async, a.app);
    });
  });

  test('pausing monitoring from the status bar relabels the tray menu', () {
    fakeAsync((async) {
      final a = _open(async);
      a.app.status.pauseMonitoring();
      async.flushMicrotasks();
      expect(a.desktop.paused, isTrue);
      a.app.status.resumeMonitoring();
      async.flushMicrotasks();
      expect(a.desktop.paused, isFalse);
      _close(async, a.app);
    });
  });

  test('incidents the periodic prune removes leave the history', () {
    fakeAsync((async) {
      // Kept at start-up (730 days by default), past retention two hours
      // later, so the six-hourly prune removes it.
      final closedAt = start
          .subtract(const Duration(days: 730))
          .add(const Duration(hours: 2));
      final expiring = IncidentActions.moveTo(
        IncidentActions.declare(
          id: 'expiring',
          now: closedAt.subtract(const Duration(hours: 1)),
          offlineDeviceIds: const {},
        ),
        IncidentState.closed,
        now: closedAt,
      );
      final a = _open(async, incidents: [expiring]);
      expect(a.app.incident.history.map((i) => i.id), ['expiring']);

      async.elapse(AppServices.pruneInterval);
      expect(a.app.incident.history, isEmpty);
      expect(a.app.incidents.latest.history, isEmpty);
      _close(async, a.app);
    });
  });

  test('a notification Windows refuses does not break monitoring', () {
    fakeAsync((async) {
      final clock = async.getClock(start);
      final gve = FakeDeviceSource('gve', clock: clock.now)
        ..devices['g101'] = 'SCI 101';
      final store = MemoryLocalStore();
      store.saveConfig(testCampus(sources: [gveConfig()]));
      final desktop = _RefusingDesktop();
      late AppServices app;
      AppServices.forTesting(
        store: store,
        secrets: MemorySecretStore(),
        registry: fakeRegistry(devices: {'gve': gve}),
        ouiDirectory: Directory(
          '${Directory.systemTemp.path}/adr-test-no-oui-directory',
        ),
        desktop: desktop,
        clock: clock,
      ).then((x) => app = x);
      async.flushMicrotasks();
      app.start();
      async.flushMicrotasks();
      gve.fail = SourceUnreachableException('Could not connect.');
      async.elapse(const Duration(minutes: 5)); // two failures: an alert
      expect(desktop.attempts, greaterThan(0));
      gve.fail = null;
      async.elapse(const Duration(minutes: 5));
      expect(app.monitor.latest!.health['gve']!.status, SourceStatus.ok);
      _close(async, app);
    });
  });
}

final class _RefusingDesktop extends HeadlessDesktopIntegration {
  int attempts = 0;

  @override
  Future<void> notify(DesktopNotice notice) async {
    attempts++;
    throw StateError('toast refused');
  }
}
