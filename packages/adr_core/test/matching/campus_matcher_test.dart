import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

DeviceIdentity identity(
  String nativeId, {
  SourceKind kind = SourceKind.gve,
  String? roomHint,
  String? hostname,
  String? ip,
}) => DeviceIdentity(
  sourceId: kind.name,
  kind: kind,
  nativeId: nativeId,
  roomHint: roomHint,
  hostname: hostname,
  ip: ip,
);

Device device(
  String id,
  List<DeviceIdentity> identities, {
  String? roomId,
  String? buildingId,
  bool manual = false,
  bool retired = false,
}) => Device(
  id: id,
  displayName: 'Device $id',
  identities: identities,
  roomId: roomId,
  buildingId: buildingId,
  manualRoomAssignment: manual,
  retired: retired,
);

void main() {
  final campus = CampusMatcher(campusMatcher());

  group('devices', () {
    test('a room hint assigns the room', () {
      final report = campus.matchDevices([
        device('d1', [identity('1', roomHint: 'SCI 124')]),
      ]);
      expect(report.devices.single.roomId, 'sci-124');
      expect(report.devices.single.buildingId, 'sci');
      final a = report.assignments.single;
      expect(a.confidence, MatchConfidence.high);
      expect(a.method, MatchMethod.pattern);
      expect(a.patternId, 'default-room-name');
      expect(a.evidence.single.field, MatchField.roomHint);
      expect(report.reviewItems, isEmpty);
    });

    test('a hostname alone assigns the room', () {
      final report = campus.matchDevices([
        device('d1', [
          identity(
            'n1',
            kind: SourceKind.netdisco,
            hostname: 'sci-124-cp1.av.example.edu',
          ),
        ]),
      ]);
      expect(report.devices.single.roomId, 'sci-124');
      expect(
        report.assignments.single.evidence.single.field,
        MatchField.hostname,
      );
    });

    test('an address alone assigns the building through its subnet', () {
      final report = campus.matchDevices([
        device('d1', [identity('p1', kind: SourceKind.ping, ip: ipIn(4))]),
      ]);
      final d = report.devices.single;
      expect(d.buildingId, 'qry');
      expect(d.roomId, isNull);
      final a = report.assignments.single;
      expect(a.method, MatchMethod.subnet);
      expect(a.evidence.single.field, MatchField.address);
      expect(report.reviewItems, isEmpty);
    });

    test('the best identity wins', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'Lobby'),
          identity('a', kind: SourceKind.avsm, hostname: 'LIB-212-CP1'),
        ]),
      ]);
      expect(report.devices.single.roomId, 'lib-212');
      expect(report.assignments.single.evidence.first.identityKey, 'avsm/a');
    });

    test('a building-only match takes the room of an agreeing match', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'Lecture Hall Complex'),
          identity('n', kind: SourceKind.netdisco, hostname: 'Lecture-124'),
        ]),
        device('d2', [
          identity('g', roomHint: 'Science Hall'),
          identity('n', kind: SourceKind.netdisco, hostname: 'SCI-130-PROJ1'),
        ]),
      ]);
      final a = report.assignments.first;
      expect(a.conflict, isFalse);
      expect(a.buildingId, 'lhc');
      expect(a.roomId, 'lhc-124');
      expect(a.roomNumber, '124');
      expect(a.best?.text, 'Lecture-124');
      expect(a.explanation, contains('The room comes from "Lecture-124"'));
      expect(report.devices.first.roomId, 'lhc-124');
      // A room not on record is proposed from the agreeing match.
      expect(report.proposals.single.suggestedId, 'sci-130');
      expect(report.reviewItems, isEmpty);
    });

    test('a manual assignment is never overridden', () {
      final original = device(
        'd1',
        [identity('1', roomHint: 'SCI 124', hostname: 'SCI-124-PROJ1')],
        roomId: 'lib-101',
        buildingId: 'lib',
        manual: true,
      );
      final report = campus.matchDevices([original]);
      expect(report.devices.single, same(original));
      final a = report.assignments.single;
      expect(a.isManual, isTrue);
      expect(a.roomId, 'lib-101');
      expect(a.roomNumber, '101');
      expect(report.reviewItems, isEmpty);
      expect(report.proposals, isEmpty);
    });

    test('a manual assignment with no room keeps that too', () {
      final original = device('d1', [
        identity('1', roomHint: 'SCI 124'),
      ], manual: true);
      expect(campus.matchDevices([original]).devices.single.roomId, isNull);
    });

    test('identities that agree are not a conflict', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'SCI 0124', ip: ipIn(0)),
          identity('a', kind: SourceKind.avsm, hostname: 'sci124-proj1'),
          identity('p', kind: SourceKind.ping, ip: ipIn(0, 9)),
        ]),
      ]);
      expect(report.assignments.single.conflict, isFalse);
      expect(report.devices.single.roomId, 'sci-124');
      expect(report.reviewItems, isEmpty);
    });

    test('identities in different buildings conflict and assign nothing', () {
      final report = campus.matchDevices([
        device(
          'd1',
          [
            identity('g', roomHint: 'SCI 124'),
            identity('a', kind: SourceKind.avsm, hostname: 'LIB-101-PROJ1'),
          ],
          roomId: 'sci-124',
          buildingId: 'sci',
        ),
      ]);
      final a = report.assignments.single;
      expect(a.conflict, isTrue);
      expect(a.isAssigned, isFalse);
      expect(report.devices.single.roomId, isNull);
      expect(report.devices.single.buildingId, isNull);
      final review = report.reviewItems.single;
      expect(review.reason, ReviewReason.conflict);
      expect(review.subject, ReviewSubject.device);
      expect(review.subjectId, 'd1');
      expect(review.label, 'Device d1');
      expect(
        {for (final c in review.candidates) c.buildingId: c.roomId},
        {'sci': 'sci-124', 'lib': 'lib-101'},
      );
      expect(
        review.explanation,
        'Identities of this device point to different places. '
        'gve/g room name "SCI 124" gives Science Hall room 124 '
        '(high confidence). '
        'avsm/a hostname "LIB-101-PROJ1" gives Alder Library room 101 '
        '(high confidence). No assignment is made.',
      );
      expect(report.proposals, isEmpty);
    });

    test('rooms in one building conflict and assign the building', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'SCI 124'),
          identity('a', kind: SourceKind.avsm, hostname: 'SCI-212-PROJ1'),
        ]),
      ]);
      final a = report.assignments.single;
      expect(a.conflict, isTrue);
      expect(a.buildingId, 'sci');
      expect(a.roomId, isNull);
      expect(report.reviewItems.single.reason, ReviewReason.conflict);
    });

    test('a more confident identity wins a conflict, still reviewed', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'Kestrel-101'),
          identity('a', kind: SourceKind.avsm, hostname: 'SCI-124-PROJ1'),
        ]),
      ]);
      expect(report.devices.single.roomId, 'sci-124');
      expect(report.assignments.single.conflict, isTrue);
      expect(report.reviewItems.single.reason, ReviewReason.conflict);
    });

    test('a low-confidence match is reviewed, not assigned', () {
      final report = campus.matchDevices([
        device('d1', [identity('g', roomHint: 'PerfArts-124')]),
      ]);
      expect(report.devices.single.roomId, isNull);
      final review = report.reviewItems.single;
      expect(review.reason, ReviewReason.lowConfidence);
      expect(review.candidates.first.buildingId, 'pac');
      expect(review.candidates.first.roomId, 'pac-124');
    });

    test('an unmatched device is reviewed and its old room cleared', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'Storage closet'),
        ], roomId: 'sci-124'),
        device('d2', []),
      ]);
      expect(report.devices.first.roomId, isNull);
      expect(report.reviewItems.map((r) => r.reason), [
        ReviewReason.unmatched,
        ReviewReason.unmatched,
      ]);
      expect(
        report.assignments.last.explanation,
        'No identity of this device has a room name, hostname or address.',
      );
    });

    test('retired devices are matched but never reviewed or proposed', () {
      final report = campus.matchDevices([
        device('d1', [identity('g', roomHint: 'Storage')], retired: true),
        device('d2', [identity('h', roomHint: 'SCI 999')], retired: true),
      ]);
      expect(report.reviewItems, isEmpty);
      expect(report.proposals, isEmpty);
    });

    test('rooms not on record become one proposal per room', () {
      final report = campus.matchDevices([
        device('d1', [identity('1', roomHint: 'SCI 130')]),
        device('d2', [identity('2', hostname: 'SCI-0130-PROJ1')]),
        device('d3', [identity('3', roomHint: 'Science Hall 130')]),
        device('d4', [identity('4', roomHint: 'LIB 7')]),
      ]);
      expect(report.devices.first.buildingId, 'sci');
      expect(report.devices.first.roomId, isNull);
      expect(report.proposals.map((p) => p.suggestedId), ['lib-7', 'sci-130']);
      final sci = report.proposals.last;
      expect(sci.number, '130');
      expect(sci.occurrences, 3);
      expect(sci.examples, ['SCI 130', 'SCI-0130-PROJ1', 'Science Hall 130']);
      expect(report.reviewItems, isEmpty);
    });

    test('a stricter assignAt sends medium matches to review', () {
      final strict = CampusMatcher(
        campusMatcher(),
        assignAt: MatchConfidence.high,
      );
      final report = strict.matchDevices([
        device('d1', [identity('g', roomHint: 'Kestrel-101')]),
      ]);
      expect(report.devices.single.roomId, isNull);
      expect(report.reviewItems.single.reason, ReviewReason.lowConfidence);
    });

    test('review items round-trip through JSON', () {
      final report = campus.matchDevices([
        device('d1', [
          identity('g', roomHint: 'SCI 124'),
          identity('a', kind: SourceKind.avsm, hostname: 'LIB-101-PROJ1'),
        ]),
      ]);
      final item = report.reviewItems.single;
      expect(MatchReviewItem.fromJson(item.toJson()), item);
    });
  });

  group('schedule', () {
    final start = DateTime.utc(2026, 12, 23, 15);
    ScheduleEntry entry(String location, {String? roomId}) => ScheduleEntry(
      sourceId: 'astra',
      locationText: location,
      roomId: roomId,
      start: start,
      end: start.add(const Duration(hours: 1)),
    );

    test('entries get the room their location matches', () {
      final report = campus.matchSchedule([
        entry('Science Hall - 124'),
        entry('SCI 0124'),
        entry('Alder Library Room 101'),
        entry('KBB 0B05'),
      ]);
      expect(report.entries.map((e) => e.roomId), [
        'sci-124',
        'sci-124',
        'lib-101',
        'bus-b05',
      ]);
      expect(report.reviewItems, isEmpty);
      expect(report.results.length, 4);
    });

    test('each distinct location is reviewed once, with a count', () {
      final report = campus.matchSchedule([
        entry('Nowhere', roomId: 'sci-124'),
        entry('Nowhere'),
        entry('Science Hall Lobby'),
        entry('PerfArts 124'),
      ]);
      expect(report.entries.map((e) => e.roomId), everyElement(isNull));
      expect(
        [
          for (final r in report.reviewItems)
            (r.subjectId, r.reason, r.occurrences),
        ],
        [
          ('Nowhere', ReviewReason.unmatched, 2),
          ('Science Hall Lobby', ReviewReason.buildingOnly, 1),
          ('PerfArts 124', ReviewReason.lowConfidence, 1),
        ],
      );
      expect(report.reviewItems.first.subject, ReviewSubject.scheduleLocation);
      expect(report.reviewItems.last.candidates.first.roomId, 'pac-124');
    });

    test('an empty location is labelled for the review queue', () {
      final report = campus.matchSchedule([entry('')]);
      expect(report.reviewItems.single.label, '(no location)');
    });

    test('rooms not on record become proposals counted per entry', () {
      final report = campus.matchSchedule([
        entry('SCI 0130'),
        entry('Science Hall - 130'),
        entry('SCI 0130'),
      ]);
      expect(report.entries.map((e) => e.roomId), everyElement(isNull));
      final p = report.proposals.single;
      expect(p.suggestedId, 'sci-130');
      expect(p.occurrences, 3);
      expect(p.examples, ['SCI 0130', 'Science Hall - 130']);
      expect(report.reviewItems, isEmpty);
    });

    test('a room alias confirms a reviewed location on the next run', () {
      final withAlias = CampusMatcher(
        campusMatcher(
          roomList: [
            ...rooms,
            Room(
              id: 'sci-atrium',
              buildingId: 'sci',
              number: 'Atrium',
              aliases: ['Science Hall Lobby'],
            ),
          ],
        ),
      );
      final report = withAlias.matchSchedule([entry('Science Hall Lobby')]);
      expect(report.entries.single.roomId, 'sci-atrium');
      expect(report.reviewItems, isEmpty);
    });
  });

  test('fromConfig builds a matcher from the configuration', () {
    final config = AppConfig(buildings: buildings, rooms: rooms);
    final report = CampusMatcher.fromConfig(config).matchDevices([
      device('d1', [identity('1', roomHint: 'SCI 124')]),
    ]);
    expect(report.devices.single.roomId, 'sci-124');
  });
}
