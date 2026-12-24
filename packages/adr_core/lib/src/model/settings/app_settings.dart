import 'package:meta/meta.dart';

import '../codec.dart';
import '../validation.dart';
import 'detection_settings.dart';
import 'matching_settings.dart';
import 'polling_settings.dart';
import 'priority_settings.dart';
import 'retention_settings.dart';
import 'travel_settings.dart';

/// Every user-adjustable setting, grouped by area. `const AppSettings()`
/// gives the defaults.
@immutable
final class AppSettings {
  /// Creates settings; omitted groups take their defaults.
  const AppSettings({
    this.priority = const PrioritySettings(),
    this.detection = const DetectionSettings(),
    this.travel = const TravelSettings(),
    this.dispatch = const DispatchSettings(),
    this.polling = const PollingSettings(),
    this.matching = const MatchingSettings(),
    this.retention = const RetentionSettings(),
  });

  /// Decodes settings written by [toJson]; missing groups take defaults.
  factory AppSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'settings');
    T group<T>(String key, T Function(Object?) decode, T fallback) =>
        map[key] == null ? fallback : decode(map[key]);
    return AppSettings(
      priority: group(
        'priority',
        PrioritySettings.fromJson,
        const PrioritySettings(),
      ),
      detection: group(
        'detection',
        DetectionSettings.fromJson,
        const DetectionSettings(),
      ),
      travel: group('travel', TravelSettings.fromJson, const TravelSettings()),
      dispatch: group(
        'dispatch',
        DispatchSettings.fromJson,
        const DispatchSettings(),
      ),
      polling: group(
        'polling',
        PollingSettings.fromJson,
        const PollingSettings(),
      ),
      matching: group(
        'matching',
        MatchingSettings.fromJson,
        const MatchingSettings(),
      ),
      retention: group(
        'retention',
        RetentionSettings.fromJson,
        const RetentionSettings(),
      ),
    );
  }

  /// Priority rules.
  final PrioritySettings priority;

  /// Incident detection thresholds.
  final DetectionSettings detection;

  /// Walking-time model.
  final TravelSettings travel;

  /// Dispatch solver tuning.
  final DispatchSettings dispatch;

  /// Poll intervals.
  final PollingSettings polling;

  /// Matching pipeline.
  final MatchingSettings matching;

  /// Data retention.
  final RetentionSettings retention;

  /// Validates every group; paths are prefixed with the group name.
  List<ValidationIssue> validate() => [
    ...priority.validate().map((i) => i.under('priority')),
    ...detection.validate().map((i) => i.under('detection')),
    ...travel.validate().map((i) => i.under('travel')),
    ...dispatch.validate().map((i) => i.under('dispatch')),
    ...polling.validate().map((i) => i.under('polling')),
    ...matching.validate().map((i) => i.under('matching')),
    ...retention.validate().map((i) => i.under('retention')),
  ];

  /// Returns a copy with the given groups replaced.
  AppSettings copyWith({
    PrioritySettings? priority,
    DetectionSettings? detection,
    TravelSettings? travel,
    DispatchSettings? dispatch,
    PollingSettings? polling,
    MatchingSettings? matching,
    RetentionSettings? retention,
  }) => AppSettings(
    priority: priority ?? this.priority,
    detection: detection ?? this.detection,
    travel: travel ?? this.travel,
    dispatch: dispatch ?? this.dispatch,
    polling: polling ?? this.polling,
    matching: matching ?? this.matching,
    retention: retention ?? this.retention,
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'priority': priority.toJson(),
    'detection': detection.toJson(),
    'travel': travel.toJson(),
    'dispatch': dispatch.toJson(),
    'polling': polling.toJson(),
    'matching': matching.toJson(),
    'retention': retention.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.priority == priority &&
      other.detection == detection &&
      other.travel == travel &&
      other.dispatch == dispatch &&
      other.polling == polling &&
      other.matching == matching &&
      other.retention == retention;

  @override
  int get hashCode => Object.hash(
    priority,
    detection,
    travel,
    dispatch,
    polling,
    matching,
    retention,
  );
}
