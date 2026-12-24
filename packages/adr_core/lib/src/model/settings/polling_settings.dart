import 'dart:collection';

import 'package:meta/meta.dart';

import '../codec.dart';
import '../source.dart';
import '../validation.dart';

/// How often each kind of source is polled, normally and during an
/// incident.
@immutable
final class PollingSettings {
  /// Creates polling settings. The maps are exposed read-only; the caller
  /// must not change the ones it passes in afterwards.
  ///
  /// JSON stores intervals in whole seconds, so sub-second parts are lost
  /// on a round trip.
  const PollingSettings({
    this._normalIntervals = defaultNormalIntervals,
    this._incidentIntervals = defaultIncidentIntervals,
    this.fallbackNormalInterval = const Duration(minutes: 2),
    this.fallbackIncidentInterval = const Duration(seconds: 30),
    this.staleAfterMissedPolls = 3,
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  factory PollingSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'polling');
    Map<SourceKind, Duration> intervals(
      String key,
      Map<SourceKind, Duration> fallback,
    ) {
      final raw = readOptMap(map, key);
      if (raw == null) return fallback;
      return Map.unmodifiable({
        for (final name in raw.keys)
          SourceKind.fromName(name): Duration(seconds: readInt(raw, name)),
      });
    }

    return PollingSettings(
      normalIntervals: intervals('normalSeconds', defaultNormalIntervals),
      incidentIntervals: intervals('incidentSeconds', defaultIncidentIntervals),
      fallbackNormalInterval: Duration(
        seconds: readIntOr(map, 'fallbackNormalSeconds', 120),
      ),
      fallbackIncidentInterval: Duration(
        seconds: readIntOr(map, 'fallbackIncidentSeconds', 30),
      ),
      staleAfterMissedPolls: readIntOr(map, 'staleAfterMissedPolls', 3),
    );
  }

  /// Default intervals outside an incident.
  static const Map<SourceKind, Duration> defaultNormalIntervals = {
    SourceKind.gve: Duration(minutes: 2),
    SourceKind.avsm: Duration(minutes: 1),
    SourceKind.netdisco: Duration(minutes: 10),
    SourceKind.ping: Duration(minutes: 5),
    SourceKind.astra: Duration(minutes: 30),
    SourceKind.scheduleFile: Duration(hours: 1),
  };

  /// Default intervals during an incident.
  static const Map<SourceKind, Duration> defaultIncidentIntervals = {
    SourceKind.gve: Duration(seconds: 30),
    SourceKind.avsm: Duration(seconds: 15),
    SourceKind.netdisco: Duration(minutes: 2),
    SourceKind.ping: Duration(minutes: 1),
    SourceKind.astra: Duration(minutes: 10),
    SourceKind.scheduleFile: Duration(hours: 1),
  };

  final Map<SourceKind, Duration> _normalIntervals;
  final Map<SourceKind, Duration> _incidentIntervals;

  /// Interval per source kind outside an incident. Read-only.
  Map<SourceKind, Duration> get normalIntervals =>
      UnmodifiableMapView(_normalIntervals);

  /// Interval per source kind during an incident. Read-only.
  Map<SourceKind, Duration> get incidentIntervals =>
      UnmodifiableMapView(_incidentIntervals);

  /// Interval outside an incident for a kind with no entry.
  final Duration fallbackNormalInterval;

  /// Interval during an incident for a kind with no entry.
  final Duration fallbackIncidentInterval;

  /// A source's data counts as stale, and its devices as Unknown, after this
  /// many intervals without a successful poll.
  final int staleAfterMissedPolls;

  /// The poll interval for [kind].
  Duration intervalFor(SourceKind kind, {bool incident = false}) => incident
      ? _incidentIntervals[kind] ?? fallbackIncidentInterval
      : _normalIntervals[kind] ?? fallbackNormalInterval;

  /// How old data from [kind] may get before it is stale.
  Duration staleAfter(SourceKind kind, {bool incident = false}) =>
      intervalFor(kind, incident: incident) * staleAfterMissedPolls;

  /// Checks every interval is at least five seconds.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    const minimum = Duration(seconds: 5);
    for (final (field, map) in [
      ('normalSeconds', normalIntervals),
      ('incidentSeconds', incidentIntervals),
    ]) {
      for (final MapEntry(key: kind, value: interval) in map.entries) {
        issues.check(
          interval >= minimum,
          '$field.${kind.name}',
          'Must be at least 5 seconds.',
        );
      }
    }
    issues.check(
      fallbackNormalInterval >= minimum,
      'fallbackNormalSeconds',
      'Must be at least 5 seconds.',
    );
    issues.check(
      fallbackIncidentInterval >= minimum,
      'fallbackIncidentSeconds',
      'Must be at least 5 seconds.',
    );
    issues.check(
      staleAfterMissedPolls >= 1,
      'staleAfterMissedPolls',
      'Must be at least 1.',
    );
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  PollingSettings copyWith({
    Map<SourceKind, Duration>? normalIntervals,
    Map<SourceKind, Duration>? incidentIntervals,
    Duration? fallbackNormalInterval,
    Duration? fallbackIncidentInterval,
    int? staleAfterMissedPolls,
  }) => PollingSettings(
    normalIntervals: normalIntervals == null
        ? this.normalIntervals
        : Map.unmodifiable(normalIntervals),
    incidentIntervals: incidentIntervals == null
        ? this.incidentIntervals
        : Map.unmodifiable(incidentIntervals),
    fallbackNormalInterval:
        fallbackNormalInterval ?? this.fallbackNormalInterval,
    fallbackIncidentInterval:
        fallbackIncidentInterval ?? this.fallbackIncidentInterval,
    staleAfterMissedPolls: staleAfterMissedPolls ?? this.staleAfterMissedPolls,
  );

  /// Encodes these settings as JSON, with intervals in whole seconds.
  JsonMap toJson() => {
    'normalSeconds': {
      for (final MapEntry(:key, :value) in normalIntervals.entries)
        key.name: value.inSeconds,
    },
    'incidentSeconds': {
      for (final MapEntry(:key, :value) in incidentIntervals.entries)
        key.name: value.inSeconds,
    },
    'fallbackNormalSeconds': fallbackNormalInterval.inSeconds,
    'fallbackIncidentSeconds': fallbackIncidentInterval.inSeconds,
    'staleAfterMissedPolls': staleAfterMissedPolls,
  };

  @override
  bool operator ==(Object other) =>
      other is PollingSettings &&
      deepEquality.equals(other.normalIntervals, normalIntervals) &&
      deepEquality.equals(other.incidentIntervals, incidentIntervals) &&
      other.fallbackNormalInterval == fallbackNormalInterval &&
      other.fallbackIncidentInterval == fallbackIncidentInterval &&
      other.staleAfterMissedPolls == staleAfterMissedPolls;

  @override
  int get hashCode => Object.hash(
    deepEquality.hash(normalIntervals),
    deepEquality.hash(incidentIntervals),
    fallbackNormalInterval,
    fallbackIncidentInterval,
    staleAfterMissedPolls,
  );
}
