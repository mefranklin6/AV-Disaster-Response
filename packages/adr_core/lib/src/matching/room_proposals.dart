import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/room.dart';
import 'match_result.dart';
import 'match_text.dart';

/// A room that sources mention but that is not on record yet, so setup can
/// create it.
@immutable
final class RoomProposal {
  /// Creates a proposal.
  RoomProposal({
    required this.buildingId,
    required this.number,
    required this.suggestedId,
    this.occurrences = 1,
    List<String> examples = const [],
  }) : examples = List.unmodifiable(examples);

  /// Decodes a proposal written by [toJson].
  factory RoomProposal.fromJson(Object? json) {
    final map = asJsonMap(json, 'roomProposal');
    return RoomProposal(
      buildingId: readString(map, 'buildingId'),
      number: readString(map, 'number'),
      suggestedId: readString(map, 'suggestedId'),
      occurrences: readIntOr(map, 'occurrences', 1),
      examples: readStringList(map, 'examples'),
    );
  }

  /// The most examples a proposal keeps.
  static const int maxExamples = 3;

  /// The building the room is in.
  final String buildingId;

  /// The room number, cleaned by [RoomNumbers.normalize], such as `124A`.
  final String number;

  /// An ID for the new room that no existing room uses, such as `sci-124a`.
  final String suggestedId;

  /// How many matched texts mention this room.
  final int occurrences;

  /// Up to [maxExamples] texts that mention it, such as `SCI 124` and
  /// `Science Hall - 124`, for the setup screen.
  final List<String> examples;

  /// The comparison key of [number]; see [RoomNumbers.key].
  String get numberKey => RoomNumbers.key(number);

  /// The room to create, with [id] or [suggestedId].
  Room toRoom({String? id}) =>
      Room(id: id ?? suggestedId, buildingId: buildingId, number: number);

  /// Encodes this proposal as JSON.
  JsonMap toJson() => {
    'buildingId': buildingId,
    'number': number,
    'suggestedId': suggestedId,
    'occurrences': occurrences,
    'examples': [...examples],
  };

  @override
  bool operator ==(Object other) =>
      other is RoomProposal &&
      other.buildingId == buildingId &&
      other.number == number &&
      other.suggestedId == suggestedId &&
      other.occurrences == occurrences &&
      deepEquality.equals(other.examples, examples);

  @override
  int get hashCode => Object.hash(
    buildingId,
    number,
    suggestedId,
    occurrences,
    deepEquality.hash(examples),
  );

  @override
  String toString() => 'RoomProposal($buildingId $number)';
}

/// Builds [RoomProposal]s from match results.
abstract final class RoomProposals {
  /// Proposes one room per building and room number among [results] that
  /// found a building and room number but no room on record
  /// ([MatchResult.proposesRoom]) with at least [minConfidence].
  ///
  /// Numbers are de-duplicated with [RoomNumbers.key], so `SCI 124` and
  /// `SCI 0124` give one proposal. A number already in [existing] for the
  /// same building is skipped. The proposal's number is the spelling seen
  /// most often (ties go to the alphabetically first). IDs avoid every ID
  /// in [existing]. Proposals are sorted by building, then room number.
  static List<RoomProposal> collect(
    Iterable<MatchResult> results, {
    Iterable<Room> existing = const [],
    MatchConfidence minConfidence = MatchConfidence.medium,
  }) {
    final known = <String>{
      for (final room in existing)
        _groupKey(room.buildingId, RoomNumbers.key(room.number)),
    };
    final groups = <String, _Group>{};
    for (final result in results) {
      if (!result.proposesRoom || !result.confidence.isAtLeast(minConfidence)) {
        continue;
      }
      // A room number of only spaces or "#" names no room.
      final number = RoomNumbers.normalize(result.roomNumber);
      if (number == null) continue;
      final key = _groupKey(result.buildingId!, RoomNumbers.key(number));
      if (known.contains(key)) continue;
      groups.putIfAbsent(key, () => _Group(result.buildingId!)).add(number, 1, [
        result.text,
      ]);
    }
    return _finish(groups.values, existing);
  }

  /// Combines proposals from several reports, such as devices and the
  /// schedule, into one list with the same rules as [collect].
  static List<RoomProposal> merge(
    Iterable<RoomProposal> proposals, {
    Iterable<Room> existing = const [],
  }) {
    final known = <String>{
      for (final room in existing)
        _groupKey(room.buildingId, RoomNumbers.key(room.number)),
    };
    final groups = <String, _Group>{};
    for (final p in proposals) {
      final key = _groupKey(p.buildingId, p.numberKey);
      if (known.contains(key) || RoomNumbers.normalize(p.number) == null) {
        continue;
      }
      groups
          .putIfAbsent(key, () => _Group(p.buildingId))
          .add(p.number, p.occurrences, p.examples);
    }
    return _finish(groups.values, existing);
  }

  static String _groupKey(String buildingId, String numberKey) =>
      '$buildingId\u0000$numberKey';

  static List<RoomProposal> _finish(
    Iterable<_Group> groups,
    Iterable<Room> existing,
  ) {
    final usedIds = {for (final room in existing) room.id};
    final sorted = groups.toList()
      ..sort((a, b) {
        final byBuilding = a.buildingId.compareTo(b.buildingId);
        if (byBuilding != 0) return byBuilding;
        return RoomNumber.parse(a.number).compareTo(RoomNumber.parse(b.number));
      });
    return [
      for (final group in sorted)
        RoomProposal(
          buildingId: group.buildingId,
          number: group.number,
          suggestedId: _uniqueId(group.buildingId, group.number, usedIds),
          occurrences: group.occurrences,
          examples: group.examples,
        ),
    ];
  }

  static final RegExp _idUnsafe = RegExp(r'[^a-z0-9]+');

  static String _uniqueId(String buildingId, String number, Set<String> used) {
    var base = '$buildingId-$number'
        .toLowerCase()
        .replaceAll(_idUnsafe, '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) base = 'room';
    var id = base;
    for (var n = 2; used.contains(id); n++) {
      id = '$base-$n';
    }
    used.add(id);
    return id;
  }
}

final class _Group {
  _Group(this.buildingId);

  final String buildingId;
  final Map<String, int> _spellings = {};
  final List<String> examples = [];
  int occurrences = 0;

  void add(String number, int count, Iterable<String> texts) {
    _spellings[number] = (_spellings[number] ?? 0) + count;
    occurrences += count;
    for (final text in texts) {
      if (examples.length < RoomProposal.maxExamples &&
          !examples.contains(text)) {
        examples.add(text);
      }
    }
  }

  String get number {
    final entries = _spellings.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
    return entries.first.key;
  }
}
