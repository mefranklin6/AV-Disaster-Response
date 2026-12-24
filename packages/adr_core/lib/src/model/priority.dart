import 'package:meta/meta.dart';

import 'codec.dart';

/// A room's priority: P1 (most urgent) to P5, or unknown.
///
/// Instances are canonical constants; compare with `==` or [compareTo].
/// Sorting puts P1 first and unknown last.
final class Priority implements Comparable<Priority> {
  const Priority._(this.level);

  /// Returns the priority for [level] (1 to 5). Throws [RangeError]
  /// otherwise.
  factory Priority.of(int level) {
    RangeError.checkValueInInterval(level, 1, 5, 'level');
    return levels[level - 1];
  }

  /// Decodes a level number, or `"unknown"`.
  ///
  /// Anything else, such as a level a newer version added, reads as
  /// [unknown] rather than throwing, so one odd value cannot stop an
  /// incident from loading.
  factory Priority.fromJson(Object? json) => switch (json) {
    final int level when level >= 1 && level <= 5 => levels[level - 1],
    final double level
        when level == level.truncateToDouble() && level >= 1 && level <= 5 =>
      levels[level.toInt() - 1],
    _ => unknown,
  };

  /// In session, with plenty of time left.
  static const Priority p1 = Priority._(1);

  /// In session, ending soon.
  static const Priority p2 = Priority._(2);

  /// Starts soon.
  static const Priority p3 = Priority._(3);

  /// In use later today.
  static const Priority p4 = Priority._(4);

  /// Nothing left today.
  static const Priority p5 = Priority._(5);

  /// No schedule information.
  static const Priority unknown = Priority._(null);

  /// P1 to P5 in order.
  static const List<Priority> levels = [p1, p2, p3, p4, p5];

  /// The level, 1 to 5, or `null` for [unknown].
  final int? level;

  /// Whether this is P1 to P5.
  bool get isKnown => level != null;

  /// `P1` to `P5`, or `Unknown`.
  String get label => level == null ? 'Unknown' : 'P$level';

  @override
  int compareTo(Priority other) => (level ?? 6).compareTo(other.level ?? 6);

  /// Encodes as the level number, or `"unknown"`.
  Object toJson() => level ?? 'unknown';

  @override
  String toString() => label;
}

/// Machine-readable reasons the priority engine gives for a priority.
enum PriorityReasonCode {
  /// In session with more than the configured minutes left (P1 by default).
  inSession,

  /// In session, ending within the configured minutes (P2 by default).
  endingSoon,

  /// Starts within the configured minutes (P3 by default).
  startsSoon,

  /// In use later today (P4 by default).
  laterToday,

  /// No more bookings today (P5 by default).
  nothingLeftToday,

  /// No schedule data covers this room.
  unknownSchedule,

  /// The commander pinned the priority.
  pinned,

  /// A reason from a newer version that this version does not know.
  other,
}

/// Why a room got its priority, as a code plus facts for display.
///
/// [facts] holds plain values such as `minutesRemaining: 22` or
/// `nextStart: "2026-09-01T14:00:00Z"` so the UI can word the explanation.
/// Facts never hold personal data.
@immutable
final class PriorityReason {
  /// Creates a reason.
  PriorityReason(this.code, [Map<String, Object?> facts = const {}])
    : facts = freezeJsonMap(facts);

  /// Decodes a reason written by [toJson].
  factory PriorityReason.fromJson(Object? json) {
    final map = asJsonMap(json, 'priorityReason');
    return PriorityReason(
      readEnumOr(
        map,
        'code',
        PriorityReasonCode.values,
        PriorityReasonCode.other,
      ),
      readOptMap(map, 'facts') ?? const {},
    );
  }

  /// The rule that set the priority.
  final PriorityReasonCode code;

  /// JSON-safe values that explain the decision.
  final Map<String, Object?> facts;

  /// Encodes this reason as JSON.
  JsonMap toJson() => {'code': code.name, 'facts': thawJsonMap(facts)};

  @override
  bool operator ==(Object other) =>
      other is PriorityReason &&
      other.code == code &&
      deepEquality.equals(other.facts, facts);

  @override
  int get hashCode => Object.hash(code, deepEquality.hash(facts));

  @override
  String toString() => 'PriorityReason(${code.name}, $facts)';
}
