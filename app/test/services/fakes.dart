import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/source_registry.dart';

/// A [DeviceSource] driven by the test.
///
/// Each poll calls [onPoll]; by default it answers with [devices], each
/// reported in its [states] entry (online when missing). Set [fail] to make
/// polls throw. Set [hold] to keep polls running until [release].
final class FakeDeviceSource implements DeviceSource {
  FakeDeviceSource(this.id, {this.kind = SourceKind.gve, this.clock});

  @override
  final String id;

  @override
  final SourceKind kind;

  /// Supplies "now" for snapshots; defaults to the zone's clock.
  final DateTime Function()? clock;

  /// Native IDs and room hints of the devices reported.
  final Map<String, String> devices = {};

  /// Reported state per native ID.
  final Map<String, ObservedState> states = {};

  /// When set, polls throw it.
  SourceException? fail;

  /// When set, polls wait for [release].
  Completer<void>? hold;

  /// When set, [poll] throws it before returning a future, as a buggy
  /// adapter might.
  Object? throwSync;

  int polls = 0;
  int running = 0;
  int maxRunning = 0;
  bool closed = false;
  StreamController<SourceSnapshot>? watchController;

  /// Makes polls wait until [release] is called.
  void holdPolls() => hold = Completer<void>();

  /// Lets held polls finish.
  void release() {
    hold?.complete();
    hold = null;
  }

  DateTime _now() => clock?.call() ?? DateTime.now();

  SourceSnapshot snapshot() {
    final now = _now();
    return SourceSnapshot(
      sourceId: id,
      fetchedAt: now,
      identities: [
        for (final MapEntry(key: nativeId, value: hint) in devices.entries)
          DeviceIdentity(
            sourceId: id,
            kind: kind,
            nativeId: nativeId,
            name: '$hint $nativeId',
            roomHint: hint,
            deviceType: 'Projector',
          ),
      ],
      observations: [
        for (final nativeId in devices.keys)
          Observation(
            sourceId: id,
            nativeId: nativeId,
            state: states[nativeId] ?? ObservedState.online,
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
  Future<SourceSnapshot> poll() {
    final sync = throwSync;
    if (sync != null) {
      polls++;
      throw sync;
    }
    return _poll();
  }

  Future<SourceSnapshot> _poll() async {
    polls++;
    running++;
    if (running > maxRunning) maxRunning = running;
    try {
      final h = hold;
      if (h != null) await h.future;
      final f = fail;
      if (f != null) throw f;
      return snapshot();
    } finally {
      running--;
    }
  }

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Stream<SourceSnapshot>? watch() => watchController?.stream;

  @override
  Future<void> close() async => closed = true;
}

/// A [ScheduleSource] answering with fixed entries per local day.
final class FakeScheduleSource implements ScheduleSource {
  FakeScheduleSource(this.id);

  @override
  final String id;

  /// Entries by local day key (`yyyy-MM-dd`).
  final Map<String, List<ScheduleEntry>> byDay = {};
  final List<DateTime> requests = [];
  SourceException? fail;

  /// When set, reads wait until it completes.
  Completer<void>? hold;

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) async {
    requests.add(day);
    final h = hold;
    if (h != null) await h.future;
    final f = fail;
    if (f != null) throw f;
    final key =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    return byDay[key] ?? const [];
  }

  @override
  Future<SourceHealth> testConnection() async =>
      SourceHealth(sourceId: id, status: SourceStatus.ok);

  @override
  Future<void> close() async {}
}

/// A small fictional campus: two buildings with rooms 101 to 106.
AppConfig testCampus({
  List<SourceConfig> sources = const [],
  AppSettings settings = const AppSettings(),
}) => AppConfig(
  campus: Campus(
    name: 'Tallowmere University',
    center: const GeoPoint(45.0, -120.0),
    shopLocations: const [
      NamedPlace(id: 'shop', label: 'AV shop', point: GeoPoint(45.0, -120.0)),
    ],
  ),
  buildings: [
    Building(
      id: 'sci',
      name: 'Science Hall',
      acronym: 'SCI',
      entrance: const GeoPoint(45.001, -120.0),
    ),
    Building(
      id: 'lib',
      name: 'Library',
      acronym: 'LIB',
      entrance: const GeoPoint(45.0, -120.002),
    ),
  ],
  rooms: [
    for (final b in ['sci', 'lib'])
      for (var n = 101; n <= 106; n++)
        Room(id: '$b-$n', buildingId: b, number: '$n'),
  ],
  sources: sources,
  settings: settings,
);

/// A GVE-kind source config.
SourceConfig gveConfig([String id = 'gve']) => SourceConfig(
  id: id,
  kind: SourceKind.gve,
  label: 'GVE (test)',
  baseUrl: Uri.parse('https://gve.example.edu'),
  secretRef: SecretKeys.source(id),
);

/// A registry that hands out the given fakes by source ID.
SourceRegistry fakeRegistry({
  Map<String, FakeDeviceSource> devices = const {},
  Map<String, FakeScheduleSource> schedules = const {},
}) => SourceRegistry(
  secrets: MemorySecretStore(),
  deviceFactories: {
    for (final kind in [
      SourceKind.gve,
      SourceKind.avsm,
      SourceKind.netdisco,
      SourceKind.ping,
    ])
      kind: (config, _) => devices[config.id]!,
  },
  scheduleFactories: {
    for (final kind in [SourceKind.astra, SourceKind.scheduleFile])
      kind: (config, _) => schedules[config.id]!,
  },
);

/// A config service over a fresh memory store.
Future<(MemoryLocalStore, ConfigService)> configured(AppConfig config) async {
  final store = MemoryLocalStore();
  final service = ConfigService(store);
  await service.save(config, force: true);
  return (store, service);
}
