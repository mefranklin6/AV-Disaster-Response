import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

/// Buildings of the fictional Tallowmere campus: one without an acronym,
/// one with an alias, none with a location set, which the import never
/// needs.
final List<Building> buildings = [
  Building(id: 'sci', name: 'Science Hall', acronym: 'SCI'),
  Building(
    id: 'lib',
    name: 'Alder Library',
    acronym: 'LIB',
    aliases: ['Alder'],
  ),
  Building(id: 'qry', name: 'Quarry Hall'),
];

AliasCsvPreview read(String text, {Iterable<AliasEntry> table = const []}) =>
    BuildingAliasCsv.preview(text, buildings: buildings, aliasTable: table);

void main() {
  group('header', () {
    test('reads building, acronym and aliases split by semicolons', () {
      final p = read(
        'Building,Acronym,Aliases\n'
        'Science Hall,SCI,Science; SCNC\n'
        'Quarry Hall,QRY,Quarry|QUAR\n',
      );
      expect(p.error, isNull);
      expect(p.hasHeader, isTrue);
      expect(p.rowCount, 2);
      expect(p.changes, hasLength(2));
      final sci = p.changes.first;
      expect(sci.building.id, 'sci');
      expect(sci.acronym, isNull, reason: 'SCI is already its acronym');
      expect(sci.aliases, ['Science', 'SCNC']);
      final qry = p.changes.last;
      expect(qry.acronym, 'QRY');
      expect(qry.aliases, ['Quarry', 'QUAR']);
      expect(p.alreadyKnown, 1);
      expect(p.aliasCount, 4);
      expect(p.acronymCount, 1);
      expect(p.canApply, isTrue);
      expect(
        p.summary,
        'Adds 4 aliases and 1 acronym to 2 buildings. '
        '1 spelling is already known.',
      );
    });

    test('column names ignore case, spaces and punctuation', () {
      final p = read(
        'BUILDING_ID;short-name;Alias 1;alias2\n'
        'qry;QRY;Quarry;QUAR\n',
      );
      expect(p.error, isNull);
      expect(p.changes.single.acronym, 'QRY');
      expect(p.changes.single.aliases, ['Quarry', 'QUAR']);
    });

    test('a semicolon-separated file splits aliases on bars only', () {
      final p = read('id;aliases\nqry;Quarry|QUAR\n');
      expect(p.changes.single.aliases, ['Quarry', 'QUAR']);
    });

    test('tab-separated files work', () {
      final p = read('Name\tAKA\nQuarry Hall\tQuarry\n');
      expect(p.changes.single.aliases, ['Quarry']);
    });

    test('other columns are ignored and listed by name', () {
      final p = read('Building,Notes,Aliases\nQRY,ignored text,Quarry\n');
      expect(p.ignoredColumns, ['Notes']);
      expect(p.changes.single.aliases, ['Quarry']);
    });

    test('quoted cells, a BOM, CRLF, comments and blank lines', () {
      final p = read(
        '\uFEFF# Tallowmere aliases\r\n'
        'Building,Aliases\r\n'
        '\r\n'
        '"Quarry Hall","Quarry, the old one; ""Q"""\r\n',
      );
      expect(p.error, isNull);
      expect(p.changes.single.aliases, ['Quarry, the old one', '"Q"']);
      expect(p.changes.single.lines, [4]);
    });

    test('an acronym-only identity names the building by its acronym', () {
      final p = read('Acronym,Aliases\nLIB,Library\n');
      expect(p.changes.single.building.id, 'lib');
      expect(p.changes.single.acronym, isNull);
      expect(p.changes.single.aliases, ['Library']);
    });
  });

  group('without a header', () {
    test('column 1 is the building, 2 the acronym, then aliases', () {
      final p = read('Quarry Hall,QRY,Quarry,QUAR\nsci,,Science\n');
      expect(p.hasHeader, isFalse);
      expect(p.rowCount, 2);
      expect(p.changes.map((c) => c.building.id), ['sci', 'qry']);
      expect(p.changes.last.acronym, 'QRY');
      expect(p.changes.last.aliases, ['Quarry', 'QUAR']);
      expect(p.changes.first.aliases, ['Science']);
    });

    test('an alias that starts like a column name is not a header', () {
      final p = read('Quarry Hall,,Akaroa Wing\n');
      expect(p.hasHeader, isFalse);
      expect(p.changes.single.aliases, ['Akaroa Wing']);
    });

    test('several aliases in one cell do not make it a semicolon file', () {
      // One row has more semicolon cells than comma cells; the first
      // comma cell names a building, so commas are the separator.
      final one = read('qry,QRY,Quarry;QUAR;Pit;Dig\n');
      expect(one.unmatched, isEmpty);
      expect(one.changes.single.acronym, 'QRY');
      expect(one.changes.single.aliases, ['Quarry', 'QUAR', 'Pit', 'Dig']);

      final two = read('qry,QRY,Quarry;QUAR;Pit\nsci,,Science;SCNC;Lab\n');
      expect(two.unmatched, isEmpty);
      expect(two.aliasCount, 6);
    });

    test(
      'a semicolon file with commas in its cells stays a semicolon file',
      () {
        final p = read('Quarry Hall;QRY;Quarry, North | Pit\n');
        expect(p.unmatched, isEmpty);
        expect(p.changes.single.acronym, 'QRY');
        expect(p.changes.single.aliases, ['Quarry, North', 'Pit']);
      },
    );
  });

  group('matching rows', () {
    test('by ID, acronym or name, ignoring case and punctuation', () {
      final p = read(
        'Building,Aliases\n'
        'SCIENCE-HALL,Science\n'
        'lib,Library\n'
        'qry,Quarry\n',
      );
      expect(p.changes.map((c) => c.building.id), ['sci', 'lib', 'qry']);
      expect(p.unmatched, isEmpty);
    });

    test('rows naming no building are listed, never created', () {
      final p = read(
        'Building,Acronym,Aliases\n'
        'Kestrel Business Building,KBB,Kestrel\n'
        'Quarry Hall,,Quarry\n',
      );
      expect(p.unmatched, [
        const AliasCsvUnmatched(2, 'Kestrel Business Building'),
      ]);
      final after = p.applyTo(buildings);
      expect(after, hasLength(buildings.length));
      expect(after.map((b) => b.id), ['sci', 'lib', 'qry']);
      expect(p.summary, contains('1 row matches no building.'));
    });

    test('ID and name naming different buildings is a problem', () {
      final p = read('ID,Name,Aliases\nsci,Quarry Hall,Somewhere\n');
      expect(p.changes, isEmpty);
      expect(p.issues.single.line, 2);
      expect(p.issues.single.kind, AliasCsvIssueKind.problem);
      expect(p.issues.single.message, contains('different buildings'));
      expect(p.canApply, isFalse);
    });

    test('an ID that matches with a name that does not is a problem', () {
      final p = read('ID,Name,Aliases\nsci,Physics Hall,Somewhere\n');
      expect(p.changes, isEmpty);
      expect(
        p.issues.single.message,
        '"Physics Hall" does not name Science Hall; the row was skipped.',
      );
    });

    test('a spelling shared by two buildings is ambiguous', () {
      final p = BuildingAliasCsv.preview(
        'Building,Aliases\nArts,Studio\n',
        buildings: [
          Building(id: 'a1', name: 'Arts'),
          Building(id: 'a2', name: 'North', acronym: 'ARTS'),
        ],
      );
      expect(p.changes, isEmpty);
      expect(p.issues.single.message, contains('more than one building'));
    });

    test('a row without a building or additions is a problem', () {
      final p = read('Building,Aliases\n,Quarry\nQRY,\n');
      expect(p.issues.map((i) => i.line), [2, 3]);
      expect(p.issues.first.message, contains('names no building'));
      expect(p.issues.last.message, contains('no acronym or alias'));
    });
  });

  group('what is added', () {
    test('duplicates within the file and existing spellings are skipped', () {
      final p = read(
        'Building,Aliases\n'
        'lib,Alder; Library; library\n'
        'LIB,LIBRARY\n',
      );
      expect(p.changes.single.aliases, ['Library']);
      expect(p.alreadyKnown, 3);
      expect(p.changes.single.lines, [2, 3]);
    });

    test('an alias that names another building is a problem', () {
      final p = read('Building,Aliases\nqry,Science Hall; LIB; Quarry\n');
      expect(p.changes.single.aliases, ['Quarry']);
      final problems = p.issues
          .where((i) => i.kind == AliasCsvIssueKind.problem)
          .map((i) => i.message);
      expect(problems, [
        '"Science Hall" already names Science Hall; it was not added to '
            'Quarry Hall.',
        '"LIB" already names Alder Library; it was not added to Quarry Hall.',
      ]);
    });

    test('the same alias for two buildings in one file goes to the first', () {
      final p = read('Building,Aliases\nqry,Annex\nsci,Annex\n');
      expect(p.changes.single.building.id, 'qry');
      expect(p.issues.single.line, 3);
      expect(p.issues.single.message, contains('already names Quarry Hall'));
    });

    test('the alias table counts as spellings', () {
      final p = read(
        'Building,Aliases\nqry,Quarry; Annex\n',
        table: const [
          AliasEntry(alias: 'Quarry', buildingId: 'qry'),
          AliasEntry(alias: 'Annex', buildingId: 'sci'),
        ],
      );
      expect(p.changes, isEmpty);
      expect(p.alreadyKnown, 1);
      expect(p.issues.single.message, contains('already names Science Hall'));
    });

    test('a different acronym is added as an alias with a note', () {
      final p = read('Building,Acronym\nsci,SCNC\n');
      expect(p.changes.single.acronym, isNull);
      expect(p.changes.single.aliases, ['SCNC']);
      expect(p.issues.single.kind, AliasCsvIssueKind.note);
      expect(
        p.issues.single.message,
        'Science Hall already has the acronym "SCI"; "SCNC" is added as an '
        'alias.',
      );
      expect(p.problemCount, 0);
    });

    test('an acronym that is already its ID or alias is still set', () {
      final p = BuildingAliasCsv.preview(
        'Building,Acronym\nqry,QRY\nOak Hall,OAK\n',
        buildings: [
          Building(id: 'qry', name: 'Quarry Hall'),
          Building(id: 'oak', name: 'Oak Hall', aliases: ['OAK']),
        ],
      );
      expect(p.changes.map((c) => c.acronym), ['QRY', 'OAK']);
      final after = p.applyTo([
        Building(id: 'qry', name: 'Quarry Hall'),
        Building(id: 'oak', name: 'Oak Hall', aliases: ['OAK']),
      ]);
      expect(after.map((b) => b.acronym), ['QRY', 'OAK']);
      expect(after.last.aliases, ['OAK']);
    });

    test('an acronym that names another building is a problem', () {
      final p = read('Building,Acronym\nqry,LIB\n');
      expect(p.changes, isEmpty);
      expect(p.issues.single.message, contains('already names Alder Library'));
    });

    test('two acronyms for a building without one: the second is an alias', () {
      final p = read('Building,Acronym\nqry,QRY\nQuarry Hall,QUAR\n');
      expect(p.changes.single.acronym, 'QRY');
      expect(p.changes.single.aliases, ['QUAR']);
      expect(p.issues.single.kind, AliasCsvIssueKind.note);
    });

    test('whitespace inside cells is collapsed and ends trimmed', () {
      final p = read('Building,Aliases\nqry,"  Quarry \n  Annex  "\n');
      expect(p.changes.single.aliases, ['Quarry Annex']);
    });

    test('an alias with no letters A to Z or digits says why', () {
      final p = read('Building,Aliases\nqry,\u6771\u9928; Caf\u00e9 Q\n');
      expect(p.changes.single.aliases, ['Caf\u00e9 Q']);
      expect(
        p.issues.single.message,
        contains('no letters A to Z or digits, which room matching compares'),
      );
    });

    test('punctuation-only and over-long aliases are problems', () {
      final long = 'A' * (BuildingAliasCsv.maxAliasLength + 1);
      final p = read('Building,Aliases\nqry,--; $long; Quarry\n');
      expect(p.changes.single.aliases, ['Quarry']);
      expect(p.problemCount, 2);
      expect(p.issues.first.message, contains('no letters A to Z or digits'));
      expect(p.issues.last.message, contains('longer than 100 characters'));
      expect(
        p.issues.last.message.length,
        lessThan(long.length),
        reason: 'long cells are shortened in messages',
      );
    });
  });

  group('messages never echo a whole row', () {
    test('a row with an over-long cell is skipped without quoting it', () {
      final secretish = 'x' * (BuildingAliasCsv.maxCellLength + 1);
      final p = read('Building,Notes,Aliases\nqry,$secretish,Quarry\n');
      expect(p.changes, isEmpty);
      expect(p.issues.single.message, isNot(contains('xxxx')));
      expect(p.issues.single.message, contains('longer than'));
    });

    test('unmatched building text is shortened', () {
      final name = 'Kestrel ${'Business ' * 10}Building';
      final p = read('Building,Aliases\n$name,KBB\n');
      expect(p.unmatched.single.text.runes.length, BuildingAliasCsv.maxQuoted);
      expect(p.unmatched.single.text, endsWith('\u2026'));
    });

    test('ignored column values never appear in the preview', () {
      final p = read(
        'Building,Contact,Aliases\nqry,Pat Example,Quarry\n'
        'Nowhere Hall,Pat Example,Somewhere\n',
      );
      final text = [
        p.summary,
        ...p.issues.map((i) => i.message),
        ...p.unmatched.map((u) => u.text),
        ...p.ignoredColumns,
        for (final c in p.changes) ...c.aliases,
      ].join('\n');
      expect(text, isNot(contains('Pat')));
    });

    test('problems beyond the limit are counted', () {
      final rows = [
        for (var i = 0; i < BuildingAliasCsv.maxIssues + 5; i++) 'qry,--',
      ];
      final p = read('Building,Aliases\n${rows.join('\n')}\n');
      expect(p.issues, hasLength(BuildingAliasCsv.maxIssues));
      expect(p.moreIssues, 5);
      expect(p.summary, contains('${BuildingAliasCsv.maxIssues + 5} problems'));
    });

    test('notes beyond the limit are not counted as problems', () {
      // Every row adds a second acronym to Science Hall: a note, not a
      // problem.
      final rows = [
        for (var i = 0; i < BuildingAliasCsv.maxIssues + 5; i++) 'sci,X$i',
      ];
      final p = read('Building,Acronym\n${rows.join('\n')}\n');
      expect(p.issues, hasLength(BuildingAliasCsv.maxIssues));
      expect(p.moreIssues, 5);
      expect(p.moreProblems, 0);
      expect(p.aliasCount, BuildingAliasCsv.maxIssues + 5);
      expect(p.summary, isNot(contains('problem')));
    });

    test('problems and notes beyond the limit are told apart', () {
      final rows = [
        for (var i = 0; i < BuildingAliasCsv.maxIssues; i++) 'sci,X$i',
        'qry,--',
        'sci,Y1',
        'qry,--',
      ];
      final p = read('Building,Acronym\n${rows.join('\n')}\n');
      expect(p.moreIssues, 3);
      expect(p.moreProblems, 2);
      expect(p.summary, contains('2 problems skipped.'));
    });
  });

  group('whole-file errors', () {
    test('empty, header only, and no rows', () {
      expect(read('').error, 'The file is empty.');
      expect(read('  \n\n').error, 'The file is empty.');
      expect(read('# only a comment\n').error, 'The file has no rows.');
      expect(
        read('Building,Aliases\n').error,
        'The file has a header but no rows.',
      );
    });

    test('too large', () {
      final p = read('a' * (BuildingAliasCsv.maxLength + 1));
      expect(p.error, startsWith('The file is too large.'));
      expect(p.canApply, isFalse);
      expect(p.summary, p.error);
    });

    test('too many rows', () {
      final rows = List.filled(BuildingAliasCsv.maxRows + 1, 'qry,Quarry');
      final p = read('Building,Aliases\n${rows.join('\n')}');
      expect(p.error, contains('at most ${BuildingAliasCsv.maxRows} rows'));
    });

    test('no building column or nothing to add', () {
      expect(
        read('Aliases\nQuarry\n').error,
        startsWith('No column names the building.'),
      );
      expect(
        read('Building,Notes\nqry,x\n').error,
        startsWith('No column holds acronyms or aliases.'),
      );
      expect(
        read('Quarry Hall\n').error,
        startsWith('No column holds acronyms or aliases.'),
      );
    });

    test('no buildings set up', () {
      final p = BuildingAliasCsv.preview('qry,Quarry', buildings: const []);
      expect(p.error, startsWith('No buildings are set up yet.'));
    });
  });

  group('applyTo', () {
    test('adds acronyms and aliases and keeps everything else', () {
      final withPlace = [
        ...buildings.take(2),
        Building(
          id: 'qry',
          name: 'Quarry Hall',
          entrance: const GeoPoint(45, -120),
          osmId: 'way/1',
        ),
      ];
      final p = read('Building,Acronym,Aliases\nqry,QRY,Quarry\n');
      final after = p.applyTo(withPlace);
      expect(after[0], same(withPlace[0]));
      expect(after[1], same(withPlace[1]));
      expect(after[2].acronym, 'QRY');
      expect(after[2].aliases, ['Quarry']);
      expect(after[2].entrance, const GeoPoint(45, -120));
      expect(after[2].osmId, 'way/1');
    });

    test('merges into buildings edited since the file was read', () {
      final p = read('Building,Acronym,Aliases\nqry,QUA,Quarry; Annex\n');
      final edited = [
        ...buildings.take(2),
        Building(
          id: 'qry',
          name: 'Quarry Hall',
          acronym: 'QH',
          aliases: ['Annex'],
        ),
      ];
      final after = p.applyTo(edited);
      expect(after[2].acronym, 'QH');
      expect(after[2].aliases, ['Annex', 'QUA', 'Quarry']);
    });

    test('buildings removed since are skipped, none are created', () {
      final p = read('Building,Aliases\nqry,Quarry\n');
      final after = p.applyTo(buildings.take(2).toList());
      expect(after, buildings.take(2).toList());
    });

    test('applying twice changes nothing more', () {
      final p = read('Building,Acronym,Aliases\nqry,QRY,Quarry\n');
      final once = p.applyTo(buildings);
      expect(p.applyTo(once), once);
    });
  });

  test('quote shortens long text with an ellipsis', () {
    expect(BuildingAliasCsv.quote('SCI'), '"SCI"');
    final long = BuildingAliasCsv.quote('y' * 100);
    expect(long.runes.length, BuildingAliasCsv.maxQuoted + 2);
    expect(long, endsWith('\u2026"'));
  });
}
