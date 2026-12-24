import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final resolver = BuildingResolver(
    buildings,
    aliases: const [
      AliasEntry(alias: 'Sci Bldg', buildingId: 'sci'),
      AliasEntry(alias: 'Ghost', buildingId: 'no-such-building'),
    ],
  );

  void expectResolves(
    String text,
    String buildingId,
    MatchConfidence confidence,
    BuildingMatchKind kind,
  ) {
    final r = resolver.resolve(text);
    expect(r.building?.id, buildingId, reason: '"$text": $r');
    expect(r.confidence, confidence, reason: '"$text": $r');
    expect(r.kind, kind, reason: '"$text": $r');
  }

  group('exact spellings are high confidence', () {
    test('ID, acronym, name, building alias and alias table', () {
      expectResolves(
        'sci',
        'sci',
        MatchConfidence.high,
        BuildingMatchKind.acronym,
      );
      expectResolves(
        'TAMK',
        'tamk',
        MatchConfidence.high,
        BuildingMatchKind.acronym,
      );
      expectResolves(
        'Science Hall',
        'sci',
        MatchConfidence.high,
        BuildingMatchKind.name,
      );
      expectResolves(
        'Science',
        'sci',
        MatchConfidence.high,
        BuildingMatchKind.alias,
      );
      expectResolves(
        'Sci Bldg',
        'sci',
        MatchConfidence.high,
        BuildingMatchKind.aliasTable,
      );
    });

    test('an ID that differs from the acronym reports as an ID', () {
      final resolver = BuildingResolver([
        Building(id: 'b-17', name: 'Science Hall', acronym: 'SCI'),
      ]);
      final byId = resolver.resolve('B-17');
      expect(byId.kind, BuildingMatchKind.id);
      expect(byId.explanation, '"B-17" is the ID of Science Hall.');
      final byAcronym = resolver.resolve('SCI');
      expect(byAcronym.kind, BuildingMatchKind.acronym);
      expect(byAcronym.explanation, '"SCI" is the acronym of Science Hall.');
    });

    test('case, spaces and punctuation do not matter', () {
      for (final text in [
        'SCIENCE HALL',
        'science-hall',
        'Science_Hall',
        'ScienceHall',
        'science.hall',
      ]) {
        expectResolves(
          text,
          'sci',
          MatchConfidence.high,
          BuildingMatchKind.name,
        );
      }
      expectResolves(
        'a & h',
        'ah',
        MatchConfidence.high,
        BuildingMatchKind.acronym,
      );
    });

    test('alias-table entries for unknown buildings are ignored', () {
      expect(resolver.resolve('Ghost').isResolved, isFalse);
    });

    test('a primary spelling beats another building alias', () {
      final r = BuildingResolver([
        Building(id: 'ed', name: 'Education Hall', acronym: 'ED'),
        Building(id: 'eng', name: 'Engineering', aliases: ['ED']),
      ]).resolve('ED');
      expect(r.building?.id, 'ed');
      expect(r.confidence, MatchConfidence.high);
    });

    test('an alias two buildings share is ambiguous', () {
      final r = BuildingResolver([
        Building(id: 'n', name: 'North Hall', aliases: ['Main']),
        Building(id: 's', name: 'South Hall', aliases: ['Main']),
      ]).resolve('MAIN');
      expect(r.building, isNull);
      expect(r.kind, BuildingMatchKind.ambiguous);
      expect(r.confidence, MatchConfidence.low);
      expect(r.candidates.map((c) => c.buildingId), ['n', 's']);
      expect(r.explanation, '"MAIN" matches 2 buildings equally well.');
    });
  });

  group('partial names are medium confidence', () {
    test('text that begins with a name', () {
      expectResolves(
        'SCIENCE HALL - 124',
        'sci',
        MatchConfidence.medium,
        BuildingMatchKind.startsWithName,
      );
      expectResolves(
        'Science Hall Lobby',
        'sci',
        MatchConfidence.medium,
        BuildingMatchKind.startsWithName,
      );
    });

    test('text that is the start of a name', () {
      expectResolves(
        'Kestrel',
        'bus',
        MatchConfidence.medium,
        BuildingMatchKind.partOfName,
      );
      expectResolves(
        'Lecture',
        'lhc',
        MatchConfidence.medium,
        BuildingMatchKind.partOfName,
      );
    });

    test('a name without generic words', () {
      final r = BuildingResolver([Building(id: 'w', name: 'Willow Hall')])
          .resolve('The Willow Building');
      expect(r.building?.id, 'w');
      expect(r.confidence, MatchConfidence.medium);
      expect(r.kind, BuildingMatchKind.partOfName);
    });

    test('text that contains a name after other words', () {
      expectResolves(
        'Main Campus Science Hall',
        'sci',
        MatchConfidence.medium,
        BuildingMatchKind.containsName,
      );
    });

    test('a short acronym inside other words is not a match', () {
      // "SU" is Student Union's acronym, but only as a leading word.
      expect(resolver.resolve('Campus SU').isResolved, isFalse);
      expectResolves(
        'SU Patio',
        'su',
        MatchConfidence.medium,
        BuildingMatchKind.startsWithName,
      );
    });

    test('a tie between buildings is ambiguous with candidates', () {
      final r = BuildingResolver([
        Building(id: 'na', name: 'North Annex'),
        Building(id: 'nh', name: 'North Hall East'),
      ]).resolve('North');
      expect(r.building, isNull);
      expect(r.kind, BuildingMatchKind.ambiguous);
      expect(r.candidates.map((c) => c.buildingId).toSet(), {'na', 'nh'});
    });
  });

  group('fuzzy matches are low confidence with candidates', () {
    test('a small edit distance', () {
      final r = resolver.resolve('Sciense Hall');
      expect(r.building?.id, 'sci');
      expect(r.confidence, MatchConfidence.low);
      expect(r.kind, BuildingMatchKind.fuzzy);
      expect(r.candidates.first.buildingId, 'sci');
      expect(
        r.explanation,
        '"Sciense Hall" resembles "Science Hall", a spelling of Science Hall.',
      );
    });

    test('an abbreviation', () {
      final r = resolver.resolve('PerfArts');
      expect(r.building?.id, 'pac');
      expect(r.confidence, MatchConfidence.low);
      expect(r.candidates.map((c) => c.buildingId), contains('pac'));
    });

    test('shared words in another order', () {
      final r = BuildingResolver([Building(id: 'w', name: 'Willow Creek Hall')])
          .resolve('Creek Willow');
      expect(r.building?.id, 'w');
      expect(r.confidence, MatchConfidence.low);
      expect(r.kind, BuildingMatchKind.fuzzy);
    });

    test('short codes are never fuzzy-matched', () {
      final plain = BuildingResolver(buildings);
      expect(plain.resolve('SCX').confidence, MatchConfidence.none);
      expect(plain.resolve('SCIB').confidence, MatchConfidence.none);
    });

    test('unrelated text matches nothing', () {
      final r = resolver.resolve('Warehouse');
      expect(r.confidence, MatchConfidence.none);
      expect(r.kind, BuildingMatchKind.none);
      expect(r.explanation, '"Warehouse" matches no building.');
    });
  });

  test('generic words alone name no building', () {
    for (final text in ['Hall', 'HALL', 'The Hall', 'Building', 'Center']) {
      final r = resolver.resolve(text);
      expect(r.confidence, MatchConfidence.none, reason: '"$text": $r');
      expect(r.candidates, isEmpty, reason: '"$text": $r');
    }
  });

  test('every fixture spelling resolves to its own building', () {
    for (final s in specs) {
      for (final text in [s.code, s.name, ...s.aliases, s.hostnameCode]) {
        final r = resolver.resolve(text);
        expect(r.building?.id, idOf(s), reason: '"$text": $r');
        expect(r.confidence, MatchConfidence.high, reason: '"$text"');
      }
    }
  });
}
