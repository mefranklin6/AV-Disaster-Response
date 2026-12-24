import 'package:meta/meta.dart';

import '../codec.dart';
import '../validation.dart';

/// Thresholds for background incident detection.
///
/// A rule fires when any of these holds, and only after it has held for
/// [confirmPolls] consecutive polls (debounce):
/// 1. At least [minNewOffline] healthy devices went offline within
///    [newOfflineWindowMinutes].
/// 2. At least [buildingOfflinePercent]% of a building's devices are
///    offline, in a building with at least [buildingMinDevices] devices.
/// 3. At least [minBuildings] buildings have offline devices.
@immutable
final class DetectionSettings {
  /// Creates detection settings.
  const DetectionSettings({
    this.enabled = true,
    this.minNewOffline = 5,
    this.newOfflineWindowMinutes = 10,
    this.buildingOfflinePercent = 50,
    this.buildingMinDevices = 3,
    this.minBuildings = 3,
    this.confirmPolls = 2,
    this.recoveryQuietMinutes = 15,
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  factory DetectionSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'detection');
    return DetectionSettings(
      enabled: readBoolOr(map, 'enabled', true),
      minNewOffline: readIntOr(map, 'minNewOffline', 5),
      newOfflineWindowMinutes: readIntOr(map, 'newOfflineWindowMinutes', 10),
      buildingOfflinePercent: readDoubleOr(map, 'buildingOfflinePercent', 50),
      buildingMinDevices: readIntOr(map, 'buildingMinDevices', 3),
      minBuildings: readIntOr(map, 'minBuildings', 3),
      confirmPolls: readIntOr(map, 'confirmPolls', 2),
      recoveryQuietMinutes: readIntOr(map, 'recoveryQuietMinutes', 15),
    );
  }

  /// Whether background detection runs at all. The commander can always
  /// declare an incident by hand.
  final bool enabled;

  /// N: how many devices going offline counts as an incident.
  final int minNewOffline;

  /// M: the window, in minutes, for [minNewOffline].
  final int newOfflineWindowMinutes;

  /// X: the share of a building's devices, as a percentage, that must be
  /// offline.
  final double buildingOfflinePercent;

  /// Buildings with fewer devices than this are ignored by the percentage
  /// rule.
  final int buildingMinDevices;

  /// K: how many affected buildings count as an incident.
  final int minBuildings;

  /// How many consecutive polls a rule must hold before it fires.
  final int confirmPolls;

  /// How long, in minutes, a recovering incident must stay quiet before the
  /// app suggests closing it.
  final int recoveryQuietMinutes;

  /// Checks every threshold is in range.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    issues.check(minNewOffline >= 1, 'minNewOffline', 'Must be at least 1.');
    issues.check(
      newOfflineWindowMinutes >= 1,
      'newOfflineWindowMinutes',
      'Must be at least 1 minute.',
    );
    issues.check(
      buildingOfflinePercent > 0 && buildingOfflinePercent <= 100,
      'buildingOfflinePercent',
      'Must be more than 0 and at most 100.',
    );
    issues.check(
      buildingMinDevices >= 1,
      'buildingMinDevices',
      'Must be at least 1.',
    );
    issues.check(minBuildings >= 1, 'minBuildings', 'Must be at least 1.');
    issues.check(confirmPolls >= 1, 'confirmPolls', 'Must be at least 1.');
    issues.check(
      recoveryQuietMinutes >= 1,
      'recoveryQuietMinutes',
      'Must be at least 1 minute.',
    );
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  DetectionSettings copyWith({
    bool? enabled,
    int? minNewOffline,
    int? newOfflineWindowMinutes,
    double? buildingOfflinePercent,
    int? buildingMinDevices,
    int? minBuildings,
    int? confirmPolls,
    int? recoveryQuietMinutes,
  }) => DetectionSettings(
    enabled: enabled ?? this.enabled,
    minNewOffline: minNewOffline ?? this.minNewOffline,
    newOfflineWindowMinutes:
        newOfflineWindowMinutes ?? this.newOfflineWindowMinutes,
    buildingOfflinePercent:
        buildingOfflinePercent ?? this.buildingOfflinePercent,
    buildingMinDevices: buildingMinDevices ?? this.buildingMinDevices,
    minBuildings: minBuildings ?? this.minBuildings,
    confirmPolls: confirmPolls ?? this.confirmPolls,
    recoveryQuietMinutes: recoveryQuietMinutes ?? this.recoveryQuietMinutes,
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'enabled': enabled,
    'minNewOffline': minNewOffline,
    'newOfflineWindowMinutes': newOfflineWindowMinutes,
    'buildingOfflinePercent': buildingOfflinePercent,
    'buildingMinDevices': buildingMinDevices,
    'minBuildings': minBuildings,
    'confirmPolls': confirmPolls,
    'recoveryQuietMinutes': recoveryQuietMinutes,
  };

  @override
  bool operator ==(Object other) =>
      other is DetectionSettings &&
      other.enabled == enabled &&
      other.minNewOffline == minNewOffline &&
      other.newOfflineWindowMinutes == newOfflineWindowMinutes &&
      other.buildingOfflinePercent == buildingOfflinePercent &&
      other.buildingMinDevices == buildingMinDevices &&
      other.minBuildings == minBuildings &&
      other.confirmPolls == confirmPolls &&
      other.recoveryQuietMinutes == recoveryQuietMinutes;

  @override
  int get hashCode => Object.hash(
    enabled,
    minNewOffline,
    newOfflineWindowMinutes,
    buildingOfflinePercent,
    buildingMinDevices,
    minBuildings,
    confirmPolls,
    recoveryQuietMinutes,
  );
}
