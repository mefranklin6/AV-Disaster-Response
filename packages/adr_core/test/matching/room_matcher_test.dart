import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final matcher = campusMatcher();

  void expectRoom(
    MatchResult r,
    String buildingId,
    String number, {
    MatchConfidence confidence = MatchConfidence.high,
    String? patternId,
  }) {
    expect(r.buildingId, buildingId, reason: '$r\n${r.explanation}');
    expect(r.roomNumber, number, reason: '$r');
    expect(r.roomId, '$buildingId-${number.toLowerCase()}', reason: '$r');
    expect(r.confidence, confidence, reason: '$r\n${r.explanation}');
    if (patternId != null) expect(r.patternId, patternId);
  }

  group('default conventions', () {
    test('room names', () {
      for (final text in ['SCI 124', 'SCI-124', 'Science-124', 'SCI124']) {
        expectRoom(
          matcher.match(text, MatchTarget.roomName),
          'sci',
          '124',
          patternId: 'default-room-name',
        );
      }
      expectRoom(
        matcher.match('sci 124a', MatchTarget.roomName),
        'sci',
        '124A',
      );
    });

    test('hostnames', () {
      for (final text in [
        'SCI-124-PROJ1',
        'sci-124-cp1.av.example.edu',
        'sci124-proj1',
        'SCI124-PROJ-1',
        'SCI-124',
      ]) {
        expectRoom(
          matcher.match(text, MatchTarget.hostname),
          'sci',
          '124',
          patternId: 'default-hostname',
        );
      }
      expectRoom(
        matcher.match('SCI-124A-DSP1', MatchTarget.hostname),
        'sci',
        '124A',
      );
    });

    test('schedule locations', () {
      for (final text in [
        'Science Hall - 124',
        'Science Hall 124',
        'SCI 0124',
        'SCI-124',
        'Science Hall Rm. 124',
        'Science Hall #124',
      ]) {
        expectRoom(
          matcher.match(text, MatchTarget.location),
          'sci',
          '124',
          patternId: 'default-location',
        );
      }
      expectRoom(
        matcher.match('Science Hall Room 124A', MatchTarget.location),
        'sci',
        '124A',
      );
    });

    test('basement rooms', () {
      for (final (text, target) in [
        ('SCI B05', MatchTarget.roomName),
        ('SCI-B05', MatchTarget.roomName),
        ('Science Hall - B05', MatchTarget.location),
        ('SCI 0B05', MatchTarget.location),
        ('SCI-B05-PROJ1', MatchTarget.hostname),
        ('Science Hall Room B5', MatchTarget.location),
      ]) {
        expectRoom(matcher.match(text, target), 'sci', 'B05');
      }
    });

    test('a letter glued to the room number is read as part of it', () {
      for (final (text, target) in [
        ('SCIB05', MatchTarget.roomName),
        ('scib05-proj1', MatchTarget.hostname),
        ('TAMB05-PROJ-1', MatchTarget.hostname),
        ('ARTSB05', MatchTarget.roomName),
      ]) {
        final r = matcher.match(text, target);
        expect(r.roomNumber, 'B05', reason: text);
        expect(r.confidence, MatchConfidence.high, reason: text);
        expect(r.explanation, contains('Read as building'), reason: text);
      }
    });

    test('a glued letter that is no floor prefix needs a room on record', () {
      // "AHU" is not a building, and "AH" + "U12" is no room on record.
      final ahu = matcher.match('AHU-12', MatchTarget.hostname);
      expect(ahu.buildingId, 'ah');
      expect(ahu.roomNumber, 'U12');
      expect(ahu.confidence, MatchConfidence.low);

      final withRoom = campusMatcher(
        roomList: [Room(id: 'ah-u12', buildingId: 'ah', number: 'U12')],
      );
      expect(
        withRoom.match('AHU-12', MatchTarget.hostname).confidence,
        MatchConfidence.high,
      );

      // A basement letter is trusted even before the room is on record.
      final basement = campusMatcher(roomList: const []);
      expect(
        basement.match('SCIB07', MatchTarget.roomName).confidence,
        MatchConfidence.high,
      );
    });

    test('room-name hosts such as SCI-124-CP1', () {
      expectRoom(
        matcher.match('SCI-124-CP1', MatchTarget.roomName),
        'sci',
        '124',
        patternId: 'default-room-name-host',
      );
    });
  });

  group('room numbers', () {
    test('124 and 124A are different rooms', () {
      final plain = matcher.match('SCI 124', MatchTarget.roomName);
      final suffixed = matcher.match('SCI 124A', MatchTarget.roomName);
      expect(plain.roomId, 'sci-124');
      expect(suffixed.roomId, 'sci-124a');
    });

    test('a room not on record keeps the number and proposes a room', () {
      final r = matcher.match('SCI 0130', MatchTarget.location);
      expect(r.buildingId, 'sci');
      expect(r.roomNumber, '130');
      expect(r.roomId, isNull);
      expect(r.confidence, MatchConfidence.high);
      expect(r.proposesRoom, isTrue);
      expect(r.explanation, contains('No room 130 is on record'));
    });

    test('a zero-padded room on record matches its stored number', () {
      final m = campusMatcher(
        roomList: [Room(id: 'x', buildingId: 'sci', number: '0124')],
      );
      final r = m.match('SCI 124', MatchTarget.roomName);
      expect(r.roomId, 'x');
      expect(r.roomNumber, '0124');
    });
  });

  group('explanations state facts', () {
    test('pattern, building and room', () {
      final r = matcher.match('SCI 124', MatchTarget.roomName);
      expect(
        r.explanation,
        'Pattern "default-room-name" read building "SCI" and room "124" '
        'from "SCI 124". "SCI" is the acronym of Science Hall. '
        'Room 124 of Science Hall is on record.',
      );
    });
  });

  group('aliases', () {
    test('a room alias matches the room, before patterns', () {
      final m = campusMatcher(
        roomList: [
          ...rooms,
          Room(
            id: 'pac-hall',
            buildingId: 'pac',
            number: '100',
            aliases: ['Concert Hall', 'SCI 999'],
          ),
        ],
      );
      final concert = m.match('concert hall', MatchTarget.roomName);
      expect(concert.roomId, 'pac-hall');
      expect(concert.method, MatchMethod.alias);
      expect(concert.confidence, MatchConfidence.high);
      expect(
        concert.explanation,
        '"concert hall" is an alias of room 100 in Performing Arts Center.',
      );
      expect(m.match('SCI 999', MatchTarget.location).roomId, 'pac-hall');
      // Hostnames do not use room aliases.
      expect(m.match('SCI-999', MatchTarget.hostname).roomId, isNull);
    });

    test('an alias two rooms share is ambiguous', () {
      final m = campusMatcher(
        roomList: [
          Room(id: 'a', buildingId: 'sci', number: '1', aliases: ['Atrium']),
          Room(id: 'b', buildingId: 'lib', number: '2', aliases: ['Atrium']),
        ],
      );
      final r = m.match('Atrium', MatchTarget.roomName);
      expect(r.confidence, MatchConfidence.low);
      expect(r.roomId, isNull);
      expect(r.candidates.map((c) => c.roomId), ['a', 'b']);
    });

    test('the settings alias table resolves building codes', () {
      final m = campusMatcher(
        aliases: const [AliasEntry(alias: 'Sci Bldg', buildingId: 'sci')],
      );
      final r = m.match('Sci Bldg 124', MatchTarget.location);
      expect(r.roomId, 'sci-124');
      expect(r.explanation, contains('is in the alias table for Science'));
    });

    test('a building name with no room number matches the building', () {
      final r = matcher.match('Science Hall Lobby', MatchTarget.roomName);
      expect(r.buildingId, 'sci');
      expect(r.roomNumber, isNull);
      expect(r.method, MatchMethod.alias);
      expect(r.confidence, MatchConfidence.medium);

      final host = matcher.match('SCI-LOBBY-DISP1', MatchTarget.hostname);
      expect(host.buildingId, 'sci');
      expect(host.roomId, isNull);
    });
  });

  group('partial and fuzzy buildings', () {
    test('a building name that is a prefix is medium confidence', () {
      final r = matcher.match('Kestrel-101', MatchTarget.roomName);
      expect(r.roomId, 'bus-101');
      expect(r.confidence, MatchConfidence.medium);
    });

    test('a misspelled building is low confidence with candidates', () {
      final r = matcher.match('Sciense Hall 124', MatchTarget.location);
      expect(r.buildingId, 'sci');
      expect(r.roomId, 'sci-124');
      expect(r.confidence, MatchConfidence.low);
      expect(r.candidates.first.buildingId, 'sci');
      expect(r.candidates.first.roomId, 'sci-124');
    });

    test('an ambiguous building lists candidates with their rooms', () {
      final m = RoomMatcher(
        buildings: [
          Building(id: 'na', name: 'North Annex'),
          Building(id: 'nh', name: 'North Hall East'),
        ],
        rooms: [Room(id: 'nh-101', buildingId: 'nh', number: '101')],
        settings: const MatchingSettings(
          subnetBuildings: [
            SubnetBuilding(cidr: '10.9.0.0/16', buildingId: 'nh'),
          ],
        ),
      );
      final r = m.match('North 101', MatchTarget.roomName);
      expect(r.buildingId, isNull);
      expect(r.confidence, MatchConfidence.low);
      expect(r.roomNumber, '101');
      expect(
        {for (final c in r.candidates) c.buildingId: c.roomId},
        {'na': null, 'nh': 'nh-101'},
      );

      // The subnet picks one of the tied buildings.
      final withIp = m.match('North 101', MatchTarget.roomName, ip: '10.9.1.1');
      expect(withIp.buildingId, 'nh');
      expect(withIp.roomId, 'nh-101');
      expect(withIp.confidence, MatchConfidence.medium);
    });
  });

  group('subnet fallback', () {
    test('text with no building uses the subnet building', () {
      final r = matcher.match(
        'Lobby Display',
        MatchTarget.roomName,
        ip: ipIn(0),
      );
      expect(r.buildingId, 'sci');
      expect(r.roomId, isNull);
      expect(r.method, MatchMethod.subnet);
      expect(r.confidence, MatchConfidence.medium);
      expect(r.explanation, contains('is in 10.40.11.0/24, mapped to Science'));
    });

    test('an unknown building code keeps its room number, low confidence', () {
      final r = matcher.match('XYZ 124', MatchTarget.roomName, ip: ipIn(1));
      expect(r.buildingId, 'lib');
      expect(r.roomId, 'lib-124');
      expect(r.method, MatchMethod.subnet);
      expect(r.confidence, MatchConfidence.low);
    });

    test('a subnet confirms a fuzzy building', () {
      final r = matcher.match(
        'Sciense Hall 124',
        MatchTarget.location,
        ip: ipIn(0),
      );
      expect(r.buildingId, 'sci');
      expect(r.confidence, MatchConfidence.medium);
    });

    test('a subnet that disagrees lowers confidence and adds a candidate', () {
      final r = matcher.match('SCI 124', MatchTarget.roomName, ip: ipIn(1));
      expect(r.buildingId, 'sci');
      expect(r.confidence, MatchConfidence.medium);
      expect(r.candidates.map((c) => c.buildingId), contains('lib'));
      expect(r.candidates.last.roomId, 'lib-124');
    });

    test('a subnet that agrees changes nothing', () {
      expect(
        matcher.match('SCI 124', MatchTarget.roomName, ip: ipIn(0)),
        matcher.match('SCI 124', MatchTarget.roomName),
      );
    });

    test('empty text with an address', () {
      final r = matcher.match('', MatchTarget.hostname, ip: ipIn(2));
      expect(r.buildingId, 'eng');
      expect(r.method, MatchMethod.subnet);
    });

    test('matchAddress uses the most specific subnet', () {
      final m = RoomMatcher(
        buildings: buildings,
        settings: const MatchingSettings(
          subnetBuildings: [
            SubnetBuilding(cidr: '10.40.0.0/16', buildingId: 'lib'),
            SubnetBuilding(cidr: '10.40.11.0/24', buildingId: 'sci'),
            SubnetBuilding(cidr: '10.50.0.0/16', buildingId: 'missing'),
          ],
        ),
      );
      expect(m.matchAddress('10.40.11.9').buildingId, 'sci');
      expect(m.matchAddress('10.40.99.9').buildingId, 'lib');
      expect(m.matchAddress('10.50.0.1').isMatched, isFalse);
      expect(m.matchAddress('not an ip').isMatched, isFalse);
    });

    test('no subnet when the address is outside every mapping', () {
      final r = matcher.match('Lobby', MatchTarget.roomName, ip: '192.0.2.1');
      expect(r.isMatched, isFalse);
      expect(r.explanation, contains('Address 192.0.2.1 is in no mapped'));
    });
  });

  group('no match', () {
    test('unrelated text', () {
      final r = matcher.match('Storage closet', MatchTarget.roomName);
      expect(r.confidence, MatchConfidence.none);
      expect(r.method, MatchMethod.none);
      expect(r.buildingId, isNull);
      expect(
        r.explanation,
        'No pattern for room names matched "Storage closet", and it '
        'contains no building name or room alias.',
      );
    });

    test('an unknown building code keeps the room number for review', () {
      final r = matcher.match('XYZ 124', MatchTarget.roomName);
      expect(r.isMatched, isFalse);
      expect(r.roomNumber, '124');
      expect(r.explanation, contains('matches no building'));
    });
  });

  group('patterns', () {
    test('named groups take precedence over group numbers', () {
      final m = RoomMatcher(
        buildings: buildings,
        rooms: rooms,
        settings: const MatchingSettings(
          patterns: [
            MatchPattern(
              id: 'room-first',
              regex: r'^R(?<room>\d+)-(?<building>[A-Z]+)$',
              target: MatchTarget.roomName,
            ),
          ],
        ),
      );
      expect(m.match('r124-sci', MatchTarget.roomName).roomId, 'sci-124');
    });

    test('numbered groups follow buildingGroup and roomGroup', () {
      final m = RoomMatcher(
        buildings: buildings,
        rooms: rooms,
        settings: const MatchingSettings(
          patterns: [
            MatchPattern(
              id: 'number-first',
              regex: r'^(\d+) ([A-Z]+)$',
              target: MatchTarget.location,
              buildingGroup: 2,
              roomGroup: 1,
            ),
          ],
        ),
      );
      expect(m.match('124 SCI', MatchTarget.location).roomId, 'sci-124');
    });

    test('bad and disabled patterns are skipped', () {
      final m = RoomMatcher(
        buildings: buildings,
        rooms: rooms,
        settings: const MatchingSettings(
          patterns: [
            MatchPattern(
              id: 'bad',
              regex: '([A-Z]+',
              target: MatchTarget.roomName,
            ),
            MatchPattern(
              id: 'off',
              regex: r'^([A-Z]+) (\d+)$',
              target: MatchTarget.roomName,
              enabled: false,
            ),
            MatchPattern(
              id: 'dash',
              regex: r'^([A-Z]+)-(\d+)$',
              target: MatchTarget.roomName,
            ),
          ],
        ),
      );
      expect(m.skippedPatterns.map((s) => s.pattern.id), ['bad']);
      // No enabled pattern reads "SCI 124"; the building-name step still
      // finds the building, without a room.
      final spaced = m.match('SCI 124', MatchTarget.roomName);
      expect(spaced.method, MatchMethod.alias);
      expect(spaced.roomId, isNull);
      expect(m.match('SCI-124', MatchTarget.roomName).patternId, 'dash');
    });

    test('a later pattern can beat an earlier low-confidence one', () {
      final m = RoomMatcher(
        buildings: buildings,
        rooms: rooms,
        settings: const MatchingSettings(
          patterns: [
            MatchPattern(
              id: 'loose',
              regex: r'^([A-Z]+)\W*(\d+)',
              target: MatchTarget.roomName,
            ),
            MatchPattern(
              id: 'prefixed',
              regex: r'^AV-([A-Z]+)-(\d+)',
              target: MatchTarget.roomName,
            ),
          ],
        ),
      );
      final r = m.match('AV-SCI-124', MatchTarget.roomName);
      expect(r.patternId, 'prefixed');
      expect(r.roomId, 'sci-124');
    });
  });

  test('results round-trip through JSON', () {
    for (final r in [
      matcher.match('Sciense Hall 124', MatchTarget.location),
      matcher.match('SCI 124', MatchTarget.roomName),
      matcher.match('Storage', MatchTarget.roomName),
    ]) {
      expect(MatchResult.fromJson(r.toJson()), r);
    }
  });

  group('review fixes', () {
    test('a bare room number is never read as a one-letter building', () {
      final one = RoomMatcher(
        buildings: [
          ...buildings,
          Building(id: 'b', name: 'Bravo Hall', acronym: 'B'),
        ],
        rooms: [
          ...rooms,
          Room(id: 'b-5', buildingId: 'b', number: '5'),
        ],
      );
      for (final text in ['B05', 'Room B05', '#B05']) {
        final r = one.match(text, MatchTarget.location);
        expect(r.isMatched, isFalse, reason: '$text: ${r.explanation}');
        expect(r.roomNumber, 'B05', reason: text);
      }
      final r = matcher.match('124', MatchTarget.location);
      expect(r.roomNumber, '124');
      expect(r.explanation, '"124" is room number 124 with no building.');
    });

    test('a bare room number with an address is low, for review', () {
      final r = matcher.match('B05', MatchTarget.roomName, ip: ipIn(0));
      expect(r.buildingId, 'sci');
      expect(r.roomId, 'sci-b05');
      expect(r.method, MatchMethod.subnet);
      expect(r.confidence, MatchConfidence.low);
    });

    test('a comma before the room is a separator', () {
      expectRoom(
        matcher.match('Science Hall, Room 124', MatchTarget.location),
        'sci',
        '124',
      );
      expectRoom(
        matcher.match('Science Hall, B05', MatchTarget.location),
        'sci',
        'B05',
      );
    });

    test('a hostname domain does not name the building', () {
      final r = matcher.match(
        'printer.library.example.edu',
        MatchTarget.hostname,
      );
      expect(r.buildingId, isNot('lib'), reason: r.explanation);
      expect(r.confidence.isAtLeast(MatchConfidence.medium), isFalse);
      final host = matcher.match(
        'arts-lobby.example.edu',
        MatchTarget.hostname,
      );
      expect(host.buildingId, 'ah');
      expect(host.roomNumber, isNull);
    });

    test(
      'a subnet confirms the building of a doubtful split, not its room',
      () {
        final r = matcher.match('AHU-12', MatchTarget.hostname, ip: ipIn(3));
        expect(r.buildingId, 'ah');
        expect(r.roomNumber, 'U12');
        expect(r.confidence, MatchConfidence.low);
        expect(r.explanation, contains('mapped to Arts and Humanities'));
        // A floor-letter split is not in doubt, so the subnet adds nothing.
        expectRoom(
          matcher.match('SCIB05-PROJ1', MatchTarget.hostname, ip: ipIn(0)),
          'sci',
          'B05',
        );
      },
    );

    test('equal subnets keep the configured order', () {
      for (final order in [
        ['sci', 'lib'],
        ['lib', 'sci'],
      ]) {
        final m = RoomMatcher(
          buildings: buildings,
          settings: MatchingSettings(
            subnetBuildings: [
              for (final id in order)
                SubnetBuilding(cidr: '10.9.0.0/16', buildingId: id),
            ],
          ),
        );
        expect(m.matchAddress('10.9.1.1').buildingId, order.first);
      }
    });
  });

  test('fromConfig uses the configuration buildings, rooms and settings', () {
    final config = AppConfig(
      buildings: buildings,
      rooms: rooms,
      settings: AppSettings(
        matching: MatchingSettings(subnetBuildings: subnets),
      ),
    );
    final m = RoomMatcher.fromConfig(config);
    expect(m.match('SCI 124', MatchTarget.roomName).roomId, 'sci-124');
    expect(m.matchAddress(ipIn(3)).buildingId, 'ah');
  });
}
