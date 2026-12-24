import 'package:meta/meta.dart';

import '../codec.dart';
import '../validation.dart';

/// How long local data is kept before it is deleted.
@immutable
final class RetentionSettings {
  /// Creates retention settings.
  const RetentionSettings({
    this.incidentDays = 730,
    this.observationDays = 30,
    this.scheduleDays = 2,
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  /// The `logDays` field of older files is ignored: the app keeps no logs.
  factory RetentionSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'retention');
    return RetentionSettings(
      incidentDays: readIntOr(map, 'incidentDays', 730),
      observationDays: readIntOr(map, 'observationDays', 30),
      scheduleDays: readIntOr(map, 'scheduleDays', 2),
    );
  }

  /// Closed incidents and their timelines.
  final int incidentDays;

  /// Device status history.
  final int observationDays;

  /// Imported schedule entries. Kept short: only today's schedule matters.
  final int scheduleDays;

  /// Checks every period is at least one day.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    for (final (key, value) in [
      ('incidentDays', incidentDays),
      ('observationDays', observationDays),
      ('scheduleDays', scheduleDays),
    ]) {
      issues.check(value >= 1, key, 'Must be at least 1 day.');
    }
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  RetentionSettings copyWith({
    int? incidentDays,
    int? observationDays,
    int? scheduleDays,
  }) => RetentionSettings(
    incidentDays: incidentDays ?? this.incidentDays,
    observationDays: observationDays ?? this.observationDays,
    scheduleDays: scheduleDays ?? this.scheduleDays,
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'incidentDays': incidentDays,
    'observationDays': observationDays,
    'scheduleDays': scheduleDays,
  };

  @override
  bool operator ==(Object other) =>
      other is RetentionSettings &&
      other.incidentDays == incidentDays &&
      other.observationDays == observationDays &&
      other.scheduleDays == scheduleDays;

  @override
  int get hashCode => Object.hash(incidentDays, observationDays, scheduleDays);
}
