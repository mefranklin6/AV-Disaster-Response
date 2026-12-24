import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

List<String> paths(List<ValidationIssue> issues) =>
    issues.map((i) => i.path).toList();

void main() {
  test('default settings are valid', () {
    expect(const AppSettings().validate(), isEmpty);
  });

  test('defaults match the documented rules', () {
    const s = AppSettings();
    expect(s.priority.inSessionRemainingMinutes, 15);
    expect(s.priority.startsWithinMinutes, 60);
    expect(s.priority.unknownSchedulePriority, 5);
    expect(s.priority.useHeadcount, isFalse);
    expect(s.priority.plannerWeights, {1: 100, 2: 40, 3: 20, 4: 5, 5: 1});
    expect(s.priority.weightFor(Priority.unknown), 1);
    expect(s.detection.minNewOffline, 5);
    expect(s.detection.newOfflineWindowMinutes, 10);
    expect(s.detection.buildingOfflinePercent, 50);
    expect(s.detection.buildingMinDevices, 3);
    expect(s.detection.minBuildings, 3);
    expect(s.detection.confirmPolls, 2);
    expect(s.travel.walkingSpeedMps, 1.3);
    expect(s.travel.detourFactor, 1.3);
    expect(s.travel.perRoomMinutes, 2);
  });

  test('priority settings reject out-of-range values', () {
    const bad = PrioritySettings(
      startsWithinMinutes: 0,
      unknownSchedulePriority: 7,
      plannerWeights: {1: 100, 2: 0, 3: 20, 4: 5, 6: 1},
    );
    expect(
      paths(bad.validate()),
      containsAll([
        'startsWithinMinutes',
        'unknownSchedulePriority',
        'plannerWeights.2',
        'plannerWeights.5',
        'plannerWeights',
      ]),
    );
  });

  test('detection settings require positive thresholds', () {
    const bad = DetectionSettings(
      minNewOffline: 0,
      buildingOfflinePercent: 120,
      minBuildings: 0,
      confirmPolls: 0,
    );
    expect(
      paths(bad.validate()),
      containsAll([
        'minNewOffline',
        'buildingOfflinePercent',
        'minBuildings',
        'confirmPolls',
      ]),
    );
  });

  test('travel and dispatch settings require sane values', () {
    expect(
      paths(
        const TravelSettings(walkingSpeedMps: 0, detourFactor: 0.5).validate(),
      ),
      containsAll(['walkingSpeedMps', 'detourFactor']),
    );
    expect(paths(const DispatchSettings(solverTimeBudgetMs: 0).validate()), [
      'solverTimeBudgetMs',
    ]);
  });

  test('polling intervals must be at least 5 seconds', () {
    const bad = PollingSettings(
      normalIntervals: {SourceKind.gve: Duration(seconds: 1)},
    );
    expect(paths(bad.validate()), ['normalSeconds.gve']);
  });

  test('matching patterns must compile and IDs must be unique', () {
    const bad = MatchingSettings(
      patterns: [
        MatchPattern(id: 'a', regex: '([A-Z]+', target: MatchTarget.roomName),
        MatchPattern(
          id: 'a',
          regex: r'^(\d+)',
          target: MatchTarget.hostname,
          roomGroup: 1,
        ),
      ],
      subnetBuildings: [SubnetBuilding(cidr: '10.0.0/8', buildingId: 'x')],
    );
    expect(
      paths(bad.validate()),
      containsAll([
        'patterns.0.regex',
        'patterns.1.id',
        'patterns.1.roomGroup',
        'subnetBuildings.0.cidr',
      ]),
    );
  });

  test('default matching patterns parse typical names', () {
    const matching = MatchingSettings();
    RegExpMatch? match(MatchTarget target, String text) =>
        matching.patternsFor(target).first.compile()!.firstMatch(text);

    final room = match(MatchTarget.roomName, 'SCI 124A')!;
    expect([room[1], room[2]], ['SCI', '124A']);
    final host = match(MatchTarget.hostname, 'SCI-124-PROJ1')!;
    expect([host[1], host[2]], ['SCI', '124']);
    final location = match(MatchTarget.location, 'LIB-10')!;
    expect([location[1], location[2]], ['LIB', '10']);
  });

  test('retention periods must be at least a day', () {
    expect(paths(const RetentionSettings(scheduleDays: 0).validate()), [
      'scheduleDays',
    ]);
  });

  test('AppSettings prefixes issues with the group name', () {
    const settings = AppSettings(detection: DetectionSettings(minBuildings: 0));
    expect(paths(settings.validate()), ['detection.minBuildings']);
  });

  test('AppConfig checks references, IDs and addresses', () {
    final config = AppConfig(
      campus: campus,
      buildings: [scienceHall, scienceHall],
      rooms: [
        Room(id: 'r1', buildingId: 'nowhere', number: '1', weight: 0),
        Room(id: 'r2', buildingId: 'sci', number: '2', pinnedPriority: 9),
      ],
      sources: [
        SourceConfig(
          id: 'g',
          kind: SourceKind.gve,
          label: 'GVE',
          baseUrl: Uri.parse('http://gve.campus.example.edu'),
        ),
        SourceConfig(
          id: 'mock',
          kind: SourceKind.gve,
          label: 'Mock',
          baseUrl: Uri.parse('http://127.0.0.1:8080'),
        ),
      ],
      technicians: const [
        Technician(id: 't', label: 'Tech', start: StartAtPlace('moon')),
      ],
      subnets: const [SubnetSpec(cidr: '10.0.0.0/8', label: 'Too big')],
    );
    expect(
      paths(config.validate()),
      unorderedEquals([
        'buildings.1.id',
        'rooms.0.buildingId',
        'rooms.0.weight',
        'rooms.1.pinnedPriority',
        'sources.0.baseUrl',
        'technicians.0.start',
        'subnets.0.cidr',
      ]),
    );
  });
}
