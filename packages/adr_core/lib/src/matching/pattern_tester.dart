import 'package:meta/meta.dart';

import '../model/settings/matching_settings.dart';
import '../model/validation.dart';
import 'match_result.dart';
import 'match_text.dart';
import 'room_matcher.dart';

/// What one [MatchPattern] made of one sample, for the live tester.
@immutable
final class PatternSampleResult {
  /// Creates a sample result.
  const PatternSampleResult({
    required this.input,
    required this.normalized,
    required this.matched,
    this.building,
    this.room,
    this.result,
    this.error,
  });

  /// The sample as typed.
  final String input;

  /// The text the expression ran on; see [MatchText.forPatterns].
  final String normalized;

  /// Whether the expression matched.
  final bool matched;

  /// The building text captured, or `null`.
  final String? building;

  /// The room text captured, cleaned by [RoomNumbers.normalize], or `null`.
  final String? room;

  /// The full match against the configured buildings and rooms, using only
  /// this pattern, when the tester has a [RoomMatcher].
  final MatchResult? result;

  /// A problem with this sample, such as a capture group that did not take
  /// part in the match.
  final String? error;

  @override
  String toString() =>
      'PatternSampleResult("$input" -> ${building ?? '-'} ${room ?? '-'})';
}

/// The outcome of testing one pattern over samples.
@immutable
final class PatternTestReport {
  /// Creates a report.
  PatternTestReport({
    required this.pattern,
    this.error,
    List<ValidationIssue> issues = const [],
    List<PatternSampleResult> samples = const [],
  }) : issues = List.unmodifiable(issues),
       samples = List.unmodifiable(samples);

  /// The pattern tested.
  final MatchPattern pattern;

  /// The regular-expression parser's message when the expression does not
  /// compile; then [samples] is empty.
  final String? error;

  /// Every problem `MatchPattern.validate` finds.
  final List<ValidationIssue> issues;

  /// One result per sample, in order.
  final List<PatternSampleResult> samples;

  /// Whether the expression compiles.
  bool get compiles => error == null;

  /// How many samples the expression matched.
  int get matchedCount => samples.where((s) => s.matched).length;

  /// How many samples matched a building with at least medium confidence.
  int get resolvedCount => samples
      .where(
        (s) => s.result?.confidence.isAtLeast(MatchConfidence.medium) ?? false,
      )
      .length;
}

/// Runs a candidate [MatchPattern], or the whole pipeline, over sample
/// strings, for the settings screen's live pattern tester.
final class PatternTester {
  /// Creates a tester. With a [matcher], each sample is also matched
  /// against its buildings and rooms.
  const PatternTester([this.matcher]);

  /// The matcher whose buildings, rooms and aliases resolve samples.
  final RoomMatcher? matcher;

  /// Tests [pattern] over [samples]. The pattern is used even when it is
  /// disabled. A bad expression gives a report with [PatternTestReport.error]
  /// and no samples; it never throws.
  PatternTestReport testPattern(
    MatchPattern pattern,
    Iterable<String> samples,
  ) {
    final issues = pattern.validate();
    final RegExp regex;
    try {
      regex = RegExp(pattern.regex);
    } on FormatException catch (e) {
      return PatternTestReport(
        pattern: pattern,
        error: e.message,
        issues: issues,
      );
    }
    final scoped = matcher?.withPatterns([pattern.copyWith(enabled: true)]);
    return PatternTestReport(
      pattern: pattern,
      issues: issues,
      samples: [
        for (final sample in samples) _sample(pattern, regex, sample, scoped),
      ],
    );
  }

  PatternSampleResult _sample(
    MatchPattern pattern,
    RegExp regex,
    String input,
    RoomMatcher? scoped,
  ) {
    final normalized = MatchText.forPatterns(input, pattern.target);
    final match = regex.firstMatch(normalized);
    if (match == null) {
      return PatternSampleResult(
        input: input,
        normalized: normalized,
        matched: false,
        result: scoped?.match(input, pattern.target),
      );
    }
    final groups = pattern.readGroups(match);
    final problems = [
      if (groups.building == null)
        _missing('building', pattern.buildingGroup, match),
      if (groups.room == null) _missing('room', pattern.roomGroup, match),
    ];
    return PatternSampleResult(
      input: input,
      normalized: normalized,
      matched: true,
      building: groups.building,
      room: RoomNumbers.normalize(groups.room),
      result: scoped?.match(input, pattern.target),
      error: problems.isEmpty ? null : problems.join(' '),
    );
  }

  static String _missing(String what, int number, RegExpMatch match) {
    if (match.groupNames.contains(what)) {
      return 'The group named "$what" captured nothing.';
    }
    if (number > match.groupCount) {
      return 'The $what group is $number, but the expression has only '
          '${match.groupCount} capture groups.';
    }
    return 'The $what group ($number) captured nothing.';
  }

  /// Runs the whole pipeline of [matcher] over [samples] as [target].
  /// Returns an empty list when the tester has no matcher.
  List<MatchResult> testPipeline(Iterable<String> samples, MatchTarget target) {
    final m = matcher;
    if (m == null) return const [];
    return [for (final sample in samples) m.match(sample, target)];
  }
}
