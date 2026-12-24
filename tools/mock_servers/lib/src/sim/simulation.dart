import 'dart:async';

import '../campus/fake_campus.dart';
import '../campus/models.dart';
import 'builtin_scenarios.dart';
import 'scenario.dart';
import 'sim_clock.dart';

/// A device's state at one moment.
final class DeviceStatus {
  /// Creates a status.
  const DeviceStatus(this.state, this.since);

  /// Online or offline.
  final DeviceState state;

  /// When the device entered [state], or null if it has been in that state
  /// since before the scenario started.
  final DateTime? since;

  /// Whether the device is online.
  bool get isOnline => state == DeviceState.online;
}

/// Every device's and source's state at one moment.
final class SimSnapshot {
  SimSnapshot._(this.at, this._devices, this._sources);

  /// The moment this snapshot describes.
  final DateTime at;
  final Map<String, DeviceStatus> _devices;
  final Map<CampusSource, SourceStatus> _sources;

  /// The status of the device with [deviceId].
  DeviceStatus device(String deviceId) =>
      _devices[deviceId] ??
      (throw ArgumentError.value(deviceId, 'deviceId', 'unknown device'));

  /// The behaviour of [source].
  SourceStatus source(CampusSource source) =>
      _sources[source] ?? SourceStatus.up;

  /// IDs of every offline device, in campus order.
  List<String> get offlineDeviceIds => [
    for (final e in _devices.entries)
      if (e.value.state == DeviceState.offline) e.key,
  ];
}

/// The running simulation: the fake campus, a clock and the active scenario.
///
/// Mock source handlers read from it on every request, so what they report
/// follows the scenario as simulated time moves. The query methods take an
/// optional `at`; it defaults to the current simulated time.
///
/// Devices already offline in the baseline ([Device.baselineOffline]) stay
/// offline in every scenario. Selecting a scenario starts it from the healthy
/// baseline at the current simulated time.
final class Simulation {
  /// Creates a simulation on [campus] with [clock], running [scenario].
  ///
  /// [scenarios] defaults to [builtInScenarios].
  Simulation({
    required this.campus,
    required this.clock,
    String scenario = 'healthy',
    List<Scenario>? scenarios,
  }) : scenarios = List.unmodifiable(scenarios ?? builtInScenarios(campus)),
       _initialScenario = scenario {
    _scenario = _find(scenario);
    _scenarioStart = clock.now();
  }

  /// The fake campus.
  final FakeCampus campus;

  /// The simulation clock.
  final SimClock clock;

  /// Every scenario that can be selected.
  final List<Scenario> scenarios;

  final String _initialScenario;
  late Scenario _scenario;
  late DateTime _scenarioStart;
  int _generation = 0;
  (int, Duration, SimSnapshot)? _cache;

  final _changes = StreamController<void>.broadcast();
  Timer? _ticker;
  bool _closed = false;

  /// Current simulated time.
  DateTime get now => clock.now();

  /// The active scenario.
  Scenario get scenario => _scenario;

  /// Simulated time at which the active scenario started.
  DateTime get scenarioStartedAt => _scenarioStart;

  /// Fires after anything that can change what the mocks report: a scenario
  /// change, an advance or a reset. With a real-time clock it also fires once
  /// a second while anyone listens, so streaming endpoints (such as AVSM's
  /// SSE) can push updates.
  late final Stream<void> changes = () {
    _changes.onListen = () {
      if (clock.mode == SimClockMode.real) {
        _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _emit());
      }
    };
    _changes.onCancel = () {
      _ticker?.cancel();
      _ticker = null;
    };
    return _changes.stream;
  }();

  /// Starts the scenario called [name] at the current simulated time.
  ///
  /// Throws [ArgumentError] for an unknown name.
  void setScenario(String name) {
    _scenario = _find(name);
    _scenarioStart = clock.now();
    _generation++;
    _emit();
  }

  /// Moves simulated time forward by [by].
  void advance(Duration by) {
    clock.advance(by);
    _emit();
  }

  /// Puts the clock back to its start and restarts the initial scenario.
  void reset() {
    clock.reset();
    _scenario = _find(_initialScenario);
    _scenarioStart = clock.now();
    _generation++;
    _emit();
  }

  /// State of [device] at [at].
  DeviceState stateOf(Device device, [DateTime? at]) =>
      snapshot(at).device(device.id).state;

  /// Full status (state and since when) of [device] at [at].
  DeviceStatus statusOf(Device device, [DateTime? at]) =>
      snapshot(at).device(device.id);

  /// How [source] behaves at [at].
  SourceStatus sourceStatus(CampusSource source, [DateTime? at]) =>
      snapshot(at).source(source);

  /// Whether [source] answers normally at [at].
  bool sourceAvailable(CampusSource source, [DateTime? at]) =>
      sourceStatus(source, at) == SourceStatus.up;

  /// Every device's and source's state at [at].
  SimSnapshot snapshot([DateTime? at]) {
    final when = at ?? clock.now();
    final offset = when.difference(_scenarioStart);
    final cached = _cache;
    if (cached != null && cached.$1 == _generation && cached.$2 == offset) {
      return cached.$3;
    }
    final snap = _compute(when, offset);
    _cache = (_generation, offset, snap);
    return snap;
  }

  SimSnapshot _compute(DateTime when, Duration offset) {
    final devices = <String, DeviceStatus>{
      for (final d in campus.devices)
        d.id: DeviceStatus(
          d.baselineOffline ? DeviceState.offline : DeviceState.online,
          null,
        ),
    };
    final sources = <CampusSource, SourceStatus>{};
    if (!offset.isNegative) {
      final changes = <SimChange>[
        for (final step in _scenario.steps)
          ...step.changesUntil(campus, offset),
      ];
      // Stable sort keeps step order for changes at the same moment.
      final ordered = [for (var i = 0; i < changes.length; i++) (i, changes[i])]
        ..sort((a, b) {
          final c = a.$2.offset.compareTo(b.$2.offset);
          return c != 0 ? c : a.$1.compareTo(b.$1);
        });
      for (final (_, change) in ordered) {
        switch (change) {
          case DeviceChange(:final deviceId, :final state):
            final current = devices[deviceId];
            if (current == null || current.state == state) continue;
            if (campus.deviceById(deviceId)!.baselineOffline) continue;
            devices[deviceId] = DeviceStatus(
              state,
              _scenarioStart.add(change.offset),
            );
          case SourceChange(:final source, :final status):
            sources[source] = status;
        }
      }
    }
    return SimSnapshot._(when, devices, sources);
  }

  /// JSON summary for `GET /_control/state`.
  Map<String, Object?> stateJson() {
    final snap = snapshot();
    final offline = snap.offlineDeviceIds;
    final byBuilding = <String, int>{};
    for (final id in offline) {
      final code = campus.deviceById(id)!.building.code;
      byBuilding[code] = (byBuilding[code] ?? 0) + 1;
    }
    return {
      'now': snap.at.toIso8601String(),
      'clock': {
        'mode': clock.mode.name,
        'start': clock.start.toIso8601String(),
      },
      'seed': campus.seed,
      'scenario': {
        ..._scenario.toJson(),
        'startedAt': _scenarioStart.toIso8601String(),
        'elapsedSeconds': snap.at.difference(_scenarioStart).inSeconds,
      },
      'sources': {
        for (final s in CampusSource.values) s.name: snap.source(s).name,
      },
      'devices': {
        'total': campus.devices.length,
        'online': campus.devices.length - offline.length,
        'offline': offline.length,
        'baselineOffline': campus.devices
            .where((d) => d.baselineOffline)
            .length,
      },
      'offlineByBuilding': byBuilding,
      'offlineDevices': offline,
      'scenarios': [for (final s in scenarios) s.name],
    };
  }

  /// Stops the real-time ticker and closes [changes].
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _ticker?.cancel();
    await _changes.close();
  }

  Scenario _find(String name) {
    for (final s in scenarios) {
      if (s.name == name) return s;
    }
    throw ArgumentError.value(
      name,
      'scenario',
      'unknown; choose one of ${scenarios.map((s) => s.name).join(', ')}',
    );
  }

  void _emit() {
    if (!_closed) _changes.add(null);
  }
}
