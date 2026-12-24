import 'dart:convert';

import 'package:adr_core/adr_core.dart';

import 'local_store.dart';

/// A [LocalStore] in memory: for service tests and demo mode, where
/// nothing may touch the real encrypted database.
///
/// Records are kept as JSON and decoded on load, so a round trip through
/// this store exercises the same codecs as the database.
final class MemoryLocalStore implements LocalStore {
  /// Creates an empty store.
  MemoryLocalStore();

  Map<String, Object?>? _config;
  final Map<String, Map<String, Object?>> _devices = {};
  final Map<String, Map<String, Object?>> _observations = {};
  final Map<String, Map<String, Object?>> _statuses = {};
  final Map<String, Map<String, Object?>> _health = {};
  final Map<String, Map<int, Map<String, Object?>>> _baselines = {};
  final Map<String, Map<String, List<Map<String, Object?>>>> _schedule = {};
  Map<String, Object?>? _decisions;
  final Map<String, Map<String, Object?>> _incidents = {};
  final Map<String, (Map<String, Object?>, Map<String, Object?>?)> _plans = {};
  List<Map<String, Object?>>? _templates;
  final Map<String, String> _preferences = {};
  bool _closed = false;

  /// Whether [close] was called.
  bool get isClosed => _closed;

  @override
  Future<AppConfig?> loadConfig() async =>
      _config == null ? null : AppConfig.fromJson(_config);

  @override
  Future<void> saveConfig(AppConfig config) async => _config = config.toJson();

  @override
  Future<List<Device>> loadDevices() async => [
    for (final json in _devices.values) Device.fromJson(json),
  ];

  @override
  Future<void> saveDevices({
    Iterable<Device> upsert = const [],
    Iterable<String> delete = const [],
  }) async {
    for (final id in delete) {
      _devices.remove(id);
    }
    for (final device in upsert) {
      _devices[device.id] = device.toJson();
    }
  }

  @override
  Future<List<Observation>> loadObservations() async => [
    for (final json in _observations.values) Observation.fromJson(json),
  ];

  @override
  Future<void> saveObservations(Iterable<Observation> observations) async {
    for (final o in observations) {
      final current = _observations[o.key];
      if (current != null &&
          Observation.fromJson(current).observedAt.isAfter(o.observedAt)) {
        continue;
      }
      _observations[o.key] = o.toJson();
    }
  }

  @override
  Future<Map<String, FusedStatus>> loadStatuses() async => {
    for (final MapEntry(:key, :value) in _statuses.entries)
      key: FusedStatus.fromJson(value),
  };

  @override
  Future<void> saveStatuses({
    Iterable<FusedStatus> upsert = const [],
    Iterable<String> delete = const [],
  }) async {
    for (final id in delete) {
      _statuses.remove(id);
    }
    for (final status in upsert) {
      _statuses[status.deviceId] = status.toJson();
    }
  }

  @override
  Future<Map<String, SourceHealth>> loadSourceHealth() async => {
    for (final MapEntry(:key, :value) in _health.entries)
      key: SourceHealth.fromJson(value),
  };

  @override
  Future<void> saveSourceHealth(SourceHealth health) async =>
      _health[health.sourceId] = health.toJson();

  @override
  Future<void> deleteSourceHealth(String sourceId) async =>
      _health.remove(sourceId);

  @override
  Future<List<NetworkBaseline>> loadBaselineVersions(String baselineId) async {
    final versions = _baselines[baselineId] ?? const {};
    return [
      for (final v in versions.keys.toList()..sort())
        NetworkBaseline.fromJson(versions[v]),
    ];
  }

  @override
  Future<void> saveBaselineVersion(NetworkBaseline baseline) async =>
      (_baselines[baseline.id] ??= {})[baseline.version] = baseline.toJson();

  @override
  Future<void> deleteBaseline(String baselineId) async =>
      _baselines.remove(baselineId);

  @override
  Future<List<ScheduleEntry>> loadScheduleEntries(DateTime day) async => [
    for (final list in (_schedule[localDayKey(day)] ?? const {}).values)
      for (final json in list) ScheduleEntry.fromJson(json),
  ];

  @override
  Future<void> replaceScheduleEntries(
    DateTime day,
    String sourceId,
    List<ScheduleEntry> entries,
  ) async {
    (_schedule[localDayKey(day)] ??= {})[sourceId] = [
      for (final e in entries) e.toJson(),
    ];
  }

  @override
  Future<ReviewDecisions> loadDecisions() async {
    final json = _decisions;
    if (json == null) return ReviewDecisions.empty;
    return ReviewDecisions(
      links: [for (final l in json['links']! as List) ManualLink.fromJson(l)],
      splits: [
        for (final s in json['splits']! as List) ManualSplit.fromJson(s),
      ],
      rooms: [
        for (final r in json['rooms']! as List) RoomAssignment.fromJson(r),
      ],
    );
  }

  @override
  Future<void> saveDecisions(ReviewDecisions decisions) async => _decisions = {
    'links': [for (final l in decisions.links) l.toJson()],
    'splits': [for (final s in decisions.splits) s.toJson()],
    'rooms': [for (final r in decisions.rooms) r.toJson()],
  };

  @override
  Future<List<Incident>> loadIncidents() async {
    final list = [for (final json in _incidents.values) Incident.fromJson(json)]
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    return list;
  }

  @override
  Future<void> saveIncident(Incident incident) async =>
      _incidents[incident.id] = incident.toJson();

  @override
  Future<IncidentPlans?> loadPlans(String incidentId) async {
    final pair = _plans[incidentId];
    if (pair == null) return null;
    return IncidentPlans(
      current: Plan.fromJson(pair.$1),
      previous: pair.$2 == null ? null : Plan.fromJson(pair.$2),
    );
  }

  @override
  Future<void> savePlan(String incidentId, Plan plan) async =>
      _plans[incidentId] = (plan.toJson(), _plans[incidentId]?.$1);

  @override
  Future<void> deleteIncident(String incidentId) async {
    _incidents.remove(incidentId);
    _plans.remove(incidentId);
  }

  @override
  Future<List<MessageTemplate>?> loadTemplates() async => _templates == null
      ? null
      : [for (final json in _templates!) MessageTemplate.fromJson(json)];

  @override
  Future<void> saveTemplates(List<MessageTemplate> templates) async =>
      _templates = [for (final t in templates) t.toJson()];

  @override
  Future<Map<String, Object?>?> loadPreferences(String key) async {
    final json = _preferences[key];
    return json == null ? null : _decodeMap(json);
  }

  @override
  Future<void> savePreferences(String key, Map<String, Object?> values) async =>
      _preferences[key] = jsonEncode(values);

  @override
  Future<PruneReport> prune(RetentionSettings retention, DateTime now) async {
    final cut = RetentionCutoffs(retention, now);
    var incidents = 0;
    for (final id in _incidents.keys.toList()) {
      final incident = Incident.fromJson(_incidents[id]);
      final closedAt = incident.closedAt;
      if (!incident.isOpen &&
          closedAt != null &&
          closedAt.isBefore(cut.closedIncidentsBefore)) {
        _incidents.remove(id);
        _plans.remove(id);
        incidents++;
      }
    }
    var observations = 0;
    for (final key in _observations.keys.toList()) {
      final o = Observation.fromJson(_observations[key]);
      if (o.observedAt.isBefore(cut.observationsBefore)) {
        _observations.remove(key);
        observations++;
      }
    }
    var schedule = 0;
    for (final day in _schedule.keys.toList()) {
      if (day.compareTo(cut.scheduleDaysBefore) < 0) {
        for (final list in _schedule[day]!.values) {
          schedule += list.length;
        }
        _schedule.remove(day);
      }
    }
    return PruneReport(
      incidents: incidents,
      observations: observations,
      scheduleEntries: schedule,
    );
  }

  @override
  Future<void> close() async => _closed = true;
}

Map<String, Object?> _decodeMap(String json) =>
    (jsonDecode(json) as Map).cast<String, Object?>();
