import '../model/app_config.dart';
import '../model/campus.dart';
import '../model/net_address.dart';
import '../model/room.dart';
import '../model/settings/matching_settings.dart';
import 'building_resolver.dart';
import 'match_result.dart';
import 'match_text.dart';

/// Reads the building and room capture groups of a [MatchPattern] match.
extension MatchPatternGroups on MatchPattern {
  /// The building and room text captured by [match].
  ///
  /// A group named `building` or `room` in the expression, such as
  /// `(?<building>[A-Z]+)`, takes precedence over [MatchPattern.buildingGroup]
  /// or [MatchPattern.roomGroup]. A group number beyond the expression's
  /// groups, or a group that did not take part in the match, gives `null`.
  ({String? building, String? room}) readGroups(RegExpMatch match) {
    String? read(String name, int number) {
      final String? text;
      if (match.groupNames.contains(name)) {
        text = match.namedGroup(name);
      } else if (number >= 1 && number <= match.groupCount) {
        text = match.group(number);
      } else {
        text = null;
      }
      final trimmed = text?.trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    }

    return (
      building: read('building', buildingGroup),
      room: read('room', roomGroup),
    );
  }
}

/// A [MatchPattern] whose expression did not compile, so the pipeline
/// skips it.
final class SkippedPattern {
  /// Creates a record of a skipped pattern.
  const SkippedPattern(this.pattern, this.message);

  /// The pattern.
  final MatchPattern pattern;

  /// Why it was skipped, from the regular-expression parser.
  final String message;

  @override
  String toString() => 'SkippedPattern(${pattern.id}: $message)';
}

/// Matches room names, hostnames and schedule locations to buildings and
/// rooms.
///
/// [match] runs this pipeline:
///
/// 1. **Normalize** the text with [MatchText.forPatterns].
/// 2. **Room aliases** (room names and locations only): text equal to one
///    of a room's `Room.aliases` matches that room with high confidence.
///    These are explicit user entries, so they run before patterns.
/// 3. **Patterns**: each enabled [MatchPattern] for the target, in order.
///    The building text goes to [BuildingResolver] (acronyms, names and the
///    alias table) and the room text is cleaned by [RoomNumbers]. When the
///    building text ends in a letter that does not resolve, the letter is
///    tried as the start of the room number, so `SCIB05` reads as `SCI`
///    room `B05`. Such a split keeps its confidence only when the room is
///    on record or the letter is `B`, `G` or `L` (basement, ground, lower);
///    otherwise it is low, so `AHU-12` does not quietly become room `U12`.
///    The first high-confidence result wins; otherwise the best result is
///    kept and the next pattern is tried.
/// 4. **Building name**: if no pattern gave a building with at least medium
///    confidence, the whole text goes to [BuildingResolver], so
///    `Science Hall Lobby` matches Science Hall without a room.
/// 5. **Subnet**: when an address is given and the text gave no building,
///    a building mapped in `MatchingSettings.subnetBuildings` is used
///    (longest prefix wins). When the text did give a building, the subnet
///    can confirm a low-confidence one (raised to medium), or contradict
///    a high-confidence one (lowered to medium, with the subnet's building
///    as a candidate).
/// 6. Otherwise the result has [MatchConfidence.none].
///
/// Manual assignment is the last resort, handled by the caller through the
/// review queue.
final class RoomMatcher {
  /// Creates a matcher over [buildings] and [rooms] with [settings].
  /// Patterns that do not compile are skipped and listed in
  /// [skippedPatterns].
  RoomMatcher({
    required Iterable<Building> buildings,
    Iterable<Room> rooms = const [],
    this.settings = const MatchingSettings(),
  }) : resolver = BuildingResolver(buildings, aliases: settings.aliases) {
    for (final room in rooms) {
      if (_roomsById.containsKey(room.id)) continue;
      _roomsById[room.id] = room;
      final byNumber = _roomsByBuilding.putIfAbsent(room.buildingId, () => {});
      byNumber.putIfAbsent(RoomNumbers.key(room.number), () => room);
      for (final alias in room.aliases) {
        final key = MatchText.key(alias);
        if (key.isEmpty) continue;
        final list = _roomAliases.putIfAbsent(key, () => []);
        if (!list.contains(room)) list.add(room);
      }
    }
    for (final pattern in settings.patterns) {
      if (!pattern.enabled) continue;
      try {
        final regex = RegExp(pattern.regex);
        _patterns.putIfAbsent(pattern.target, () => []).add((pattern, regex));
      } on FormatException catch (e) {
        _skipped.add(SkippedPattern(pattern, e.message));
      }
    }
    final mapped = <(Ipv4Cidr, Building, int)>[];
    for (final entry in settings.subnetBuildings) {
      final cidr = Ipv4Cidr.tryParse(entry.cidr);
      final building = resolver.byId(entry.buildingId);
      if (cidr != null && building != null) {
        mapped.add((cidr, building, mapped.length));
      }
    }
    // Longest prefix first, so the most specific subnet wins; equal
    // prefixes keep the configured order.
    mapped.sort((a, b) {
      final byPrefix = b.$1.prefixLength - a.$1.prefixLength;
      return byPrefix != 0 ? byPrefix : a.$3 - b.$3;
    });
    _subnets.addAll([
      for (final (cidr, building, _) in mapped) (cidr, building),
    ]);
  }

  /// Creates a matcher from a whole configuration.
  factory RoomMatcher.fromConfig(AppConfig config) => RoomMatcher(
    buildings: config.buildings,
    rooms: config.rooms,
    settings: config.settings.matching,
  );

  /// The settings the matcher was built from.
  final MatchingSettings settings;

  /// Resolves building codes and names.
  final BuildingResolver resolver;

  final Map<String, Room> _roomsById = {};
  final Map<String, Map<String, Room>> _roomsByBuilding = {};
  final Map<String, List<Room>> _roomAliases = {};
  final Map<MatchTarget, List<(MatchPattern, RegExp)>> _patterns = {};
  final List<SkippedPattern> _skipped = [];
  final List<(Ipv4Cidr, Building)> _subnets = [];

  /// Enabled patterns whose expression did not compile.
  List<SkippedPattern> get skippedPatterns => List.unmodifiable(_skipped);

  /// Every room, in the order given.
  Iterable<Room> get rooms => _roomsById.values;

  /// The room with [id], or `null`.
  Room? roomById(String id) => _roomsById[id];

  /// The room numbered [number] in building [buildingId], compared with
  /// [RoomNumbers.key], or `null`.
  Room? findRoom(String buildingId, String number) =>
      _roomsByBuilding[buildingId]?[RoomNumbers.key(number)];

  /// The building whose mapped subnet contains [ip], with that subnet, or
  /// `null`.
  (Ipv4Cidr, Building)? subnetFor(String? ip) {
    final value = Ipv4.parse(ip);
    if (value == null) return null;
    for (final entry in _subnets) {
      if (entry.$1.containsValue(value)) return entry;
    }
    return null;
  }

  /// A copy of this matcher that uses [patterns] instead of the configured
  /// ones, for testing a pattern against the real buildings and rooms.
  RoomMatcher withPatterns(List<MatchPattern> patterns) => RoomMatcher(
    buildings: resolver.buildings,
    rooms: rooms,
    settings: settings.copyWith(patterns: patterns),
  );

  /// Matches an address alone, through the subnet mappings. The result's
  /// [MatchResult.text] is [ip] and its target is [MatchTarget.hostname].
  MatchResult matchAddress(String ip) {
    final subnet = subnetFor(ip);
    if (subnet == null) {
      return MatchResult.none(
        ip,
        MatchTarget.hostname,
        'Address $ip is in no mapped subnet.',
      );
    }
    final (cidr, building) = subnet;
    return MatchResult(
      text: ip,
      target: MatchTarget.hostname,
      buildingId: building.id,
      confidence: MatchConfidence.medium,
      method: MatchMethod.subnet,
      explanation: 'Address $ip is in $cidr, mapped to ${building.name}.',
    );
  }

  /// Matches [text] of kind [target] to a building and room. [ip], when
  /// given, enables the subnet step; see [RoomMatcher].
  MatchResult match(String text, MatchTarget target, {String? ip}) {
    final tidy = MatchText.forPatterns(text, target);
    final outcome = tidy.isEmpty
        ? const _TextOutcome()
        : _matchText(text, tidy, target);
    final best = outcome.best;
    final subnet = subnetFor(ip);
    if (subnet == null) {
      if (best != null) return best;
      final facts = [
        tidy.isEmpty
            ? 'The text is empty.'
            : outcome.noMatchFacts(text, target),
        if (ip != null) 'Address $ip is in no mapped subnet.',
      ];
      return MatchResult.none(
        text,
        target,
        facts.join(' '),
        roomNumber: outcome.roomOnly,
      );
    }
    final (cidr, building) = subnet;
    final subnetFact = 'Address $ip is in $cidr, mapped to ${building.name}.';

    if (best != null && best.buildingId != null) {
      if (best.buildingId == building.id) {
        if (best.confidence != MatchConfidence.low) return best;
        // The subnet confirms the building, not a room number read from a
        // doubtful split such as "AHU-12", so that stays low.
        final roomInDoubt = _doubtfulSplits[best] ?? false;
        return best.copyWith(
          confidence: roomInDoubt
              ? MatchConfidence.low
              : MatchConfidence.medium,
          explanation: '${best.explanation} $subnetFact',
        );
      }
      return best.copyWith(
        confidence: best.confidence == MatchConfidence.high
            ? MatchConfidence.medium
            : best.confidence,
        explanation: '${best.explanation} $subnetFact',
        candidates: [
          ...best.candidates.where((c) => c.buildingId != building.id),
          _candidate(building, best.roomNumber, 0.5, subnetFact),
        ],
      );
    }

    if (best != null) {
      // Ambiguous: the subnet may pick one of the tied buildings.
      for (final c in best.candidates) {
        if (c.buildingId != building.id) continue;
        final room = c.roomId == null ? null : roomById(c.roomId!);
        return best.copyWith(
          buildingId: building.id,
          roomId: room?.id,
          roomNumber: room?.number,
          confidence: MatchConfidence.medium,
          explanation: '${best.explanation} $subnetFact',
        );
      }
    }

    final roomNumber = outcome.roomOnly;
    final room = roomNumber == null ? null : findRoom(building.id, roomNumber);
    final facts = [
      if (tidy.isNotEmpty) outcome.noMatchFacts(text, target),
      subnetFact,
      if (roomNumber != null) _roomFact(building, roomNumber, room),
    ];
    return MatchResult(
      text: text,
      target: target,
      buildingId: building.id,
      roomNumber: room?.number ?? roomNumber,
      roomId: room?.id,
      confidence: roomNumber == null
          ? MatchConfidence.medium
          : MatchConfidence.low,
      method: MatchMethod.subnet,
      explanation: facts.join(' '),
      candidates: best?.candidates ?? const [],
    );
  }

  _TextOutcome _matchText(String text, String tidy, MatchTarget target) {
    MatchResult? best;
    String? roomOnly;
    String? roomOnlyPattern;

    void consider(MatchResult result) {
      if (best == null || result.strength > best!.strength) best = result;
    }

    if (target != MatchTarget.hostname) {
      final aliasResult = _roomAlias(text, tidy, target);
      if (aliasResult != null) {
        if (aliasResult.confidence == MatchConfidence.high) {
          return _TextOutcome(best: aliasResult);
        }
        consider(aliasResult);
      }
    }

    // Text that is only a room number, such as "B05" or "Room 124", names
    // no building. Patterns are skipped: one could misread the letter of
    // "B05" as a building code "B".
    if (best == null) {
      if (_bareRoom.firstMatch(tidy) case final bare?) {
        return _TextOutcome(
          roomOnly: RoomNumbers.normalize(bare[1]),
          bareRoom: true,
        );
      }
    }

    for (final (pattern, regex)
        in _patterns[target] ?? const <(MatchPattern, RegExp)>[]) {
      final match = regex.firstMatch(tidy);
      if (match == null) continue;
      final groups = pattern.readGroups(match);
      final result = _fromPattern(text, tidy, target, pattern, groups);
      if (result == null) {
        if (groups.room != null && roomOnly == null) {
          roomOnly = RoomNumbers.normalize(groups.room);
          roomOnlyPattern = pattern.id;
        }
        continue;
      }
      if (result.confidence == MatchConfidence.high) {
        return _TextOutcome(best: result);
      }
      consider(result);
    }

    if (best == null || !best!.confidence.isAtLeast(MatchConfidence.medium)) {
      // For a hostname only the host label counts: domain labels such as
      // "library" in "printer7.library.example.edu" name a network zone,
      // not the building the device is in.
      final whole = resolver.resolve(
        target == MatchTarget.hostname ? tidy.split('.').first : tidy,
      );
      if (whole.confidence != MatchConfidence.none) {
        consider(
          MatchResult(
            text: text,
            target: target,
            buildingId: whole.building?.id,
            confidence: whole.confidence,
            method: MatchMethod.alias,
            explanation:
                '${whole.explanation} The text gives no room number '
                'that a pattern could read.',
            candidates: whole.candidates,
          ),
        );
      }
    }
    return _TextOutcome(
      best: best,
      roomOnly: roomOnly,
      roomOnlyPattern: roomOnlyPattern,
    );
  }

  MatchResult? _roomAlias(String text, String tidy, MatchTarget target) {
    final hits = _roomAliases[MatchText.key(tidy)];
    if (hits == null || hits.isEmpty) return null;
    if (hits.length == 1) {
      final room = hits.single;
      final building = resolver.byId(room.buildingId);
      return MatchResult(
        text: text,
        target: target,
        buildingId: room.buildingId,
        roomNumber: room.number,
        roomId: room.id,
        confidence: MatchConfidence.high,
        method: MatchMethod.alias,
        explanation:
            '"$text" is an alias of room ${room.number} in '
            '${building?.name ?? room.buildingId}.',
      );
    }
    return MatchResult(
      text: text,
      target: target,
      confidence: MatchConfidence.low,
      method: MatchMethod.alias,
      explanation: '"$text" is an alias of ${hits.length} rooms.',
      candidates: [
        for (final room in hits)
          MatchCandidate(
            buildingId: room.buildingId,
            roomId: room.id,
            score: 1,
            reason: '"$text" is an alias of room ${room.number}.',
          ),
      ],
    );
  }

  /// The result of one pattern match, or `null` when its building text
  /// matched no building at all.
  MatchResult? _fromPattern(
    String text,
    String tidy,
    MatchTarget target,
    MatchPattern pattern,
    ({String? building, String? room}) groups,
  ) {
    var buildingText = groups.building;
    var roomText = groups.room;
    if (buildingText == null) return null;
    final read = roomText == null
        ? 'Pattern "${pattern.id}" read building "$buildingText" from '
              '"$tidy".'
        : 'Pattern "${pattern.id}" read building "$buildingText" and room '
              '"$roomText" from "$tidy".';
    final facts = [read];

    var resolution = resolver.resolve(buildingText);
    var split = false;
    if (!resolution.confidence.isAtLeast(MatchConfidence.medium) &&
        roomText != null &&
        _canSplit(buildingText, roomText)) {
      final shorter = buildingText.substring(0, buildingText.length - 1);
      final shorterResolution = resolver.resolve(shorter);
      if (shorterResolution.confidence.isAtLeast(MatchConfidence.medium)) {
        roomText = buildingText.substring(buildingText.length - 1) + roomText;
        buildingText = shorter;
        resolution = shorterResolution;
        split = true;
        facts.add(
          'Read as building "$buildingText" and room "$roomText", since '
          '"${groups.building}" matches no building.',
        );
      }
    }
    final roomNumber = RoomNumbers.normalize(roomText);
    facts.add(resolution.explanation);

    final building = resolution.building;
    if (building == null) {
      if (resolution.kind != BuildingMatchKind.ambiguous) return null;
      return MatchResult(
        text: text,
        target: target,
        roomNumber: roomNumber,
        confidence: MatchConfidence.low,
        method: MatchMethod.pattern,
        patternId: pattern.id,
        explanation: facts.join(' '),
        candidates: _withRooms(resolution.candidates, roomNumber),
      );
    }

    final room = roomNumber == null ? null : findRoom(building.id, roomNumber);
    facts.add(
      roomNumber == null
          ? 'The pattern gives no room number.'
          : _roomFact(building, roomNumber, room),
    );
    var confidence = resolution.confidence;
    final roomInDoubt =
        split && room == null && !_floorLetters.contains(roomText![0]);
    if (roomInDoubt) {
      // "AHU-12" would read as "AH" room "U12": only trust a split that
      // finds a room on record or starts with a usual floor letter.
      confidence = MatchConfidence.low;
    }
    final result = MatchResult(
      text: text,
      target: target,
      buildingId: building.id,
      roomNumber: room?.number ?? roomNumber,
      roomId: room?.id,
      confidence: confidence,
      method: MatchMethod.pattern,
      patternId: pattern.id,
      explanation: facts.join(' '),
      candidates: _withRooms(resolution.candidates, roomNumber),
    );
    if (roomInDoubt) _doubtfulSplits[result] = true;
    return result;
  }

  /// Results whose room number came from a doubtful split; see
  /// [_fromPattern]. A subnet that confirms their building does not raise
  /// them.
  final Expando<bool> _doubtfulSplits = Expando('doubtful split');

  /// Text that is only a room number, with an optional `ROOM`, `RM` or `#`.
  static final RegExp _bareRoom = RegExp(
    r'^(?:(?:ROOM|RM)\.? ?)?#? ?([A-Z]?[0-9]+[A-Z]?)$',
  );

  /// Letters that commonly start a room number: basement, ground, lower.
  static const Set<String> _floorLetters = {'B', 'G', 'L'};

  static final RegExp _endsWithLetter = RegExp(r'[A-Z]{2,}$');
  static final RegExp _startsWithDigit = RegExp(r'^[0-9]');

  /// Whether the building text's last letter could start the room number,
  /// as in `SCIB05`.
  static bool _canSplit(String building, String room) =>
      _endsWithLetter.hasMatch(building.toUpperCase()) &&
      _startsWithDigit.hasMatch(room);

  List<MatchCandidate> _withRooms(
    List<MatchCandidate> candidates,
    String? roomNumber,
  ) {
    if (roomNumber == null) return candidates;
    return [
      for (final c in candidates)
        MatchCandidate(
          buildingId: c.buildingId,
          roomId: c.roomId ?? findRoom(c.buildingId, roomNumber)?.id,
          score: c.score,
          reason: c.reason,
        ),
    ];
  }

  MatchCandidate _candidate(
    Building building,
    String? roomNumber,
    double score,
    String reason,
  ) => MatchCandidate(
    buildingId: building.id,
    roomId: roomNumber == null ? null : findRoom(building.id, roomNumber)?.id,
    score: score,
    reason: reason,
  );

  static String _roomFact(Building building, String number, Room? room) =>
      room != null
      ? 'Room ${room.number} of ${building.name} is on record.'
      : 'No room $number is on record for ${building.name}.';
}

/// What the text steps of the pipeline found.
final class _TextOutcome {
  const _TextOutcome({
    this.best,
    this.roomOnly,
    this.roomOnlyPattern,
    this.bareRoom = false,
  });

  /// The best result with a building, room or candidates.
  final MatchResult? best;

  /// A room number a pattern read when its building text matched nothing.
  final String? roomOnly;

  /// The pattern that read [roomOnly].
  final String? roomOnlyPattern;

  /// Whether the text is only a room number, which gave [roomOnly].
  final bool bareRoom;

  /// Facts for a result where the text gave no building.
  String noMatchFacts(String text, MatchTarget target) {
    if (best case final best?) return best.explanation;
    if (bareRoom) {
      return '"$text" is room number $roomOnly with no building.';
    }
    if (roomOnly != null) {
      return 'Pattern "$roomOnlyPattern" read room "$roomOnly" from "$text", '
          'but its building text matches no building.';
    }
    return 'No pattern for ${_targetLabel(target)} matched "$text", and it '
        'contains no building name or room alias.';
  }

  static String _targetLabel(MatchTarget target) => switch (target) {
    MatchTarget.roomName => 'room names',
    MatchTarget.hostname => 'hostnames',
    MatchTarget.location => 'schedule locations',
  };
}
