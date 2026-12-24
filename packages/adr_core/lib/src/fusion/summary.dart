import 'package:meta/meta.dart';

import '../model/device.dart';
import '../model/observation.dart';

/// How many devices are in each [DeviceState].
@immutable
final class StateCounts {
  /// Counts nothing.
  const StateCounts.empty() : _counts = const {};

  /// Counts [states].
  factory StateCounts.of(Iterable<DeviceState> states) {
    final counts = <DeviceState, int>{};
    for (final state in states) {
      counts[state] = (counts[state] ?? 0) + 1;
    }
    return StateCounts._(Map.unmodifiable(counts));
  }

  const StateCounts._(this._counts);

  final Map<DeviceState, int> _counts;

  /// The number of devices in [state].
  int operator [](DeviceState state) => _counts[state] ?? 0;

  /// The number of devices counted.
  int get total => _counts.values.fold(0, (sum, n) => sum + n);

  /// Devices online.
  int get online => this[DeviceState.online];

  /// Devices offline.
  int get offline => this[DeviceState.offline];

  /// Devices degraded.
  int get degraded => this[DeviceState.degraded];

  /// Devices with no usable reading.
  int get unknown => this[DeviceState.unknown];

  /// Devices whose sources disagree.
  int get conflict => this[DeviceState.conflict];

  /// The counts as a map with every state, in [DeviceState] order.
  Map<DeviceState, int> toMap() => {
    for (final state in DeviceState.values) state: this[state],
  };

  @override
  bool operator ==(Object other) =>
      other is StateCounts &&
      DeviceState.values.every((state) => other[state] == this[state]);

  @override
  int get hashCode => Object.hashAll(DeviceState.values.map((s) => this[s]));

  @override
  String toString() =>
      'StateCounts(${[for (final s in DeviceState.values) '${s.name}: ${this[s]}'].join(', ')})';
}

/// Device counts by state: overall, per building and per source.
///
/// Retired devices are left out. A device that is not retired but has no
/// fused status counts as unknown.
@immutable
final class FusionSummary {
  /// Creates a summary.
  FusionSummary({
    required this.overall,
    Map<String, StateCounts> byBuilding = const {},
    this.withoutBuilding = const StateCounts.empty(),
    Map<String, StateCounts> bySource = const {},
  }) : byBuilding = Map.unmodifiable(byBuilding),
       bySource = Map.unmodifiable(bySource);

  /// Summarizes [devices] using their fused [statuses].
  ///
  /// [byBuilding] uses each device's fused state, keyed by building ID;
  /// devices with no building go to [withoutBuilding]. [bySource] uses each
  /// source's own reading as shown in `FusedStatus.perSource` (stale or
  /// unusable readings are already unknown there), for every device that
  /// source reports; a device with no reading from it counts as unknown.
  factory FusionSummary.of({
    required Iterable<Device> devices,
    required Map<String, FusedStatus> statuses,
  }) {
    final overall = <DeviceState>[];
    final byBuilding = <String, List<DeviceState>>{};
    final withoutBuilding = <DeviceState>[];
    final bySource = <String, List<DeviceState>>{};
    for (final device in devices) {
      if (device.retired) continue;
      final status = statuses[device.id];
      final state = status?.state ?? DeviceState.unknown;
      overall.add(state);
      final building = device.buildingId;
      if (building == null) {
        withoutBuilding.add(state);
      } else {
        (byBuilding[building] ??= []).add(state);
      }
      for (final sourceId in device.sourceIds) {
        final reading = status?.perSource[sourceId]?.state;
        (bySource[sourceId] ??= []).add(_fromObserved(reading));
      }
    }
    return FusionSummary(
      overall: StateCounts.of(overall),
      byBuilding: {
        for (final MapEntry(:key, :value) in byBuilding.entries)
          key: StateCounts.of(value),
      },
      withoutBuilding: StateCounts.of(withoutBuilding),
      bySource: {
        for (final MapEntry(:key, :value) in bySource.entries)
          key: StateCounts.of(value),
      },
    );
  }

  static DeviceState _fromObserved(ObservedState? state) => switch (state) {
    ObservedState.online => DeviceState.online,
    ObservedState.offline => DeviceState.offline,
    ObservedState.degraded => DeviceState.degraded,
    ObservedState.unknown || null => DeviceState.unknown,
  };

  /// Every tracked device.
  final StateCounts overall;

  /// Devices per building ID.
  final Map<String, StateCounts> byBuilding;

  /// Devices with no building yet.
  final StateCounts withoutBuilding;

  /// Each source's readings, per source ID.
  final Map<String, StateCounts> bySource;

  @override
  String toString() =>
      'FusionSummary(${overall.total} devices, '
      '${byBuilding.length} buildings, ${bySource.length} sources)';
}
