import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('JSON round trip', () {
    test('GeoPoint and NamedPlace', () {
      expect(
        roundTrip(shopPoint, (v) => v.toJson(), GeoPoint.fromJson),
        shopPoint,
      );
      final place = campus.shopLocations.first;
      expect(roundTrip(place, (v) => v.toJson(), NamedPlace.fromJson), place);
    });

    test('Campus', () {
      expect(roundTrip(campus, (v) => v.toJson(), Campus.fromJson), campus);
    });

    test('Building, with and without optional fields', () {
      for (final b in [scienceHall, library]) {
        expect(roundTrip(b, (v) => v.toJson(), Building.fromJson), b);
      }
    });

    test('Room, with and without optional fields', () {
      for (final r in [sci124, lib10]) {
        expect(roundTrip(r, (v) => v.toJson(), Room.fromJson), r);
      }
      expect(lib10.weight, 1.0);
    });

    test('SourceConfig', () {
      final decoded = roundTrip(
        gveSource,
        (v) => v.toJson(),
        SourceConfig.fromJson,
      );
      expect(decoded, gveSource);
      expect(decoded.kind, same(SourceKind.gve));
    });

    test('SourceHealth', () {
      final health = SourceHealth(
        sourceId: 'gve-main',
        status: SourceStatus.unreachable,
        lastAttempt: t0,
        lastSuccess: t0.subtract(const Duration(minutes: 4)),
        message: 'Could not connect to gve.campus.example.edu.',
      );
      expect(
        roundTrip(health, (v) => v.toJson(), SourceHealth.fromJson),
        health,
      );
      final never = SourceHealth.neverRun('x');
      expect(roundTrip(never, (v) => v.toJson(), SourceHealth.fromJson), never);
    });

    test('DeviceIdentity', () {
      expect(
        roundTrip(gveProjector, (v) => v.toJson(), DeviceIdentity.fromJson),
        gveProjector,
      );
    });

    test('Observation and SourceSnapshot', () {
      expect(
        roundTrip(offlineReading, (v) => v.toJson(), Observation.fromJson),
        offlineReading,
      );
      final snapshot = SourceSnapshot(
        sourceId: 'gve-main',
        fetchedAt: t0,
        identities: [gveProjector],
        observations: [offlineReading],
        health: SourceHealth(
          sourceId: 'gve-main',
          status: SourceStatus.ok,
          lastAttempt: t0,
          lastSuccess: t0,
        ),
      );
      expect(
        roundTrip(snapshot, (v) => v.toJson(), SourceSnapshot.fromJson),
        snapshot,
      );
    });

    test('Device and FusedStatus', () {
      final device = Device(
        id: 'dev-1',
        identities: [gveProjector],
        roomId: 'sci-124',
        buildingId: 'sci',
        displayName: 'SCI 124 Projector',
        deviceType: 'projector',
        critical: true,
        manualRoomAssignment: true,
      );
      expect(roundTrip(device, (v) => v.toJson(), Device.fromJson), device);
      expect(device.macs, {'AA:BB:CC:00:11:22'});
      expect(device.sourceIds, {'gve-main'});

      final status = FusedStatus(
        deviceId: 'dev-1',
        state: DeviceState.offline,
        perSource: {'gve-main': offlineReading},
        since: t0,
      );
      expect(
        roundTrip(status, (v) => v.toJson(), FusedStatus.fromJson),
        status,
      );
    });

    test('ScheduleEntry', () {
      final entry = ScheduleEntry(
        sourceId: 'astra',
        locationText: 'SCI 124',
        roomId: 'sci-124',
        start: t0,
        end: t0.add(const Duration(minutes: 75)),
        eventType: 'Lecture',
        headcount: 180,
      );
      expect(
        roundTrip(entry, (v) => v.toJson(), ScheduleEntry.fromJson),
        entry,
      );
      expect(entry.toJson().keys, isNot(contains('instructor')));
    });

    test('Priority and PriorityReason', () {
      for (final p in [...Priority.levels, Priority.unknown]) {
        expect(roundTrip(p, (v) => v.toJson(), Priority.fromJson), same(p));
      }
      final reason = PriorityReason(PriorityReasonCode.inSession, {
        'minutesRemaining': 22,
        'end': '2026-09-01T14:20:00.000Z',
      });
      expect(
        roundTrip(reason, (v) => v.toJson(), PriorityReason.fromJson),
        reason,
      );
    });

    test('network baseline types', () {
      const subnet = SubnetSpec(
        cidr: '10.20.30.0/24',
        label: 'Science AV VLAN',
        buildingId: 'sci',
      );
      expect(roundTrip(subnet, (v) => v.toJson(), SubnetSpec.fromJson), subnet);

      final scan = ScanResult(
        ip: '10.20.30.40',
        mac: 'AA:BB:CC:00:11:22',
        hostname: 'sci-124-proj1',
        ouiVendor: 'Example AV Inc.',
        seenAt: t0,
        roundTrip: const Duration(milliseconds: 3),
      );
      expect(roundTrip(scan, (v) => v.toJson(), ScanResult.fromJson), scan);

      final entry = BaselineEntry.fromScan(scan).copyWith(
        lastSeen: t0.add(const Duration(days: 1)),
        coveredBySourceIds: {'gve-main', 'avsm'},
      );
      expect(
        roundTrip(entry, (v) => v.toJson(), BaselineEntry.fromJson),
        entry,
      );

      final baseline = NetworkBaseline(
        id: 'fall',
        label: 'Fall term',
        createdAt: t0,
        subnets: const [subnet],
        entries: [entry],
        version: 3,
      );
      expect(
        roundTrip(baseline, (v) => v.toJson(), NetworkBaseline.fromJson),
        baseline,
      );
    });

    test('Incident with every nested type', () {
      final incident = Incident(
        id: 'inc-1',
        state: IncidentState.active,
        kind: IncidentKind.power,
        openedAt: t0,
        trigger: const AutoTrigger('minNewOffline'),
        patternHints: [
          PatternHint(
            kind: PatternKind.buildingWide,
            facts: {'buildingId': 'sci', 'offline': 18, 'total': 20},
            text: '18 of 20 devices in Science Hall are offline.',
          ),
        ],
        affectedDeviceIds: {'dev-2', 'dev-1'},
        timeline: [
          TimelineEntry(
            at: t0,
            kind: TimelineKind.detection,
            text: 'Rule minNewOffline fired.',
          ),
        ],
        roomWork: {
          'sci-124': RoomWork(
            roomId: 'sci-124',
            state: RoomWorkState.assigned,
            technicianId: 'tech-1',
            updatedAt: t0,
            note: 'Locked, key requested',
          ),
          'lib-10': RoomWork(
            roomId: 'lib-10',
            state: RoomWorkState.inProgress,
            technicianId: 'tech-1',
            updatedAt: t0,
            startedAt: t0,
          ),
        },
      );
      expect(
        roundTrip(incident, (v) => v.toJson(), Incident.fromJson),
        incident,
      );

      final closed = incident.copyWith(
        state: IncidentState.closed,
        closedAt: t0.add(const Duration(hours: 2)),
        patternHints: const [],
      );
      final manual = Incident(
        id: 'inc-2',
        openedAt: t0,
        trigger: const ManualTrigger(),
      );
      for (final i in [closed, manual]) {
        expect(roundTrip(i, (v) => v.toJson(), Incident.fromJson), i);
      }
    });

    test('Technician with each start kind', () {
      const technicians = [
        Technician(id: 't1', label: 'Tech 1'),
        Technician(id: 't2', label: 'Tech 2', start: StartAtPlace('annex')),
        Technician(
          id: 't3',
          label: 'Tech 3',
          start: StartAtPoint(GeoPoint(44.01, -93.01)),
          available: false,
        ),
      ];
      for (final t in technicians) {
        expect(roundTrip(t, (v) => v.toJson(), Technician.fromJson), t);
      }
      expect(technicians[0].startPoint(campus), shopPoint);
      expect(technicians[1].startPoint(campus), campus.shopLocations[1].point);
    });

    test('AppSettings defaults and customized values', () {
      const defaults = AppSettings();
      expect(
        roundTrip(defaults, (v) => v.toJson(), AppSettings.fromJson),
        defaults,
      );
      final custom = defaults.copyWith(
        priority: const PrioritySettings(
          inSessionRemainingMinutes: 20,
          unknownSchedulePriority: 3,
          useHeadcount: true,
        ),
        travel: const TravelSettings(
          walkingSpeedMps: 1.1,
          pairOverrides: [
            TravelOverride(
              fromBuildingId: 'sci',
              toBuildingId: 'lib',
              minutes: 7,
            ),
          ],
        ),
        polling: const PollingSettings(
          normalIntervals: {SourceKind.gve: Duration(minutes: 5)},
        ),
        matching: const MatchingSettings(
          aliases: [AliasEntry(alias: 'Sci Hall', buildingId: 'sci')],
          subnetBuildings: [
            SubnetBuilding(cidr: '10.20.30.0/24', buildingId: 'sci'),
          ],
        ),
        retention: const RetentionSettings(scheduleDays: 7),
      );
      expect(
        roundTrip(custom, (v) => v.toJson(), AppSettings.fromJson),
        custom,
      );
    });

    test('settings missing from JSON take defaults', () {
      expect(AppSettings.fromJson(<String, Object?>{}), const AppSettings());
      expect(
        DetectionSettings.fromJson({'minNewOffline': 8}),
        const DetectionSettings(minNewOffline: 8),
      );
    });

    test('AppConfig', () {
      final config = AppConfig(
        campus: campus,
        buildings: [scienceHall, library],
        rooms: [sci124, lib10],
        sources: [gveSource],
        technicians: const [
          Technician(id: 't1', label: 'Tech 1', start: StartAtPlace('shop')),
        ],
        subnets: const [SubnetSpec(cidr: '10.20.30.0/24', label: 'Sci AV')],
        baselines: [NetworkBaseline(id: 'b', createdAt: t0, subnets: const [])],
      );
      expect(roundTrip(config, (v) => v.toJson(), AppConfig.fromJson), config);
      expect(config.validate(), isEmpty);

      final slim = AppConfig.fromJson(config.toJson(includeBaselines: false));
      expect(slim.baselines, isEmpty);
    });

    test('an empty AppConfig round-trips', () {
      final empty = AppConfig();
      expect(roundTrip(empty, (v) => v.toJson(), AppConfig.fromJson), empty);
      expect(empty.isConfigured, isFalse);
    });
  });

  group('forward compatibility', () {
    test('an unknown source kind loads and keeps its name', () {
      final json = gveSource.toJson()..['kind'] = 'xioCloud';
      final config = SourceConfig.fromJson(json);
      expect(config.kind.isKnown, isFalse);
      expect(config.kind.name, 'xioCloud');
      expect(config.toJson()['kind'], 'xioCloud');
      expect(SourceKind.fromName('xioCloud'), same(config.kind));
    });

    test('unknown enum values fall back instead of throwing', () {
      final obs = Observation.fromJson(
        offlineReading.toJson()..['state'] = 'sleeping',
      );
      expect(obs.state, ObservedState.unknown);
      final entry = TimelineEntry.fromJson({
        'at': '2026-09-01T13:05:00Z',
        'kind': 'futureKind',
        'text': 'x',
      });
      expect(entry.kind, TimelineKind.note);
    });

    test('pattern hints of unknown kinds are skipped', () {
      final json = Incident(
        id: 'i',
        openedAt: t0,
        trigger: const ManualTrigger(),
      ).toJson();
      json['patternHints'] = [
        {'kind': 'cosmicRays', 'facts': <String, Object?>{}, 'text': 'x'},
        {'kind': 'subnet', 'facts': <String, Object?>{}, 'text': 'y'},
      ];
      final incident = Incident.fromJson(json);
      expect(incident.patternHints.map((h) => h.kind), [PatternKind.subnet]);
    });

    test('a newer config schema is refused with a clear message', () {
      final json = AppConfig().toJson()..['schemaVersion'] = 99;
      expect(
        () => AppConfig.fromJson(json),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('schema version 99'),
          ),
        ),
      );
    });

    test('a file that is not a config is refused', () {
      expect(
        () => AppConfig.fromJson({'schemaVersion': 1}),
        throwsFormatException,
      );
    });

    test('malformed fields name the key, not the value', () {
      expect(
        () => Room.fromJson({'id': 'r', 'buildingId': 'b', 'number': 12345}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('"number"'), isNot(contains('12345'))),
          ),
        ),
      );
    });
  });

  group('model behaviour', () {
    test('DateTimes compare by instant across time zones', () {
      final local = Observation(
        sourceId: 's',
        nativeId: 'n',
        state: ObservedState.online,
        observedAt: t0.toLocal(),
      );
      final utc = Observation(
        sourceId: 's',
        nativeId: 'n',
        state: ObservedState.online,
        observedAt: t0,
      );
      expect(local, utc);
      expect(local.hashCode, utc.hashCode);
    });

    test('ScheduleEntry rejects an end before the start', () {
      expect(
        () => ScheduleEntry(
          sourceId: 's',
          locationText: 'x',
          start: t0,
          end: t0.subtract(const Duration(minutes: 1)),
        ),
        throwsArgumentError,
      );
    });

    test('ScheduleEntry session helpers', () {
      final entry = ScheduleEntry(
        sourceId: 's',
        locationText: 'x',
        start: t0,
        end: t0.add(const Duration(hours: 1)),
      );
      expect(entry.isInSessionAt(t0), isTrue);
      expect(entry.isInSessionAt(entry.end), isFalse);
      expect(
        entry.remainingAt(t0.add(const Duration(minutes: 45))),
        const Duration(minutes: 15),
      );
    });

    test('Priority sorts P1 first and unknown last', () {
      final sorted = [Priority.unknown, Priority.p3, Priority.p1, Priority.p5]
        ..sort();
      expect(sorted, [Priority.p1, Priority.p3, Priority.p5, Priority.unknown]);
      expect(Priority.of(2), same(Priority.p2));
      expect(() => Priority.of(6), throwsRangeError);
    });

    test('IncidentState transitions', () {
      expect(IncidentState.suspected.canMoveTo(IncidentState.active), isTrue);
      expect(IncidentState.recovering.canMoveTo(IncidentState.active), isTrue);
      expect(IncidentState.closed.canMoveTo(IncidentState.active), isFalse);
      expect(
        IncidentState.suspected.canMoveTo(IncidentState.recovering),
        isFalse,
      );
    });

    test('Building centroid falls back from polygon to mean to entrance', () {
      final c = scienceHall.centroid!;
      expect(c.lat, closeTo(44.0005, 1e-9));
      expect(c.lon, closeTo(-92.9995, 1e-9));

      final line = Building(
        id: 'l',
        name: 'Line',
        outline: const [GeoPoint(1, 1), GeoPoint(3, 3)],
      );
      expect(line.centroid, const GeoPoint(2, 2));

      final pin = Building(
        id: 'p',
        name: 'Pin',
        entrance: const GeoPoint(5, 6),
      );
      expect(pin.centroid, const GeoPoint(5, 6));
      expect(library.centroid, isNull);
    });

    test('GeoPoint distance is about 111 km per degree of latitude', () {
      expect(
        const GeoPoint(44, -93).distanceTo(const GeoPoint(45, -93)),
        closeTo(111195, 50),
      );
    });

    test('TravelSettings helpers', () {
      const travel = TravelSettings(
        pairOverrides: [
          TravelOverride(fromBuildingId: 'a', toBuildingId: 'b', minutes: 9),
        ],
      );
      expect(travel.serviceMinutesFor('Projector'), 5);
      expect(travel.serviceMinutesFor('Fog machine'), 5);
      expect(travel.serviceMinutesFor('Display'), 3);
      expect(travel.overrideMinutes('b', 'a'), 9);
      expect(travel.overrideMinutes('a', 'c'), isNull);
      expect(travel.walkingMinutes(1000), closeTo(1000 * 1.3 / 1.3 / 60, 1e-9));
    });

    test('PollingSettings falls back for unknown kinds', () {
      const polling = PollingSettings();
      expect(polling.intervalFor(SourceKind.gve), const Duration(minutes: 2));
      expect(
        polling.intervalFor(SourceKind.gve, incident: true),
        const Duration(seconds: 30),
      );
      expect(
        polling.intervalFor(SourceKind.fromName('future')),
        const Duration(minutes: 2),
      );
      expect(polling.staleAfter(SourceKind.gve), const Duration(minutes: 6));
    });
  });
}
