import 'dart:collection';

import 'package:meta/meta.dart';

import '../codec.dart';
import '../priority.dart';
import '../validation.dart';

/// Rules the priority engine uses to turn a room's schedule into P1 to P5.
///
/// The default rules:
///
/// | Priority | Rule |
/// | --- | --- |
/// | P1 | In session, with more than [inSessionRemainingMinutes] left |
/// | P2 | In session, otherwise |
/// | P3 | Starts within [startsWithinMinutes] |
/// | P4 | Later today |
/// | P5 | Nothing left today |
@immutable
final class PrioritySettings {
  /// Creates priority settings. [plannerWeights] is exposed read-only;
  /// the caller must not change the map it passes in afterwards.
  const PrioritySettings({
    this.inSessionRemainingMinutes = 15,
    this.startsWithinMinutes = 60,
    this.unknownSchedulePriority = 5,
    this.useHeadcount = false,
    this._plannerWeights = defaultPlannerWeights,
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  factory PrioritySettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'priority');
    final weights = readOptMap(map, 'plannerWeights');
    return PrioritySettings(
      inSessionRemainingMinutes: readIntOr(
        map,
        'inSessionRemainingMinutes',
        15,
      ),
      startsWithinMinutes: readIntOr(map, 'startsWithinMinutes', 60),
      unknownSchedulePriority: readIntOr(map, 'unknownSchedulePriority', 5),
      useHeadcount: readBoolOr(map, 'useHeadcount', false),
      plannerWeights: weights == null
          ? defaultPlannerWeights
          : _decodeWeights(weights),
    );
  }

  static Map<int, double> _decodeWeights(JsonMap json) {
    final weights = <int, double>{};
    for (final key in json.keys) {
      final level = int.tryParse(key);
      if (level == null) {
        throw FormatException(
          'Expected priority levels as plannerWeights keys, found "$key".',
        );
      }
      weights[level] = readDouble(json, key);
    }
    return Map.unmodifiable(weights);
  }

  /// Default planner weight for each priority level.
  static const Map<int, double> defaultPlannerWeights = {
    1: 100,
    2: 40,
    3: 20,
    4: 5,
    5: 1,
  };

  /// A room in session with more than this many minutes left is P1;
  /// otherwise P2.
  final int inSessionRemainingMinutes;

  /// A room whose next booking starts within this many minutes is P3.
  final int startsWithinMinutes;

  /// The level (1 to 5) given to rooms with no schedule data.
  final int unknownSchedulePriority;

  /// Whether expected headcount from the schedule raises a room's weight.
  final bool useHeadcount;

  final Map<int, double> _plannerWeights;

  /// How much the dispatch planner values reaching a room of each level
  /// (1 to 5) on time. Read-only.
  Map<int, double> get plannerWeights => UnmodifiableMapView(_plannerWeights);

  /// The level used for a room with no schedule data. Falls back to P5 when
  /// [unknownSchedulePriority] is out of range (see [validate]).
  Priority get unknownPriority =>
      unknownSchedulePriority >= 1 && unknownSchedulePriority <= 5
      ? Priority.of(unknownSchedulePriority)
      : Priority.p5;

  /// The planner weight for [priority], treating unknown as
  /// [unknownSchedulePriority].
  double weightFor(Priority priority) =>
      _plannerWeights[priority.level ?? unknownPriority.level] ?? 1;

  /// Checks thresholds and weights.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    issues.check(
      inSessionRemainingMinutes >= 0,
      'inSessionRemainingMinutes',
      'Must be zero or more.',
    );
    issues.check(
      startsWithinMinutes > 0,
      'startsWithinMinutes',
      'Must be more than zero.',
    );
    issues.check(
      unknownSchedulePriority >= 1 && unknownSchedulePriority <= 5,
      'unknownSchedulePriority',
      'Must be a level from 1 to 5.',
    );
    for (var level = 1; level <= 5; level++) {
      final weight = plannerWeights[level];
      issues.check(
        weight != null && weight.isFinite && weight > 0,
        'plannerWeights.$level',
        'Each level from 1 to 5 needs a weight above zero.',
      );
    }
    issues.check(
      plannerWeights.keys.every((level) => level >= 1 && level <= 5),
      'plannerWeights',
      'Only levels 1 to 5 can have weights.',
    );
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  PrioritySettings copyWith({
    int? inSessionRemainingMinutes,
    int? startsWithinMinutes,
    int? unknownSchedulePriority,
    bool? useHeadcount,
    Map<int, double>? plannerWeights,
  }) => PrioritySettings(
    inSessionRemainingMinutes:
        inSessionRemainingMinutes ?? this.inSessionRemainingMinutes,
    startsWithinMinutes: startsWithinMinutes ?? this.startsWithinMinutes,
    unknownSchedulePriority:
        unknownSchedulePriority ?? this.unknownSchedulePriority,
    useHeadcount: useHeadcount ?? this.useHeadcount,
    plannerWeights: plannerWeights == null
        ? this.plannerWeights
        : Map.unmodifiable(plannerWeights),
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'inSessionRemainingMinutes': inSessionRemainingMinutes,
    'startsWithinMinutes': startsWithinMinutes,
    'unknownSchedulePriority': unknownSchedulePriority,
    'useHeadcount': useHeadcount,
    'plannerWeights': {
      for (final MapEntry(:key, :value) in plannerWeights.entries)
        '$key': value,
    },
  };

  @override
  bool operator ==(Object other) =>
      other is PrioritySettings &&
      other.inSessionRemainingMinutes == inSessionRemainingMinutes &&
      other.startsWithinMinutes == startsWithinMinutes &&
      other.unknownSchedulePriority == unknownSchedulePriority &&
      other.useHeadcount == useHeadcount &&
      deepEquality.equals(other.plannerWeights, plannerWeights);

  @override
  int get hashCode => Object.hash(
    inSessionRemainingMinutes,
    startsWithinMinutes,
    unknownSchedulePriority,
    useHeadcount,
    deepEquality.hash(plannerWeights),
  );
}
