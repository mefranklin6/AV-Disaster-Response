import '../model/room.dart';
import '../model/settings/matching_settings.dart';

/// Text normalization shared by every step of the matching pipeline.
///
/// The pipeline uses two forms of the same text:
///
/// 1. The **pattern form** ([forPatterns]) is what [MatchPattern] regexes
///    run on. It is upper-case and trimmed, with runs of whitespace
///    collapsed to one space. For room names and schedule locations,
///    underscores also become spaces (`Science_Hall_124` reads as
///    `SCIENCE HALL 124`). Hyphens and periods are kept for every target, so
///    a pattern can tell `SCI B05` (building `SCI`, basement room `B05`)
///    from `SCIB05`, and a hostname pattern can stop at the first `-` or `.`
///    of `SCI-124-CP1.AV.EXAMPLE.EDU`. Hostnames keep underscores too, and
///    lose a trailing root dot.
/// 2. The **comparison key** ([key]) is what building spellings and room
///    aliases are compared on. It is upper-case with everything except `A-Z`
///    and `0-9` removed (spaces, hyphens, underscores, periods, `&` and other
///    punctuation), so `Science Hall`, `SCIENCE-HALL` and `science_hall`
///    compare equal.
///
/// Room numbers are compared with [RoomNumbers.key] instead.
abstract final class MatchText {
  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _notAlnum = RegExp(r'[^A-Z0-9]+');

  /// The pattern form of [text] for [target]; see [MatchText].
  static String forPatterns(String text, MatchTarget target) {
    var upper = text.toUpperCase();
    if (target != MatchTarget.hostname) upper = upper.replaceAll('_', ' ');
    upper = upper.replaceAll(_whitespace, ' ').trim();
    if (target == MatchTarget.hostname) {
      while (upper.endsWith('.')) {
        upper = upper.substring(0, upper.length - 1);
      }
    }
    return upper;
  }

  /// The comparison key of [text]: upper-case `A-Z0-9` only.
  static String key(String text) =>
      text.toUpperCase().replaceAll(_notAlnum, '');

  /// The upper-case words of [text], split on anything that is not a letter
  /// or digit. `Arts & Humanities` gives `[ARTS, HUMANITIES]`.
  static List<String> tokens(String text) => [
    for (final token in text.toUpperCase().split(_notAlnum))
      if (token.isNotEmpty) token,
  ];

  /// Words that describe a kind of building rather than name one. They are
  /// ignored when comparing the remaining words of two names, so `Science`
  /// is close to `Science Hall`.
  static const Set<String> genericWords = {
    'AND',
    'BLDG',
    'BUILDING',
    'CENTER',
    'CENTRE',
    'COMPLEX',
    'CTR',
    'HALL',
    'HALLS',
    'OF',
    'THE',
  };

  /// [tokens] without [genericWords].
  static List<String> coreTokens(String text) => [
    for (final token in tokens(text))
      if (!genericWords.contains(token)) token,
  ];
}

/// Room-number normalization for matching.
///
/// [Room.number] is free text, so the pipeline compares room numbers by a
/// key that ignores how a source happens to print them:
///
/// - Case, spaces and a leading `#` are ignored.
/// - Leading zeros of the whole number are ignored, so `0124` and `124`
///   match, and the padded basement room `0B05` matches `B05`.
/// - Each digit run compares by value, so `B05` and `B5` match too.
/// - Letters are kept, so `124A` stays distinct from `124` and `124B`.
///
/// The key is consistent with [RoomNumber] ordering: two numbers with the
/// same key also compare equal by [RoomNumber.compareTo] apart from
/// zero-padding.
abstract final class RoomNumbers {
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _leadingZeros = RegExp(r'^0+(?=[0-9A-Z])');
  static final RegExp _run = RegExp(r'[A-Z]+|[0-9]+');

  /// Cleans [raw] for display and storage: upper-case, no spaces, no leading
  /// `#`, no leading zeros. Returns `null` when nothing is left.
  ///
  /// `0124` gives `124`, `#12a` gives `12A`, `0B05` gives `B05`.
  static String? normalize(String? raw) {
    if (raw == null) return null;
    var text = raw.toUpperCase().replaceAll(_spaces, '');
    while (text.startsWith('#')) {
      text = text.substring(1);
    }
    text = text.replaceFirst(_leadingZeros, '');
    return text.isEmpty ? null : text;
  }

  /// The comparison key of [raw]; see [RoomNumbers]. Text that
  /// [RoomNumber] cannot parse (no digits, or odd characters) keys on its
  /// normalized form.
  static String key(String raw) {
    final normalized = normalize(raw) ?? '';
    if (!RoomNumber.parse(normalized).isParsed) return normalized;
    return [
      for (final match in _run.allMatches(normalized))
        int.tryParse(match[0]!)?.toString() ?? match[0]!,
    ].join('.');
  }

  /// Whether [a] and [b] name the same room number.
  static bool same(String a, String b) => key(a) == key(b);
}
