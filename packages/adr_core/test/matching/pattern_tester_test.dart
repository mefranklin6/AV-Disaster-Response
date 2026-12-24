import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final tester = PatternTester(campusMatcher());

  test('a bad expression reports the parser message and no samples', () {
    final report = tester.testPattern(
      const MatchPattern(
        id: 'bad',
        regex: '([A-Z]+',
        target: MatchTarget.roomName,
      ),
      ['SCI 124'],
    );
    expect(report.compiles, isFalse);
    expect(report.error, isNotEmpty);
    expect(report.samples, isEmpty);
    expect(report.issues.map((i) => i.path), contains('regex'));
  });

  test('each sample shows its pattern form, groups and full match', () {
    final report = tester.testPattern(
      MatchingSettings.defaultPatterns.firstWhere(
        (p) => p.id == 'default-location',
      ),
      ['Science Hall - 0124', 'Sciense Hall 124', 'Lobby'],
    );
    expect(report.compiles, isTrue);
    expect(report.issues, isEmpty);
    expect(report.matchedCount, 2);
    expect(report.resolvedCount, 1);

    final first = report.samples[0];
    expect(first.normalized, 'SCIENCE HALL - 0124');
    expect(first.building, 'SCIENCE HALL');
    expect(first.room, '124');
    expect(first.result?.roomId, 'sci-124');
    expect(first.error, isNull);

    expect(report.samples[1].result?.confidence, MatchConfidence.low);

    final last = report.samples[2];
    expect(last.matched, isFalse);
    expect(last.building, isNull);
  });

  test('a group number beyond the expression is an error per sample', () {
    final report = tester.testPattern(
      const MatchPattern(
        id: 'one-group',
        regex: r'^([A-Z]+)',
        target: MatchTarget.roomName,
      ),
      ['SCI 124'],
    );
    expect(report.issues.map((i) => i.path), contains('roomGroup'));
    expect(report.samples.single.building, 'SCI');
    expect(
      report.samples.single.error,
      'The room group is 2, but the expression has only 1 capture groups.',
    );
  });

  test('an optional group that captured nothing is an error', () {
    final report = tester.testPattern(
      const MatchPattern(
        id: 'optional',
        regex: r'^([A-Z]+)(?: (\d+))?$',
        target: MatchTarget.roomName,
      ),
      ['SCI'],
    );
    expect(report.samples.single.error, 'The room group (2) captured nothing.');
  });

  test('named groups are read by name', () {
    final report = tester.testPattern(
      const MatchPattern(
        id: 'named',
        regex: r'^R(?<room>\d+)-(?<building>[A-Z]+)$',
        target: MatchTarget.roomName,
      ),
      ['r124-sci'],
    );
    final sample = report.samples.single;
    expect([sample.building, sample.room], ['SCI', '124']);
    expect(sample.result?.roomId, 'sci-124');
  });

  test('a disabled pattern is still tested, alone', () {
    final report = tester.testPattern(
      const MatchPattern(
        id: 'off',
        regex: r'^ROOM (\d+) OF ([A-Z]+)$',
        target: MatchTarget.location,
        buildingGroup: 2,
        roomGroup: 1,
        enabled: false,
      ),
      ['Room 124 of SCI', 'SCI 124'],
    );
    expect(report.samples.first.result?.patternId, 'off');
    expect(report.samples.first.result?.roomId, 'sci-124');
    // The default patterns are not used, so this one is not a pattern match.
    expect(report.samples.last.result?.method, isNot(MatchMethod.pattern));
  });

  test('without a matcher only the expression is tested', () {
    const bare = PatternTester();
    final report = bare.testPattern(MatchingSettings.defaultPatterns.first, [
      'SCI 124',
    ]);
    expect(report.samples.single.room, '124');
    expect(report.samples.single.result, isNull);
    expect(bare.testPipeline(['SCI 124'], MatchTarget.roomName), isEmpty);
  });

  test('the whole pipeline over samples', () {
    final results = tester.testPipeline([
      'SCI 124',
      'SCI-124-CP1',
      'Storage',
    ], MatchTarget.roomName);
    expect(results.map((r) => r.roomId), ['sci-124', 'sci-124', null]);
  });
}
