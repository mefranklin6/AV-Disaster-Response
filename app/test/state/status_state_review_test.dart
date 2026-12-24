// Batched review decisions: many links, splits, room placements or
// dismissals in one save and one re-merge.

import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

/// A [MemoryLocalStore] that counts decision and preference saves.
final class CountingStore implements LocalStore {
  final MemoryLocalStore inner = MemoryLocalStore();
  int decisionSaves = 0;
  final Map<String, int> preferenceSaves = {};

  @override
  Future<void> saveDecisions(ReviewDecisions decisions) {
    decisionSaves++;
    return inner.saveDecisions(decisions);
  }

  @override
  Future<void> savePreferences(String key, Map<String, Object?> values) {
    preferenceSaves[key] = (preferenceSaves[key] ?? 0) + 1;
    return inner.savePreferences(key, values);
  }

  @override
  Future<AppConfig?> loadConfig() => inner.loadConfig();
  @override
  Future<void> saveConfig(AppConfig config) => inner.saveConfig(config);
  @override
  Future<List<Device>> loadDevices() => inner.loadDevices();
  @override
  Future<void> saveDevices({
    Iterable<Device> upsert = const [],
    Iterable<String> delete = const [],
  }) => inner.saveDevices(upsert: upsert, delete: delete);
  @override
  Future<List<Observation>> loadObservations() => inner.loadObservations();
  @override
  Future<void> saveObservations(Iterable<Observation> observations) =>
      inner.saveObservations(observations);
  @override
  Future<Map<String, FusedStatus>> loadStatuses() => inner.loadStatuses();
  @override
  Future<void> saveStatuses({
    Iterable<FusedStatus> upsert = const [],
    Iterable<String> delete = const [],
  }) => inner.saveStatuses(upsert: upsert, delete: delete);
  @override
  Future<Map<String, SourceHealth>> loadSourceHealth() =>
      inner.loadSourceHealth();
  @override
  Future<void> saveSourceHealth(SourceHealth health) =>
      inner.saveSourceHealth(health);
  @override
  Future<void> deleteSourceHealth(String sourceId) =>
      inner.deleteSourceHealth(sourceId);
  @override
  Future<List<NetworkBaseline>> loadBaselineVersions(String baselineId) =>
      inner.loadBaselineVersions(baselineId);
  @override
  Future<void> saveBaselineVersion(NetworkBaseline baseline) =>
      inner.saveBaselineVersion(baseline);
  @override
  Future<void> deleteBaseline(String baselineId) =>
      inner.deleteBaseline(baselineId);
  @override
  Future<List<ScheduleEntry>> loadScheduleEntries(DateTime day) =>
      inner.loadScheduleEntries(day);
  @override
  Future<void> replaceScheduleEntries(
    DateTime day,
    String sourceId,
    List<ScheduleEntry> entries,
  ) => inner.replaceScheduleEntries(day, sourceId, entries);
  @override
  Future<ReviewDecisions> loadDecisions() => inner.loadDecisions();
  @override
  Future<List<Incident>> loadIncidents() => inner.loadIncidents();
  @override
  Future<void> saveIncident(Incident incident) => inner.saveIncident(incident);
  @override
  Future<IncidentPlans?> loadPlans(String incidentId) =>
      inner.loadPlans(incidentId);
  @override
  Future<void> savePlan(String incidentId, Plan plan) =>
      inner.savePlan(incidentId, plan);
  @override
  Future<void> deleteIncident(String incidentId) =>
      inner.deleteIncident(incidentId);
  @override
  Future<List<MessageTemplate>?> loadTemplates() => inner.loadTemplates();
  @override
  Future<void> saveTemplates(List<MessageTemplate> templates) =>
      inner.saveTemplates(templates);
  @override
  Future<Map<String, Object?>?> loadPreferences(String key) =>
      inner.loadPreferences(key);
  @override
  Future<PruneReport> prune(RetentionSettings retention, DateTime now) =>
      inner.prune(retention, now);
  @override
  Future<void> close() => inner.close();
}

typedef _App = ({AppServices app, CountingStore store});

_App _open(FakeAsync async) {
  final clock = async.getClock(start);
  final gve = FakeDeviceSource('gve', clock: clock.now);
  for (var n = 101; n <= 106; n++) {
    gve.devices['g$n'] = 'SCI $n';
  }
  final store = CountingStore();
  store.saveConfig(testCampus(sources: [gveConfig()]));
  late AppServices app;
  AppServices.forTesting(
    store: store,
    secrets: MemorySecretStore(),
    registry: fakeRegistry(devices: {'gve': gve}),
    ouiDirectory: Directory(
      '${Directory.systemTemp.path}/adr-test-no-oui-directory',
    ),
    clock: clock,
  ).then((a) => app = a);
  async.flushMicrotasks();
  app.start();
  async.flushMicrotasks();
  return (app: app, store: store);
}

void _close(FakeAsync async, AppServices app) {
  app.dispose();
  async.flushMicrotasks();
}

/// The identity key of the GVE device with [nativeId].
String _key(AppServices app, String nativeId) => app.status.devices
    .expand((d) => d.identities)
    .firstWhere((i) => i.nativeId == nativeId)
    .key;

Device _device(AppServices app, String nativeId) => app.status.devices
    .firstWhere((d) => d.identities.any((i) => i.nativeId == nativeId));

/// Counts the merges [MonitorService] publishes while [body] runs.
int _merges(FakeAsync async, MonitorService monitor, void Function() body) {
  var n = 0;
  final sub = monitor.snapshots.listen((_) => n++);
  body();
  async.flushMicrotasks();
  sub.cancel();
  async.flushMicrotasks();
  return n;
}

void main() {
  test('linking many sets is one save and one merge', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      expect(status.activeDevices, hasLength(6));
      final pairs = [
        [_key(a.app, 'g101'), _key(a.app, 'g102')],
        [_key(a.app, 'g103'), _key(a.app, 'g104')],
        [_key(a.app, 'g105'), _key(a.app, 'g106')],
      ];
      final saves = a.store.decisionSaves;
      final merges = _merges(async, a.app.monitor, () {
        status.applyReviewDecisions(links: pairs);
      });
      expect(a.store.decisionSaves - saves, 1);
      expect(merges, 1);
      expect(status.activeDevices, hasLength(3));
      expect(a.app.monitor.decisions.links, hasLength(3));
      _close(async, a.app);
    });
  });

  test('links, splits and rooms together are one save and one merge', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      // An earlier link of the same identities is replaced by the split.
      status.linkIdentities([_key(a.app, 'g103'), _key(a.app, 'g104')]);
      async.flushMicrotasks();
      expect(status.activeDevices, hasLength(5));

      final saves = a.store.decisionSaves;
      final merges = _merges(async, a.app.monitor, () {
        status.applyReviewDecisions(
          links: [
            [_key(a.app, 'g101'), _key(a.app, 'g102')],
          ],
          splits: [
            [_key(a.app, 'g103'), _key(a.app, 'g104')],
          ],
          rooms: [
            (device: _device(a.app, 'g105'), buildingId: 'lib', roomId: null),
            // The last placement of a device wins.
            (device: _device(a.app, 'g106'), buildingId: 'lib', roomId: null),
            (device: _device(a.app, 'g106'), buildingId: 'sci', roomId: null),
          ],
        );
      });
      expect(a.store.decisionSaves - saves, 1);
      expect(merges, 1);
      final d = a.app.monitor.decisions;
      expect(d.links, hasLength(1));
      expect(d.splits, hasLength(1));
      expect(d.rooms, hasLength(2));
      expect(_device(a.app, 'g105').buildingId, 'lib');
      expect(_device(a.app, 'g106').buildingId, 'sci');
      expect(status.activeDevices, hasLength(5));
      _close(async, a.app);
    });
  });

  test('nothing to decide saves nothing', () {
    fakeAsync((async) {
      final a = _open(async);
      final saves = a.store.decisionSaves;
      final merges = _merges(async, a.app.monitor, () {
        a.app.status.applyReviewDecisions();
      });
      expect(a.store.decisionSaves, saves);
      expect(merges, 0);
      _close(async, a.app);
    });
  });

  test('dismissing many items is one save and one change', () {
    fakeAsync((async) {
      final a = _open(async);
      final status = a.app.status;
      var changes = 0;
      status.addListener(() => changes++);
      status.dismissReviews(['dedupe:a', 'dedupe:b', 'dedupe:c']);
      async.flushMicrotasks();
      expect(a.store.preferenceSaves['review'], 1);
      expect(changes, 1);

      // Already hidden: no save, no change.
      status.dismissReviews(['dedupe:a', 'dedupe:b']);
      async.flushMicrotasks();
      expect(a.store.preferenceSaves['review'], 1);
      expect(changes, 1);

      // The single call shares the same path.
      status.dismissReview('dedupe:d');
      async.flushMicrotasks();
      expect(a.store.preferenceSaves['review'], 2);
      _close(async, a.app);
    });
  });

  test('dismissed IDs are saved, sorted, for the next start', () {
    fakeAsync((async) {
      final a = _open(async);
      a.app.status.dismissReviews(['dedupe:a', 'match:x']);
      async.flushMicrotasks();
      final saved = a.store.inner.loadPreferences('review');
      Map<String, Object?>? prefs;
      saved.then((p) => prefs = p);
      async.flushMicrotasks();
      expect(prefs?['dismissed'], ['dedupe:a', 'match:x']);
      _close(async, a.app);
    });
  });
}
