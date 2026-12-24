import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../model/campus.dart';
import '../model/settings/matching_settings.dart';
import 'match_result.dart';
import 'match_text.dart';

/// Which spelling of a building a [BuildingResolution] matched, and how.
///
/// The exact kinds are listed in order of precedence: when one text equals
/// several spellings of a building, the first kind here is reported.
enum BuildingMatchKind {
  /// The text equals the building's acronym.
  acronym,

  /// The text equals the building's full name.
  name,

  /// The text equals the building's ID.
  id,

  /// The text equals one of `Building.aliases`.
  alias,

  /// The text equals an entry of `MatchingSettings.aliases`.
  aliasTable,

  /// The text begins with a spelling of the building, such as
  /// `Science Hall - 124` for `Science Hall`.
  startsWithName,

  /// The text is the start of a spelling, such as `Kestrel` for
  /// `Kestrel Business Building`, or equals it apart from generic words
  /// such as `Hall`.
  partOfName,

  /// The text contains a spelling after other words.
  containsName,

  /// The text resembles a spelling: a small edit distance, shared words, or
  /// an abbreviation.
  fuzzy,

  /// The text matches spellings of more than one building equally well.
  ambiguous,

  /// Nothing matched.
  none;

  /// Whether this kind is an exact match of a spelling.
  bool get isExact => index <= aliasTable.index;
}

/// The building a piece of text names, with how it was found.
@immutable
final class BuildingResolution {
  /// Creates a resolution.
  BuildingResolution({
    required this.input,
    this.building,
    required this.confidence,
    required this.kind,
    this.spelling,
    List<MatchCandidate> candidates = const [],
  }) : candidates = List.unmodifiable(candidates);

  /// The text that was resolved.
  final String input;

  /// The building, or `null` when none matched or several matched equally.
  final Building? building;

  /// How sure the match is: high for exact spellings, medium for prefix
  /// and contained names, low for fuzzy and ambiguous matches.
  final MatchConfidence confidence;

  /// How it matched.
  final BuildingMatchKind kind;

  /// The spelling that matched, as configured, such as `Science Hall`.
  final String? spelling;

  /// Other buildings the text could mean, best first. For low-confidence
  /// results this includes [building] itself.
  final List<MatchCandidate> candidates;

  /// Whether a single building was found.
  bool get isResolved => building != null;

  /// A plain statement of what matched, such as
  /// `"SCI" is the acronym of Science Hall.`
  String get explanation {
    final b = building;
    final quoted = '"$input"';
    final spelled = '"$spelling"';
    return switch (kind) {
      BuildingMatchKind.id => '$quoted is the ID of ${b!.name}.',
      BuildingMatchKind.acronym => '$quoted is the acronym of ${b!.name}.',
      BuildingMatchKind.name => '$quoted is the name of ${b!.name}.',
      BuildingMatchKind.alias => '$quoted is an alias of ${b!.name}.',
      BuildingMatchKind.aliasTable =>
        '$quoted is in the alias table for ${b!.name}.',
      BuildingMatchKind.startsWithName =>
        '$quoted begins with $spelled, a spelling of ${b!.name}.',
      BuildingMatchKind.partOfName =>
        '$quoted is part of $spelled, a spelling of ${b!.name}.',
      BuildingMatchKind.containsName =>
        '$quoted contains $spelled, a spelling of ${b!.name}.',
      BuildingMatchKind.fuzzy =>
        '$quoted resembles $spelled, a spelling of ${b!.name}.',
      BuildingMatchKind.ambiguous =>
        '$quoted matches ${candidates.length} buildings equally well.',
      BuildingMatchKind.none => '$quoted matches no building.',
    };
  }

  @override
  String toString() =>
      'BuildingResolution("$input" -> ${building?.id ?? '-'}, '
      '${kind.name}, ${confidence.name})';
}

/// Resolves a building code or name to a [Building].
///
/// Each building is known by its ID, acronym, name, `Building.aliases` and
/// any [AliasEntry] for it. Text is compared on [MatchText.key], so case,
/// spaces and punctuation do not matter. It tries, in order:
///
/// 1. **Exact** (high confidence): the text equals a spelling. When
///    spellings of two buildings collide, an acronym, name or ID beats an
///    alias; otherwise the result is ambiguous.
/// 2. **Partial** (medium): the text begins with a spelling's words
///    (`Science Hall - 124`), is the start of one (`Kestrel` for
///    `Kestrel Business Building`), equals one apart from generic words
///    such as `Hall` ([MatchText.genericWords]), or contains a spelling of
///    at least 4 characters after other words. The longest spelling wins.
/// 3. **Fuzzy** (low, with candidates): for text and spellings of at least
///    4 characters, an edit distance of 1 (2 from 8 characters), at least
///    half the non-generic words shared, or an abbreviation (`PerfArts`
///    for `Performing Arts Center`).
///
/// A tie between buildings at the best step gives an ambiguous result:
/// low confidence, no building, and every tied building as a candidate.
final class BuildingResolver {
  /// Creates a resolver over [buildings]. [aliases] whose building is not
  /// in [buildings] are ignored.
  BuildingResolver(
    Iterable<Building> buildings, {
    Iterable<AliasEntry> aliases = const [],
  }) {
    for (final b in buildings) {
      if (_byId.containsKey(b.id)) continue;
      _byId[b.id] = b;
      _add(b, b.id, BuildingMatchKind.id);
      if (b.acronym case final acronym?) {
        _add(b, acronym, BuildingMatchKind.acronym);
      }
      _add(b, b.name, BuildingMatchKind.name);
      for (final alias in b.aliases) {
        _add(b, alias, BuildingMatchKind.alias);
      }
    }
    for (final entry in aliases) {
      final b = _byId[entry.buildingId];
      if (b != null) _add(b, entry.alias, BuildingMatchKind.aliasTable);
    }
  }

  final Map<String, Building> _byId = {};
  final List<_Spelling> _spellings = [];
  final Map<String, List<_Spelling>> _byKey = {};
  final Map<String, BuildingResolution> _cache = {};

  void _add(Building b, String text, BuildingMatchKind kind) {
    final spelling = _Spelling(b, text, kind);
    if (spelling.key.isEmpty) return;
    _spellings.add(spelling);
    _byKey.putIfAbsent(spelling.key, () => []).add(spelling);
  }

  /// The building with [id], or `null`.
  Building? byId(String id) => _byId[id];

  /// Every building, in the order given.
  Iterable<Building> get buildings => _byId.values;

  /// Resolves [text], a building code or name, possibly followed by more
  /// words. Results are cached per text.
  BuildingResolution resolve(String text) =>
      _cache[text] ??= _resolve(text.trim());

  BuildingResolution _resolve(String input) {
    final key = MatchText.key(input);
    if (key.isEmpty) {
      return BuildingResolution(
        input: input,
        confidence: MatchConfidence.none,
        kind: BuildingMatchKind.none,
      );
    }
    return _exact(input, key) ??
        _partial(input, key) ??
        _fuzzy(input, key) ??
        BuildingResolution(
          input: input,
          confidence: MatchConfidence.none,
          kind: BuildingMatchKind.none,
        );
  }

  BuildingResolution? _exact(String input, String key) {
    final hits = _byKey[key];
    if (hits == null) return null;
    var best = _bestPerBuilding(hits, (s) => -s.kind.index.toDouble());
    if (best.length > 1) {
      final primary = [
        for (final s in best)
          if (s.kind.index <= BuildingMatchKind.id.index) s,
      ];
      if (primary.length == 1) best = primary;
    }
    if (best.length > 1) {
      return _ambiguous(input, [
        for (final s in best)
          MatchCandidate(
            buildingId: s.building.id,
            score: 1,
            reason: '"$input" is a spelling of ${s.building.name}.',
          ),
      ]);
    }
    final s = best.single;
    return BuildingResolution(
      input: input,
      building: s.building,
      confidence: MatchConfidence.high,
      kind: s.kind,
      spelling: s.text,
    );
  }

  BuildingResolution? _partial(String input, String key) {
    final tokens = MatchText.tokens(input);
    final core = MatchText.coreTokens(input);
    if (core.isEmpty) return null;
    final hits = <({_Spelling s, BuildingMatchKind kind, double score})>[];
    for (final s in _spellings) {
      if (s.tokens.length < tokens.length && _startsWith(tokens, s.tokens)) {
        hits.add((
          s: s,
          kind: BuildingMatchKind.startsWithName,
          score: s.key.length.toDouble(),
        ));
      } else if (key.length >= 3 &&
          tokens.length < s.tokens.length &&
          _startsWith(s.tokens, tokens)) {
        hits.add((
          s: s,
          kind: BuildingMatchKind.partOfName,
          score: key.length.toDouble(),
        ));
      } else if (s.core.isNotEmpty && _listEquals(core, s.core)) {
        hits.add((
          s: s,
          kind: BuildingMatchKind.partOfName,
          score: s.core.join().length.toDouble(),
        ));
      } else if (s.key.length >= 4 && _containsAfterStart(tokens, s.tokens)) {
        hits.add((
          s: s,
          kind: BuildingMatchKind.containsName,
          score: s.key.length.toDouble(),
        ));
      }
    }
    if (hits.isEmpty) return null;
    hits.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.s.kind.index - b.s.kind.index;
    });
    final top = hits.first.score;
    final tied = {
      for (final h in hits)
        if (h.score == top) h.s.building.id,
    };
    final candidates = _candidates(
      hits.map((h) => (h.s, h.score / math.max(top, 1), _reason(input, h))),
    );
    if (tied.length > 1) {
      return _ambiguous(input, [
        for (final c in candidates)
          if (tied.contains(c.buildingId)) c,
      ]);
    }
    final best = hits.first;
    return BuildingResolution(
      input: input,
      building: best.s.building,
      confidence: MatchConfidence.medium,
      kind: best.kind,
      spelling: best.s.text,
      candidates: candidates.length > 1 ? candidates : const [],
    );
  }

  static String _reason(
    String input,
    ({_Spelling s, BuildingMatchKind kind, double score}) hit,
  ) => switch (hit.kind) {
    BuildingMatchKind.startsWithName =>
      '"$input" begins with "${hit.s.text}" (${hit.s.building.name}).',
    BuildingMatchKind.containsName =>
      '"$input" contains "${hit.s.text}" (${hit.s.building.name}).',
    _ => '"$input" is part of "${hit.s.text}" (${hit.s.building.name}).',
  };

  BuildingResolution? _fuzzy(String input, String key) {
    if (key.length < 4) return null;
    final core = MatchText.coreTokens(input).toSet();
    // Text made only of generic words, such as "Hall", names no building;
    // it would otherwise resemble every "... Hall".
    if (core.isEmpty) return null;
    final scored = <(_Spelling, double, String)>[];
    for (final s in _spellings) {
      if (s.key.length < 4) continue;
      var score = 0.0;
      final longest = math.max(key.length, s.key.length);
      final limit = longest >= 8 ? 2 : 1;
      final distance = _editDistance(key, s.key, limit);
      if (distance <= limit) {
        score = math.max(score, 1 - distance / longest);
      }
      if (core.isNotEmpty && s.core.isNotEmpty) {
        final shared = core.intersection(s.core.toSet()).length;
        final union = core.union(s.core.toSet()).length;
        final overlap = shared / union;
        if (overlap >= 0.5) score = math.max(score, 0.9 * overlap);
      }
      if (key.length < s.key.length && _isAbbreviation(key, s.key)) {
        score = math.max(score, 0.4 + 0.4 * key.length / s.key.length);
      }
      if (score > 0) {
        scored.add((
          s,
          score,
          '"$input" resembles "${s.text}" (${s.building.name}).',
        ));
      }
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) {
      final byScore = b.$2.compareTo(a.$2);
      return byScore != 0 ? byScore : a.$1.kind.index - b.$1.kind.index;
    });
    final candidates = _candidates(scored);
    final top = scored.first.$2;
    final tied = {
      for (final (s, score, _) in scored)
        if (score == top) s.building.id,
    };
    if (tied.length > 1) {
      return _ambiguous(input, candidates);
    }
    return BuildingResolution(
      input: input,
      building: scored.first.$1.building,
      confidence: MatchConfidence.low,
      kind: BuildingMatchKind.fuzzy,
      spelling: scored.first.$1.text,
      candidates: candidates,
    );
  }

  BuildingResolution _ambiguous(
    String input,
    List<MatchCandidate> candidates,
  ) => BuildingResolution(
    input: input,
    confidence: MatchConfidence.low,
    kind: BuildingMatchKind.ambiguous,
    candidates: candidates,
  );

  /// One candidate per building, keeping each building's best score, best
  /// first, at most five.
  static List<MatchCandidate> _candidates(
    Iterable<(_Spelling, double, String)> scored,
  ) {
    final best = <String, MatchCandidate>{};
    for (final (s, score, reason) in scored) {
      final current = best[s.building.id];
      if (current == null || score > current.score) {
        best[s.building.id] = MatchCandidate(
          buildingId: s.building.id,
          score: double.parse(score.toStringAsFixed(3)),
          reason: reason,
        );
      }
    }
    final list = best.values.toList()
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        return byScore != 0 ? byScore : a.buildingId.compareTo(b.buildingId);
      });
    return list.take(5).toList();
  }

  /// The highest-[rank]ed spelling of each building among [hits].
  static List<_Spelling> _bestPerBuilding(
    List<_Spelling> hits,
    double Function(_Spelling) rank,
  ) {
    final perBuilding = <String, _Spelling>{};
    for (final s in hits) {
      final current = perBuilding[s.building.id];
      if (current == null || rank(s) > rank(current)) {
        perBuilding[s.building.id] = s;
      }
    }
    return perBuilding.values.toList();
  }

  static bool _startsWith(List<String> list, List<String> prefix) {
    if (prefix.isEmpty || prefix.length > list.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (list[i] != prefix[i]) return false;
    }
    return true;
  }

  static bool _containsAfterStart(List<String> list, List<String> part) {
    if (part.isEmpty) return false;
    for (var start = 1; start + part.length <= list.length; start++) {
      var ok = true;
      for (var i = 0; i < part.length && ok; i++) {
        ok = list[start + i] == part[i];
      }
      if (ok) return true;
    }
    return false;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Whether [short] abbreviates [long]: same first letter, and every letter
  /// of [short] appears in [long] in order.
  static bool _isAbbreviation(String short, String long) {
    if (short.length < 3 || short[0] != long[0]) return false;
    var j = 0;
    for (var i = 0; i < long.length && j < short.length; i++) {
      if (long[i] == short[j]) j++;
    }
    return j == short.length;
  }

  /// Optimal string alignment distance (Levenshtein plus adjacent swaps),
  /// or `limit + 1` once it is certain to exceed [limit].
  static int _editDistance(String a, String b, int limit) {
    if ((a.length - b.length).abs() > limit) return limit + 1;
    final rows = List.generate(
      a.length + 1,
      (i) => List<int>.filled(b.length + 1, 0),
    );
    for (var i = 0; i <= a.length; i++) {
      rows[i][0] = i;
    }
    for (var j = 0; j <= b.length; j++) {
      rows[0][j] = j;
    }
    for (var i = 1; i <= a.length; i++) {
      var rowMin = limit + 1;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var value = math.min(
          math.min(rows[i - 1][j] + 1, rows[i][j - 1] + 1),
          rows[i - 1][j - 1] + cost,
        );
        if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
          value = math.min(value, rows[i - 2][j - 2] + 1);
        }
        rows[i][j] = value;
        rowMin = math.min(rowMin, value);
      }
      if (rowMin > limit) return limit + 1;
    }
    return rows[a.length][b.length];
  }
}

/// One way of writing a building's name.
final class _Spelling {
  _Spelling(this.building, this.text, this.kind)
    : key = MatchText.key(text),
      tokens = MatchText.tokens(text),
      core = MatchText.coreTokens(text);

  final Building building;
  final String text;
  final BuildingMatchKind kind;
  final String key;
  final List<String> tokens;
  final List<String> core;
}
