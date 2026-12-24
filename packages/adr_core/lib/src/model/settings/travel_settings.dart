import 'dart:collection';

import 'package:meta/meta.dart';

import '../codec.dart';
import '../validation.dart';

/// A measured walking time between two buildings that replaces the
/// straight-line estimate, such as across a highway with one footbridge.
@immutable
final class TravelOverride {
  /// Creates an override.
  const TravelOverride({
    required this.fromBuildingId,
    required this.toBuildingId,
    required this.minutes,
    this.symmetric = true,
  });

  /// Decodes an override written by [toJson].
  factory TravelOverride.fromJson(Object? json) {
    final map = asJsonMap(json, 'travelOverride');
    return TravelOverride(
      fromBuildingId: readString(map, 'fromBuildingId'),
      toBuildingId: readString(map, 'toBuildingId'),
      minutes: readDouble(map, 'minutes'),
      symmetric: readBoolOr(map, 'symmetric', true),
    );
  }

  /// Start building.
  final String fromBuildingId;

  /// End building.
  final String toBuildingId;

  /// Walking time in minutes.
  final double minutes;

  /// Whether the same time applies in the other direction.
  final bool symmetric;

  /// Whether this override covers a walk from [from] to [to].
  bool covers(String from, String to) =>
      (fromBuildingId == from && toBuildingId == to) ||
      (symmetric && fromBuildingId == to && toBuildingId == from);

  /// Encodes this override as JSON.
  JsonMap toJson() => {
    'fromBuildingId': fromBuildingId,
    'toBuildingId': toBuildingId,
    'minutes': minutes,
    'symmetric': symmetric,
  };

  @override
  bool operator ==(Object other) =>
      other is TravelOverride &&
      other.fromBuildingId == fromBuildingId &&
      other.toBuildingId == toBuildingId &&
      other.minutes == minutes &&
      other.symmetric == symmetric;

  @override
  int get hashCode =>
      Object.hash(fromBuildingId, toBuildingId, minutes, symmetric);
}

/// The walking-time model the dispatch planner uses. It works offline:
///
/// 1. Between buildings: straight-line distance between entrances times
///    [detourFactor], divided by [walkingSpeedMps], unless a
///    [pairOverrides] entry gives a measured time.
/// 2. Inside a building: [perRoomMinutes] between rooms.
/// 3. At each room: a service time per device type.
@immutable
final class TravelSettings {
  /// Creates travel settings. The collections are exposed read-only; the
  /// caller must not change the ones it passes in afterwards.
  const TravelSettings({
    this.walkingSpeedMps = 1.3,
    this.detourFactor = 1.3,
    this.perRoomMinutes = 2,
    this._defaultServiceMinutes = defaultServiceMinutesByType,
    this.fallbackServiceMinutes = 5,
    this._pairOverrides = const [],
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  factory TravelSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'travel');
    final service = readOptMap(map, 'defaultServiceMinutes');
    return TravelSettings(
      walkingSpeedMps: readDoubleOr(map, 'walkingSpeedMps', 1.3),
      detourFactor: readDoubleOr(map, 'detourFactor', 1.3),
      perRoomMinutes: readDoubleOr(map, 'perRoomMinutes', 2),
      defaultServiceMinutes: service == null
          ? defaultServiceMinutesByType
          : Map.unmodifiable({
              for (final key in service.keys) key: readDouble(service, key),
            }),
      fallbackServiceMinutes: readDoubleOr(map, 'fallbackServiceMinutes', 5),
      pairOverrides: List.unmodifiable(
        readList(map, 'pairOverrides', TravelOverride.fromJson),
      ),
    );
  }

  /// Default service minutes by device type. Keys are matched
  /// case-insensitively against `Device.deviceType`.
  static const Map<String, double> defaultServiceMinutesByType = {
    'control processor': 5,
    'projector': 5,
    'display': 3,
    'touch panel': 3,
    'switcher': 4,
    'dsp': 4,
    'camera': 3,
  };

  /// Walking speed in metres per second.
  final double walkingSpeedMps;

  /// Multiplier from straight-line to walked distance.
  final double detourFactor;

  /// Minutes to move between rooms in the same building.
  final double perRoomMinutes;

  final Map<String, double> _defaultServiceMinutes;
  final List<TravelOverride> _pairOverrides;

  /// Minutes to service one device, by device type. Read-only.
  Map<String, double> get defaultServiceMinutes =>
      UnmodifiableMapView(_defaultServiceMinutes);

  /// Service minutes for a device type not in [defaultServiceMinutes].
  final double fallbackServiceMinutes;

  /// Measured walking times that replace the estimate. Read-only.
  List<TravelOverride> get pairOverrides =>
      UnmodifiableListView(_pairOverrides);

  /// Service minutes for a device of [deviceType].
  double serviceMinutesFor(String? deviceType) {
    if (deviceType == null) return fallbackServiceMinutes;
    final wanted = deviceType.trim().toLowerCase();
    for (final MapEntry(:key, :value) in _defaultServiceMinutes.entries) {
      if (key.trim().toLowerCase() == wanted) return value;
    }
    return fallbackServiceMinutes;
  }

  /// Estimated walking minutes for a straight-line distance of [meters].
  double walkingMinutes(double meters) =>
      meters * detourFactor / walkingSpeedMps / 60;

  /// The measured minutes from building [from] to [to], or `null` when no
  /// override covers that walk.
  double? overrideMinutes(String from, String to) {
    for (final entry in _pairOverrides) {
      if (entry.covers(from, to)) return entry.minutes;
    }
    return null;
  }

  /// Checks speeds and times are positive.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    bool positive(double v) => v.isFinite && v > 0;
    bool nonNegative(double v) => v.isFinite && v >= 0;
    issues.check(
      positive(walkingSpeedMps),
      'walkingSpeedMps',
      'Must be more than zero.',
    );
    issues.check(
      detourFactor.isFinite && detourFactor >= 1,
      'detourFactor',
      'Must be at least 1.',
    );
    issues.check(
      nonNegative(perRoomMinutes),
      'perRoomMinutes',
      'Must be zero or more.',
    );
    issues.check(
      nonNegative(fallbackServiceMinutes),
      'fallbackServiceMinutes',
      'Must be zero or more.',
    );
    for (final MapEntry(:key, :value) in defaultServiceMinutes.entries) {
      issues.check(
        nonNegative(value),
        'defaultServiceMinutes.$key',
        'Must be zero or more.',
      );
    }
    for (var i = 0; i < pairOverrides.length; i++) {
      issues.check(
        nonNegative(pairOverrides[i].minutes),
        'pairOverrides.$i.minutes',
        'Must be zero or more.',
      );
    }
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  TravelSettings copyWith({
    double? walkingSpeedMps,
    double? detourFactor,
    double? perRoomMinutes,
    Map<String, double>? defaultServiceMinutes,
    double? fallbackServiceMinutes,
    List<TravelOverride>? pairOverrides,
  }) => TravelSettings(
    walkingSpeedMps: walkingSpeedMps ?? this.walkingSpeedMps,
    detourFactor: detourFactor ?? this.detourFactor,
    perRoomMinutes: perRoomMinutes ?? this.perRoomMinutes,
    defaultServiceMinutes: defaultServiceMinutes == null
        ? this.defaultServiceMinutes
        : Map.unmodifiable(defaultServiceMinutes),
    fallbackServiceMinutes:
        fallbackServiceMinutes ?? this.fallbackServiceMinutes,
    pairOverrides: pairOverrides == null
        ? this.pairOverrides
        : List.unmodifiable(pairOverrides),
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'walkingSpeedMps': walkingSpeedMps,
    'detourFactor': detourFactor,
    'perRoomMinutes': perRoomMinutes,
    'defaultServiceMinutes': {...defaultServiceMinutes},
    'fallbackServiceMinutes': fallbackServiceMinutes,
    'pairOverrides': [for (final o in pairOverrides) o.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is TravelSettings &&
      other.walkingSpeedMps == walkingSpeedMps &&
      other.detourFactor == detourFactor &&
      other.perRoomMinutes == perRoomMinutes &&
      deepEquality.equals(other.defaultServiceMinutes, defaultServiceMinutes) &&
      other.fallbackServiceMinutes == fallbackServiceMinutes &&
      deepEquality.equals(other.pairOverrides, pairOverrides);

  @override
  int get hashCode => Object.hash(
    walkingSpeedMps,
    detourFactor,
    perRoomMinutes,
    deepEquality.hash(defaultServiceMinutes),
    fallbackServiceMinutes,
    deepEquality.hash(pairOverrides),
  );
}

/// Tuning for the dispatch planner's solver.
@immutable
final class DispatchSettings {
  /// Creates dispatch settings.
  const DispatchSettings({
    this.travelWeight = 0.1,
    this.solverTimeBudgetMs = 200,
    this.stickinessMinutes = 5,
    this.whileThereMaxExtraMinutes = 10,
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  factory DispatchSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'dispatch');
    return DispatchSettings(
      travelWeight: readDoubleOr(map, 'travelWeight', 0.1),
      solverTimeBudgetMs: readIntOr(map, 'solverTimeBudgetMs', 200),
      stickinessMinutes: readDoubleOr(map, 'stickinessMinutes', 5),
      whileThereMaxExtraMinutes: readDoubleOr(
        map,
        'whileThereMaxExtraMinutes',
        10,
      ),
    );
  }

  /// Weight on total walking minutes in the objective, relative to
  /// priority-weighted lateness.
  final double travelWeight;

  /// How long the improvement phase may run, in milliseconds.
  final int solverTimeBudgetMs;

  /// Penalty, in minutes, for moving a room to another technician on
  /// replan; limits churn.
  final double stickinessMinutes;

  /// The most extra minutes a "while you're there" room may add to a
  /// technician's run.
  final double whileThereMaxExtraMinutes;

  /// Checks every value is in range.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    issues.check(
      travelWeight.isFinite && travelWeight >= 0,
      'travelWeight',
      'Must be zero or more.',
    );
    issues.check(
      solverTimeBudgetMs >= 10 && solverTimeBudgetMs <= 10000,
      'solverTimeBudgetMs',
      'Must be from 10 to 10000 milliseconds.',
    );
    issues.check(
      stickinessMinutes.isFinite && stickinessMinutes >= 0,
      'stickinessMinutes',
      'Must be zero or more.',
    );
    issues.check(
      whileThereMaxExtraMinutes.isFinite && whileThereMaxExtraMinutes >= 0,
      'whileThereMaxExtraMinutes',
      'Must be zero or more.',
    );
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  DispatchSettings copyWith({
    double? travelWeight,
    int? solverTimeBudgetMs,
    double? stickinessMinutes,
    double? whileThereMaxExtraMinutes,
  }) => DispatchSettings(
    travelWeight: travelWeight ?? this.travelWeight,
    solverTimeBudgetMs: solverTimeBudgetMs ?? this.solverTimeBudgetMs,
    stickinessMinutes: stickinessMinutes ?? this.stickinessMinutes,
    whileThereMaxExtraMinutes:
        whileThereMaxExtraMinutes ?? this.whileThereMaxExtraMinutes,
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'travelWeight': travelWeight,
    'solverTimeBudgetMs': solverTimeBudgetMs,
    'stickinessMinutes': stickinessMinutes,
    'whileThereMaxExtraMinutes': whileThereMaxExtraMinutes,
  };

  @override
  bool operator ==(Object other) =>
      other is DispatchSettings &&
      other.travelWeight == travelWeight &&
      other.solverTimeBudgetMs == solverTimeBudgetMs &&
      other.stickinessMinutes == stickinessMinutes &&
      other.whileThereMaxExtraMinutes == whileThereMaxExtraMinutes;

  @override
  int get hashCode => Object.hash(
    travelWeight,
    solverTimeBudgetMs,
    stickinessMinutes,
    whileThereMaxExtraMinutes,
  );
}
