import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/settings/matching_settings.dart';

/// How sure the pipeline is about a match. Values are in ascending order,
/// so they compare with [isAtLeast].
enum MatchConfidence {
  /// Nothing matched.
  none,

  /// A guess: a fuzzy building name, an ambiguous spelling, or a room number
  /// paired with a building taken from the address. Goes to the review
  /// queue and is not assigned automatically.
  low,

  /// A building name that matched in part (a prefix or a contained name),
  /// or a building taken from a subnet mapping.
  medium,

  /// An exact building spelling, or a room alias.
  high;

  /// Whether this is [other] or better.
  bool isAtLeast(MatchConfidence other) => index >= other.index;
}

/// Which step of the pipeline produced a match.
enum MatchMethod {
  /// A [MatchPattern]; [MatchResult.patternId] names it.
  pattern,

  /// A room alias, or a building name found in text that has no room
  /// number.
  alias,

  /// The address is in a subnet mapped to a building.
  subnet,

  /// The commander assigned the room by hand.
  manual,

  /// Nothing matched.
  none,
}

/// A building, and possibly a room, that a match could mean. Shown in the
/// review queue so the commander can pick one.
@immutable
final class MatchCandidate {
  /// Creates a candidate.
  const MatchCandidate({
    required this.buildingId,
    this.roomId,
    required this.score,
    required this.reason,
  });

  /// Decodes a candidate written by [toJson].
  factory MatchCandidate.fromJson(Object? json) {
    final map = asJsonMap(json, 'candidate');
    return MatchCandidate(
      buildingId: readString(map, 'buildingId'),
      roomId: readOptString(map, 'roomId'),
      score: readDouble(map, 'score'),
      reason: readString(map, 'reason'),
    );
  }

  /// The building.
  final String buildingId;

  /// The room, when the text gave a room number that exists there.
  final String? roomId;

  /// Similarity from 0 to 1; higher is closer. Only for ordering.
  final double score;

  /// The fact that makes this a candidate, such as
  /// `"SCIENC" resembles "Science Hall"`.
  final String reason;

  /// Encodes this candidate as JSON.
  JsonMap toJson() => {
    'buildingId': buildingId,
    'roomId': ?roomId,
    'score': score,
    'reason': reason,
  };

  @override
  bool operator ==(Object other) =>
      other is MatchCandidate &&
      other.buildingId == buildingId &&
      other.roomId == roomId &&
      other.score == score &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(buildingId, roomId, score, reason);

  @override
  String toString() => 'MatchCandidate($buildingId, ${roomId ?? '-'})';
}

/// The outcome of matching one piece of text (a room name, hostname or
/// schedule location) to a building and room.
@immutable
final class MatchResult {
  /// Creates a result.
  MatchResult({
    required this.text,
    required this.target,
    this.buildingId,
    this.roomNumber,
    this.roomId,
    required this.confidence,
    required this.method,
    this.patternId,
    required this.explanation,
    List<MatchCandidate> candidates = const [],
  }) : candidates = List.unmodifiable(candidates);

  /// A result that matched nothing.
  factory MatchResult.none(
    String text,
    MatchTarget target,
    String explanation, {
    String? roomNumber,
    List<MatchCandidate> candidates = const [],
  }) => MatchResult(
    text: text,
    target: target,
    roomNumber: roomNumber,
    confidence: MatchConfidence.none,
    method: MatchMethod.none,
    explanation: explanation,
    candidates: candidates,
  );

  /// Decodes a result written by [toJson].
  factory MatchResult.fromJson(Object? json) {
    final map = asJsonMap(json, 'matchResult');
    return MatchResult(
      text: readString(map, 'text'),
      target: readEnum(map, 'target', MatchTarget.values),
      buildingId: readOptString(map, 'buildingId'),
      roomNumber: readOptString(map, 'roomNumber'),
      roomId: readOptString(map, 'roomId'),
      confidence: readEnumOr(
        map,
        'confidence',
        MatchConfidence.values,
        MatchConfidence.none,
      ),
      method: readEnumOr(map, 'method', MatchMethod.values, MatchMethod.none),
      patternId: readOptString(map, 'patternId'),
      explanation: readString(map, 'explanation'),
      candidates: readList(map, 'candidates', MatchCandidate.fromJson),
    );
  }

  /// The text as given.
  final String text;

  /// What kind of text it is.
  final MatchTarget target;

  /// The matched building, or `null`.
  final String? buildingId;

  /// The room number read from the text, cleaned by `RoomNumbers.normalize`
  /// (or the room's own number when [roomId] is set). It may be set when no
  /// building matched.
  final String? roomNumber;

  /// The matched room, or `null` when there is no such room on record.
  final String? roomId;

  /// How sure the match is.
  final MatchConfidence confidence;

  /// The step that produced it.
  final MatchMethod method;

  /// The pattern that matched, when [method] is [MatchMethod.pattern].
  final String? patternId;

  /// What the pipeline found, as plain facts for the review queue.
  final String explanation;

  /// Other buildings or rooms the text could mean, best first.
  final List<MatchCandidate> candidates;

  /// Whether anything matched.
  bool get isMatched => confidence != MatchConfidence.none;

  /// Whether a building and room number were found but no such room is on
  /// record, so a new room could be proposed.
  bool get proposesRoom =>
      buildingId != null && roomNumber != null && roomId == null;

  /// A number that orders results from weakest to strongest: by
  /// [confidence], then a room on record, then a building with a room
  /// number.
  int get strength =>
      confidence.index * 4 +
      (roomId != null ? 2 : 0) +
      (buildingId != null && roomNumber != null ? 1 : 0);

  /// Returns a copy with the given fields replaced.
  MatchResult copyWith({
    String? buildingId,
    String? roomNumber,
    String? roomId,
    MatchConfidence? confidence,
    MatchMethod? method,
    String? patternId,
    String? explanation,
    List<MatchCandidate>? candidates,
  }) => MatchResult(
    text: text,
    target: target,
    buildingId: buildingId ?? this.buildingId,
    roomNumber: roomNumber ?? this.roomNumber,
    roomId: roomId ?? this.roomId,
    confidence: confidence ?? this.confidence,
    method: method ?? this.method,
    patternId: patternId ?? this.patternId,
    explanation: explanation ?? this.explanation,
    candidates: candidates ?? this.candidates,
  );

  /// Encodes this result as JSON.
  JsonMap toJson() => {
    'text': text,
    'target': target.name,
    'buildingId': ?buildingId,
    'roomNumber': ?roomNumber,
    'roomId': ?roomId,
    'confidence': confidence.name,
    'method': method.name,
    'patternId': ?patternId,
    'explanation': explanation,
    if (candidates.isNotEmpty)
      'candidates': [for (final c in candidates) c.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is MatchResult &&
      other.text == text &&
      other.target == target &&
      other.buildingId == buildingId &&
      other.roomNumber == roomNumber &&
      other.roomId == roomId &&
      other.confidence == confidence &&
      other.method == method &&
      other.patternId == patternId &&
      other.explanation == explanation &&
      deepEquality.equals(other.candidates, candidates);

  @override
  int get hashCode => Object.hash(
    text,
    target,
    buildingId,
    roomNumber,
    roomId,
    confidence,
    method,
    patternId,
    explanation,
    deepEquality.hash(candidates),
  );

  @override
  String toString() =>
      'MatchResult(${target.name} "$text" -> ${buildingId ?? '-'} '
      '${roomNumber ?? '-'}, ${confidence.name}, ${method.name})';
}
