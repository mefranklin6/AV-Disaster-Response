import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  // No rooms on record, so every match proposes one.
  final matcher = campusMatcher(roomList: const []);

  List<MatchResult> matchAll(List<(String, MatchTarget)> texts) => [
    for (final (text, target) in texts) matcher.match(text, target),
  ];

  test('one proposal per building and room number across spellings', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('SCI 124', MatchTarget.roomName),
        ('SCI 0124', MatchTarget.location),
        ('Science Hall - 124', MatchTarget.location),
        ('sci-124-proj1', MatchTarget.hostname),
        ('SCI 124A', MatchTarget.roomName),
        ('LIB 124', MatchTarget.roomName),
      ]),
    );
    expect(
      [for (final p in proposals) (p.buildingId, p.number, p.occurrences)],
      [('lib', '124', 1), ('sci', '124', 4), ('sci', '124A', 1)],
    );
    expect(proposals[1].examples, [
      'SCI 124',
      'SCI 0124',
      'Science Hall - 124',
    ]);
    expect(
      proposals[1].toRoom(),
      Room(id: 'sci-124', buildingId: 'sci', number: '124'),
    );
  });

  test('a blank room number is skipped, never a crash', () {
    MatchResult result(String buildingId, String number) => MatchResult(
      text: 'x',
      target: MatchTarget.location,
      buildingId: buildingId,
      roomNumber: number,
      confidence: MatchConfidence.high,
      method: MatchMethod.pattern,
      explanation: '',
    );
    expect(
      RoomProposals.collect([result('sci', '  '), result('sci', '#')]),
      isEmpty,
    );
    expect(
      RoomProposals.merge([
        RoomProposal(buildingId: 'sci', number: ' ', suggestedId: 'x'),
      ]),
      isEmpty,
    );
    expect(RoomProposals.collect([result('--', '!1')]).single.suggestedId, '1');
    expect(
      RoomProposals.collect([result('--', '\u00e91')]).single.suggestedId,
      '1',
    );
  });

  test('rooms already on record are not proposed', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('SCI 124', MatchTarget.roomName),
        ('SCI 130', MatchTarget.roomName),
      ]),
      existing: [Room(id: 'x', buildingId: 'sci', number: '0124')],
    );
    expect(proposals.map((p) => p.number), ['130']);
  });

  test('suggested IDs avoid existing room IDs and each other', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('SCI 130', MatchTarget.roomName),
        ('SCI B05', MatchTarget.roomName),
      ]),
      existing: [Room(id: 'sci-130', buildingId: 'lib', number: '9')],
    );
    expect(proposals.map((p) => p.suggestedId), ['sci-b05', 'sci-130-2']);
  });

  test('the most frequent spelling names the proposal', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('SCI B5', MatchTarget.roomName),
        ('SCI B05', MatchTarget.roomName),
        ('SCI-B05-PROJ1', MatchTarget.hostname),
      ]),
    );
    expect(proposals.single.number, 'B05');
    expect(proposals.single.occurrences, 3);
  });

  test('proposals sort by building, then room number', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('SCI 212', MatchTarget.roomName),
        ('SCI 124A', MatchTarget.roomName),
        ('SCI B05', MatchTarget.roomName),
        ('SCI 124', MatchTarget.roomName),
        ('AH 1', MatchTarget.roomName),
      ]),
    );
    expect(
      [for (final p in proposals) '${p.buildingId} ${p.number}'],
      ['ah 1', 'sci B05', 'sci 124', 'sci 124A', 'sci 212'],
    );
  });

  test('low-confidence and building-only matches are not proposed', () {
    final proposals = RoomProposals.collect(
      matchAll([
        ('PerfArts-124', MatchTarget.roomName),
        ('Science Hall Lobby', MatchTarget.roomName),
        ('XYZ 1', MatchTarget.roomName),
      ]),
    );
    expect(proposals, isEmpty);
    expect(
      RoomProposals.collect(
        matchAll([('PerfArts-124', MatchTarget.roomName)]),
        minConfidence: MatchConfidence.low,
      ).single.buildingId,
      'pac',
    );
  });

  test('examples are capped', () {
    final proposals = RoomProposals.collect(
      matchAll([
        for (final text in ['SCI 1', 'SCI 01', 'SCI-1', 'SCI001', 'SCI 0001'])
          (text, MatchTarget.roomName),
      ]),
    );
    expect(proposals.single.examples, hasLength(RoomProposal.maxExamples));
    expect(proposals.single.occurrences, 5);
  });

  test('merge combines device and schedule proposals', () {
    final devices = RoomProposals.collect(
      matchAll([('SCI 130', MatchTarget.roomName)]),
    );
    final schedule = RoomProposals.collect(
      matchAll([
        ('Science Hall - 130', MatchTarget.location),
        ('SCI 0130', MatchTarget.location),
        ('LIB 5', MatchTarget.location),
      ]),
    );
    final merged = RoomProposals.merge(
      [...devices, ...schedule],
      existing: [Room(id: 'lib-5', buildingId: 'lib', number: '5')],
    );
    expect(merged.single.suggestedId, 'sci-130');
    expect(merged.single.occurrences, 3);
    expect(merged.single.examples, [
      'SCI 130',
      'Science Hall - 130',
      'SCI 0130',
    ]);
  });

  test('proposals round-trip through JSON', () {
    final p = RoomProposals.collect(
      matchAll([('SCI 130', MatchTarget.roomName)]),
    ).single;
    expect(RoomProposal.fromJson(p.toJson()), p);
  });
}
