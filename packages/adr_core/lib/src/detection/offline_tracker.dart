import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/device.dart';

/// What the [OfflineTracker] knows about one device.
@immutable
final class OfflineRecord {
  /// Creates a record.
  const OfflineRecord({
    required this.deviceId,
    required this.state,
    required this.lastSeenAt,
    this.lastKnownState,
    this.lastKnownAt,
    this.offlineSince,
    this.wasOnlineBefore = false,
    this.offlineWhenFirstKnown = false,
  });

  /// Decodes a record written by [toJson], for keeping the tracker across
  /// restarts.
  factory OfflineRecord.fromJson(Object? json) {
    final map = asJsonMap(json, 'offlineRecord');
    final lastKnown = readOptString(map, 'lastKnownState');
    return OfflineRecord(
      deviceId: readString(map, 'deviceId'),
      state: readEnumOr(map, 'state', DeviceState.values, DeviceState.unknown),
      lastSeenAt: readDate(map, 'lastSeenAt'),
      lastKnownState: lastKnown == null
          ? null
          : readEnumOr(
              map,
              'lastKnownState',
              DeviceState.values,
              DeviceState.unknown,
            ),
      lastKnownAt: readOptDate(map, 'lastKnownAt'),
      offlineSince: readOptDate(map, 'offlineSince'),
      wasOnlineBefore: readBoolOr(map, 'wasOnlineBefore', false),
      offlineWhenFirstKnown: readBoolOr(map, 'offlineWhenFirstKnown', false),
    );
  }

  /// The device.
  final String deviceId;

  /// The fused state in the most recent map that included the device.
  final DeviceState state;

  /// When the tracker last received a map that included the device.
  final DateTime lastSeenAt;

  /// The most recent state other than [DeviceState.unknown], or `null` if
  /// the device has only ever been unknown. Unknown readings (a source
  /// outage or stale data) do not erase what was known before.
  final DeviceState? lastKnownState;

  /// When [lastKnownState] was last observed.
  final DateTime? lastKnownAt;

  /// When the device's current offline episode began, or `null` when its
  /// last known state is not offline. An unknown gap inside an offline
  /// episode does not start a new episode.
  final DateTime? offlineSince;

  /// Whether the last known state before the current offline episode was
  /// [DeviceState.online]. A device first seen already offline, or offline
  /// after a degraded or conflicting reading, has this set to `false`.
  final bool wasOnlineBefore;

  /// Whether the current offline episode began before the tracker knew any
  /// other state for the device: it was offline (or only unknown) in every
  /// map since it was first seen, such as a device already offline when
  /// monitoring started. Such a device has not been seen to fail, so the
  /// detector leaves it out of its rules.
  final bool offlineWhenFirstKnown;

  /// Whether the device is offline right now. Unknown is never offline.
  bool get isOffline => state == DeviceState.offline;

  /// Encodes this record as JSON.
  JsonMap toJson() => {
    'deviceId': deviceId,
    'state': state.name,
    'lastSeenAt': encodeDate(lastSeenAt),
    if (lastKnownState != null) 'lastKnownState': lastKnownState!.name,
    if (lastKnownAt != null) 'lastKnownAt': encodeDate(lastKnownAt!),
    if (offlineSince != null) 'offlineSince': encodeDate(offlineSince!),
    'wasOnlineBefore': wasOnlineBefore,
    'offlineWhenFirstKnown': offlineWhenFirstKnown,
  };

  @override
  String toString() =>
      'OfflineRecord($deviceId, ${state.name}, offlineSince: $offlineSince)';
}

/// Remembers, across polls, when each device went offline and whether it
/// was online before, so detection can tell new outages from devices that
/// were already down.
///
/// Feed it each fused status map with [record], in time order. Unknown is
/// never treated as offline: a device that goes online, then unknown (its
/// source is down), then online again never counts as having gone offline.
///
/// Records of devices missing from every map for longer than [retention]
/// are pruned on each [record] call.
final class OfflineTracker {
  /// Creates an empty tracker.
  OfflineTracker({this.retention = const Duration(hours: 6)});

  /// How long a device that has dropped out of the fused maps is
  /// remembered.
  final Duration retention;

  final Map<String, OfflineRecord> _records = {};

  /// Every device currently remembered, keyed by device ID. Read-only.
  Map<String, OfflineRecord> get records => Map.unmodifiable(_records);

  /// The record for [deviceId], or `null` if it is not tracked.
  OfflineRecord? operator [](String deviceId) => _records[deviceId];

  /// Folds one fused status map, taken at [at], into the tracker, then
  /// prunes old records.
  ///
  /// A status older than what the tracker already holds for that device is
  /// ignored, so a late, out-of-order map cannot rewind history.
  void record(Map<String, FusedStatus> statuses, DateTime at) {
    for (final MapEntry(key: deviceId, value: status) in statuses.entries) {
      final previous = _records[deviceId];
      if (previous != null && at.isBefore(previous.lastSeenAt)) continue;
      _records[deviceId] = _next(deviceId, previous, status, at);
    }
    prune(at);
  }

  static OfflineRecord _next(
    String deviceId,
    OfflineRecord? previous,
    FusedStatus status,
    DateTime at,
  ) {
    final state = status.state;
    if (state == DeviceState.unknown) {
      // Keep everything known before; only the current state changes.
      return OfflineRecord(
        deviceId: deviceId,
        state: state,
        lastSeenAt: at,
        lastKnownState: previous?.lastKnownState,
        lastKnownAt: previous?.lastKnownAt,
        offlineSince: previous?.offlineSince,
        wasOnlineBefore: previous?.wasOnlineBefore ?? false,
        offlineWhenFirstKnown: previous?.offlineWhenFirstKnown ?? false,
      );
    }
    if (state != DeviceState.offline) {
      return OfflineRecord(
        deviceId: deviceId,
        state: state,
        lastSeenAt: at,
        lastKnownState: state,
        lastKnownAt: at,
      );
    }
    // Offline. Continue the current episode, or start a new one.
    if (previous != null &&
        previous.lastKnownState == DeviceState.offline &&
        previous.offlineSince != null) {
      return OfflineRecord(
        deviceId: deviceId,
        state: state,
        lastSeenAt: at,
        lastKnownState: state,
        lastKnownAt: at,
        offlineSince: previous.offlineSince,
        wasOnlineBefore: previous.wasOnlineBefore,
        offlineWhenFirstKnown: previous.offlineWhenFirstKnown,
      );
    }
    // The device went offline after the last time it was seen in a known,
    // non-offline state, and no later than now.
    var since = status.since.isAfter(at) ? at : status.since;
    final lowerBound = previous?.lastKnownAt;
    if (lowerBound != null && since.isBefore(lowerBound)) since = lowerBound;
    return OfflineRecord(
      deviceId: deviceId,
      state: state,
      lastSeenAt: at,
      lastKnownState: state,
      lastKnownAt: at,
      offlineSince: since,
      wasOnlineBefore: previous?.lastKnownState == DeviceState.online,
      offlineWhenFirstKnown: previous?.lastKnownState == null,
    );
  }

  /// Devices that are offline now, were online before, and went offline at
  /// or after [from].
  Set<String> newlyOfflineSince(DateTime from) => {
    for (final record in _records.values)
      if (record.isOffline &&
          record.wasOnlineBefore &&
          record.offlineSince != null &&
          !record.offlineSince!.isBefore(from))
        record.deviceId,
  };

  /// Devices that are offline now and have been since the tracker first
  /// knew their state (see [OfflineRecord.offlineWhenFirstKnown]).
  Set<String> offlineSinceFirstKnown() => {
    for (final record in _records.values)
      if (record.isOffline && record.offlineWhenFirstKnown) record.deviceId,
  };

  /// Forgets devices not seen in any map for longer than [retention] before
  /// [now].
  void prune(DateTime now) {
    final cutoff = now.subtract(retention);
    _records.removeWhere((_, record) => record.lastSeenAt.isBefore(cutoff));
  }

  /// Puts back [saved] records, such as those kept from the last session,
  /// for devices the tracker does not know yet. Records older than
  /// [retention] before [now] are dropped.
  void restore(Iterable<OfflineRecord> saved, {required DateTime now}) {
    for (final record in saved) {
      _records.putIfAbsent(record.deviceId, () => record);
    }
    prune(now);
  }

  /// Forgets everything.
  void clear() => _records.clear();
}
