import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

void main() {
  group('MatchText.forPatterns', () {
    test('upper-cases, trims and collapses whitespace', () {
      expect(
        MatchText.forPatterns('  Science   Hall\t- 124 ', MatchTarget.location),
        'SCIENCE HALL - 124',
      );
    });

    test('turns underscores into spaces for room names and locations', () {
      expect(
        MatchText.forPatterns('Science_Hall_124', MatchTarget.roomName),
        'SCIENCE HALL 124',
      );
      expect(
        MatchText.forPatterns('Science_Hall_124', MatchTarget.location),
        'SCIENCE HALL 124',
      );
    });

    test('keeps hyphens and periods, so basement rooms stay separable', () {
      expect(MatchText.forPatterns('sci-b05', MatchTarget.roomName), 'SCI-B05');
      expect(
        MatchText.forPatterns('Science Hall Rm. 12', MatchTarget.location),
        'SCIENCE HALL RM. 12',
      );
    });

    test('hostnames keep hyphens and underscores and lose a root dot', () {
      expect(
        MatchText.forPatterns(
          'sci-124_cp1.av.example.edu.',
          MatchTarget.hostname,
        ),
        'SCI-124_CP1.AV.EXAMPLE.EDU',
      );
    });
  });

  group('MatchText.key and tokens', () {
    test('key strips spaces, hyphens, underscores, periods and symbols', () {
      for (final text in [
        'Science Hall',
        'SCIENCE-HALL',
        'science_hall',
        'Science.Hall',
        ' science hall ',
      ]) {
        expect(MatchText.key(text), 'SCIENCEHALL', reason: text);
      }
      expect(MatchText.key('A&H'), 'AH');
    });

    test('tokens split on anything that is not a letter or digit', () {
      expect(MatchText.tokens('Arts & Humanities'), ['ARTS', 'HUMANITIES']);
      expect(MatchText.tokens('SCI-124-CP1'), ['SCI', '124', 'CP1']);
      expect(MatchText.tokens('  '), isEmpty);
    });

    test('core tokens drop generic building words', () {
      expect(MatchText.coreTokens('The Science Hall'), ['SCIENCE']);
      expect(MatchText.coreTokens('Kestrel Business Building'), [
        'KESTREL',
        'BUSINESS',
      ]);
    });
  });

  group('RoomNumbers', () {
    test('normalize cleans case, spaces, # and leading zeros', () {
      expect(RoomNumbers.normalize('0124'), '124');
      expect(RoomNumbers.normalize('#12a'), '12A');
      expect(RoomNumbers.normalize('0B05'), 'B05');
      expect(RoomNumbers.normalize(' 124 A '), '124A');
      expect(RoomNumbers.normalize('000'), '0');
      expect(RoomNumbers.normalize('  '), isNull);
      expect(RoomNumbers.normalize(null), isNull);
    });

    test('124, 0124 and 00124 are the same room', () {
      expect(RoomNumbers.same('124', '0124'), isTrue);
      expect(RoomNumbers.same('124', '00124'), isTrue);
      expect(RoomNumbers.same('124', '124'), isTrue);
    });

    test('suffixes stay distinct', () {
      expect(RoomNumbers.same('124', '124A'), isFalse);
      expect(RoomNumbers.same('124A', '124B'), isFalse);
      expect(RoomNumbers.same('124a', '124A'), isTrue);
      expect(RoomNumbers.same('124-A', '124A'), isTrue);
    });

    test('basement numbers ignore padding', () {
      expect(RoomNumbers.same('B05', 'B5'), isTrue);
      expect(RoomNumbers.same('B05', '0B05'), isTrue);
      expect(RoomNumbers.same('B05', 'G05'), isFalse);
      expect(RoomNumbers.same('B05', '05'), isFalse);
    });

    test('multi-part numbers keep their parts', () {
      expect(RoomNumbers.same('1-120', '1-0120'), isTrue);
      expect(RoomNumbers.same('1-120', '1120'), isFalse);
    });

    test('unparseable numbers compare on their text', () {
      expect(RoomNumbers.same('Lobby', 'LOBBY'), isTrue);
      expect(RoomNumbers.same('Lobby', 'Atrium'), isFalse);
    });
  });
}
