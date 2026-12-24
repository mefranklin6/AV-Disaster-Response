import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

final DateTime start = DateTime(2026, 12, 23, 10);

/// A [MemoryLocalStore] that runs [onSaveStatuses] while an update is
/// saving, as a click that lands while the disk write is in progress.
final class HookStore implements LocalStore {
  final MemoryLocalStore inner = MemoryLocalStore();
  void Function()? onSaveStatuses;

  @override
  Future<void> saveStatuses({
    Iterable<FusedStatus> upsert = const [],
    Iterable<String> delete = const [],
  }) async {
    final hook = onSaveStatuses;
    onSaveStatuses = null;
    hook?.call();
    await inner.saveStatuses(upsert: upsert, delete: delete);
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
  Future<void> saveDecisions(ReviewDecisions decisions) =>
      inner.saveDecisions(decisions);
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
  Future<void> savePreferences(String key, Map<String, Object?> values) =>
      inner.savePreferences(key, values);
  @override
  Future<PruneReport> prune(RetentionSettings retention, DateTime now) =>
      inner.prune(retention, now);
  @override
  Future<void> close() => inner.close();
}

void main() {
  ({MonitorService monitor, HookStore store}) open(FakeAsync async) {
    final clock = async.getClock(start);
    final gve = FakeDeviceSource('gve', clock: clock.now);
    for (var n = 101; n <= 104; n++) {
      gve.devices['g$n'] = 'SCI $n';
    }
    final store = HookStore();
    final config = ConfigService(store);
    config.save(testCampus(sources: [gveConfig()]), force: true);
    async.flushMicrotasks();
    final monitor = MonitorService(
      store: store,
      registry: fakeRegistry(devices: {'gve': gve}),
      config: config,
      clock: clock,
    );
    monitor.start();
    async.flushMicrotasks();
    return (monitor: monitor, store: store);
  }

  Device deviceIn(MonitorService monitor, String id) =>
      monitor.latest!.devices.singleWhere((d) => d.id == id);

  test('a flag set while an update is saving is kept and saved', () {
    fakeAsync((async) {
      final m = open(async);
      final id = m.monitor.latest!.devices.first.id;

      // The next update is part-way through saving when the flag is set.
      m.store.onSaveStatuses = () {
        unawaited(m.monitor.setDeviceFlags(id, critical: true));
      };
      async.elapse(const Duration(seconds: 30)); // freshness update
      expect(m.store.onSaveStatuses, isNull, reason: 'the hook ran');
      expect(deviceIn(m.monitor, id).critical, isTrue);

      // Later updates keep it, and it is in the store.
      async.elapse(const Duration(minutes: 3));
      expect(deviceIn(m.monitor, id).critical, isTrue);
      List<Device>? saved;
      m.store.loadDevices().then((d) => saved = d);
      async.flushMicrotasks();
      expect(saved!.singleWhere((d) => d.id == id).critical, isTrue);

      m.monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('a rename made while an update is saving is kept', () {
    fakeAsync((async) {
      final m = open(async);
      final id = m.monitor.latest!.devices.first.id;

      m.store.onSaveStatuses = () {
        unawaited(m.monitor.renameDevice(id, '  Lectern panel  '));
      };
      async.elapse(const Duration(seconds: 30));
      expect(deviceIn(m.monitor, id).displayName, 'Lectern panel');
      async.elapse(const Duration(minutes: 3));
      expect(deviceIn(m.monitor, id).displayName, 'Lectern panel');

      m.monitor.dispose();
      async.flushMicrotasks();
    });
  });

  test('an edit of an unknown device, or after dispose, does nothing', () {
    fakeAsync((async) {
      final m = open(async);
      var done = false;
      m.monitor
          .setDeviceFlags('no-such-device', retired: true)
          .then((_) => done = true);
      async.flushMicrotasks();
      expect(done, isTrue);

      m.monitor.dispose();
      async.flushMicrotasks();
      done = false;
      m.monitor
          .renameDevice(m.monitor.latest!.devices.first.id, 'Late')
          .then((_) => done = true);
      async.flushMicrotasks();
      expect(done, isTrue);
    });
  });
}
