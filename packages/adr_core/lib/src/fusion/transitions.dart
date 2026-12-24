import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/device.dart';

/// One device changing fused state.
@immutable
final class DeviceTransition {
  /// Creates a transition.
  const DeviceTransition({
    required this.deviceId,
    required this.from,
    required this.to,
    required this.at,
  });

  /// Decodes a transition written by [toJson].
  factory DeviceTransition.fromJson(Object? json) {
    final map = asJsonMap(json, 'transition');
    final from = readOptString(map, 'from');
    return DeviceTransition(
      deviceId: readString(map, 'deviceId'),
      from: from == null
          ? null
          : DeviceState.values.asNameMap()[from] ?? DeviceState.unknown,
      to: readEnumOr(map, 'to', DeviceState.values, DeviceState.unknown),
      at: readDate(map, 'at'),
    );
  }

  /// The device.
  final String deviceId;

  /// The state before, or `null` when the device had no status yet.
  final DeviceState? from;

  /// The state after.
  final DeviceState to;

  /// When the device entered [to] (its `FusedStatus.since`).
  final DateTime at;

  /// Encodes this transition as JSON.
  JsonMap toJson() => {
    'deviceId': deviceId,
    'from': ?from?.name,
    'to': to.name,
    'at': encodeDate(at),
  };

  @override
  bool operator ==(Object other) =>
      other is DeviceTransition &&
      other.deviceId == deviceId &&
      other.from == from &&
      other.to == to &&
      sameMoment(other.at, at);

  @override
  int get hashCode => Object.hash(deviceId, from, to, momentHash(at));

  @override
  String toString() =>
      'DeviceTransition($deviceId, ${from?.name ?? 'none'} -> ${to.name})';
}

/// A bounded, time-ordered history of [DeviceTransition]s.
///
/// [diff] compares two fused status maps; [record] appends the result,
/// dropping the oldest entries beyond [maxEntries]. Incident detection reads
/// windows of it with [since].
@immutable
final class TransitionLog {
  /// Creates a log holding [entries] (oldest first), trimmed to the newest
  /// [maxEntries].
  TransitionLog({
    Iterable<DeviceTransition> entries = const [],
    this.maxEntries = 10000,
  }) : entries = List.unmodifiable(_trim(entries.toList(), maxEntries));

  static List<DeviceTransition> _trim(List<DeviceTransition> list, int max) =>
      max <= 0
      ? const []
      : list.length <= max
      ? list
      : list.sublist(list.length - max);

  /// The transitions, oldest first.
  final List<DeviceTransition> entries;

  /// The most transitions kept.
  final int maxEntries;

  /// The transitions from [previous] to [next], sorted by device ID.
  ///
  /// A device whose state differs, or that has no previous status, gives
  /// one transition stamped with its new `since`. Devices missing from
  /// [next] (removed or retired) give none.
  static List<DeviceTransition> diff(
    Map<String, FusedStatus> previous,
    Map<String, FusedStatus> next,
  ) {
    final transitions = <DeviceTransition>[];
    for (final id in next.keys.toList()..sort()) {
      final after = next[id]!;
      final before = previous[id]?.state;
      if (before == after.state) continue;
      transitions.add(
        DeviceTransition(
          deviceId: id,
          from: before,
          to: after.state,
          at: after.since,
        ),
      );
    }
    return transitions;
  }

  /// Returns a log with the transitions from [previous] to [next] appended.
  TransitionLog record(
    Map<String, FusedStatus> previous,
    Map<String, FusedStatus> next,
  ) => TransitionLog(
    entries: [...entries, ...diff(previous, next)],
    maxEntries: maxEntries,
  );

  /// The transitions at or after [start], oldest first.
  List<DeviceTransition> since(DateTime start) => [
    for (final transition in entries)
      if (!transition.at.isBefore(start)) transition,
  ];

  /// The transitions of one device, oldest first.
  List<DeviceTransition> forDevice(String deviceId) => [
    for (final transition in entries)
      if (transition.deviceId == deviceId) transition,
  ];

  @override
  String toString() => 'TransitionLog(${entries.length} entries)';
}
