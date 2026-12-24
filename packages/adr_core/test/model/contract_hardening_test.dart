// Regression tests for the contract review: normalizer edge cases, lossless
// JSON, forward compatibility, read-only collections, cross-reference
// validation and redaction.

import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  group('normalizers', () {
    test('MAC addresses may drop leading zeros per octet', () {
      expect(MacAddress.normalize('0:1b:2c:3d:4e:5f'), '00:1B:2C:3D:4E:5F');
      expect(MacAddress.normalize('a-b-c-d-e-f'), '0A:0B:0C:0D:0E:0F');
      expect(MacAddress.normalize('0:1b-2c:3d:4e:5f'), isNull);
      expect(MacAddress.normalize('0:0:0:0:0:0'), isNull);
      expect(MacAddress.normalize('123:1b:2c:3d:4e:5f'), isNull);
    });

    test('address-like text never becomes a hostname key', () {
      for (final input in [
        '10.1.2.300',
        '010.001.002.003',
        '10.1.2',
        '12345',
        '12345.campus.example.edu',
        'localhost',
        'LOCALHOST.',
        'fe80::1',
      ]) {
        expect(Hostname.shortName(input), isNull, reason: input);
      }
      expect(Hostname.shortName('3com-switch.example.edu'), '3com-switch');
    });

    test('Ipv4Cidr.containsValue matches contains', () {
      final net = Ipv4Cidr.tryParse('10.20.30.0/24')!;
      expect(net.containsValue(Ipv4.parse('10.20.30.9')!), isTrue);
      expect(net.containsValue(Ipv4.parse('10.20.31.9')!), isFalse);
    });
  });

  group('time zones', () {
    test('decoded timestamps are UTC whatever the offset in the text', () {
      for (final text in [
        '2026-09-01T13:05:00Z',
        '2026-09-01T08:05:00-05:00',
        '2026-09-01T08:05:00',
      ]) {
        final entry = TimelineEntry.fromJson({
          'at': text,
          'kind': 'note',
          'text': 'x',
        });
        expect(entry.at.isUtc, isTrue, reason: text);
      }
      final offset = TimelineEntry.fromJson({
        'at': '2026-09-01T08:05:00-05:00',
        'kind': 'note',
        'text': 'x',
      });
      expect(offset.at, DateTime.utc(2026, 9, 1, 13, 5));
    });

    test('encoded timestamps always carry Z', () {
      final local = DateTime(2026, 9, 1, 8, 5);
      final json = TimelineEntry(
        at: local,
        kind: TimelineKind.note,
        text: 'x',
      ).toJson();
      expect(json['at'], endsWith('Z'));
      expect(TimelineEntry.fromJson(json).at.isAtSameMomentAs(local), isTrue);
    });
  });

  group('lossless JSON', () {
    test('ScanResult keeps sub-millisecond round trips', () {
      final scan = ScanResult(
        ip: '10.20.30.40',
        seenAt: t0,
        roundTrip: const Duration(microseconds: 1534),
      );
      expect(roundTrip(scan, (v) => v.toJson(), ScanResult.fromJson), scan);
      final legacy = ScanResult.fromJson({
        'ip': '10.20.30.40',
        'seenAt': '2026-09-01T13:05:00Z',
        'roundTripMs': 3,
      });
      expect(legacy.roundTrip, const Duration(milliseconds: 3));
    });

    test('baseline retirement round-trips and survives copies', () {
      final entry = BaselineEntry(
        ip: '10.20.30.40',
        firstSeen: t0,
        lastSeen: t0,
      ).retire(t0.add(const Duration(hours: 1)));
      expect(entry.retired, isTrue);
      expect(
        roundTrip(entry, (v) => v.toJson(), BaselineEntry.fromJson),
        entry,
      );
      final back = entry.unretire();
      expect(back.retired, isFalse);
      expect(back.retiredAt, isNull);
      final baseline = NetworkBaseline(
        id: 'b',
        createdAt: t0,
        entries: [entry],
      );
      expect(baseline.entryFor(' 10.20.30.40 '), entry);
    });

    test('toJson returns fresh, mutable collections', () {
      final json = scienceHall.toJson();
      (json['aliases']! as List).add('extra');
      expect(scienceHall.aliases, isNot(contains('extra')));
      final roomJson = sci124.toJson();
      (roomJson['aliases']! as List).add('extra');
      expect(sci124.aliases, isNot(contains('extra')));
    });
  });

  group('forward compatibility', () {
    test('Priority reads odd values as unknown instead of throwing', () {
      for (final value in [6, 0, 'p1', 'urgent', null, 2.5]) {
        expect(
          Priority.fromJson(value),
          same(Priority.unknown),
          reason: '$value',
        );
      }
      expect(Priority.fromJson(2.0), same(Priority.p2));
    });

    test('an unknown incident state loads as active', () {
      final json = Incident(
        id: 'i',
        openedAt: t0,
        trigger: const ManualTrigger(),
      ).toJson()..['state'] = 'escalated';
      expect(Incident.fromJson(json).state, IncidentState.active);
    });

    test('an unknown source status is never treated as usable', () {
      final health = SourceHealth.fromJson({
        'sourceId': 's',
        'status': 'throttled',
      });
      expect(health.status.isUsable, isFalse);
    });

    test('matching patterns with unknown targets are skipped', () {
      final settings = MatchingSettings.fromJson({
        'patterns': [
          {'id': 'a', 'regex': '^(A)(1)', 'target': 'macAddress'},
          {'id': 'b', 'regex': '^(B)(2)', 'target': 'hostname'},
        ],
      });
      expect(settings.patterns.map((p) => p.id), ['b']);
    });
  });

  group('technicians and incidents', () {
    test('a technician position round-trips and drives the plan origin', () {
      final tech = const Technician(
        id: 't1',
        label: 'Tech 1',
      ).movedTo('sci', t0);
      expect(roundTrip(tech, (v) => v.toJson(), Technician.fromJson), tech);
      Building? lookup(String id) => id == 'sci' ? scienceHall : null;
      expect(tech.origin(campus, lookup), scienceHall.travelPoint);
      expect(
        tech.copyWith(clearPosition: true).origin(campus, lookup),
        shopPoint,
      );
      expect(
        tech.copyWith(currentBuildingId: 'gone').origin(campus, lookup),
        shopPoint,
      );
    });

    test('an incident keeps its on-duty technicians', () {
      final incident =
          Incident(
                id: 'i',
                state: IncidentState.active,
                openedAt: t0,
                trigger: const ManualTrigger(),
              )
              .withTechnician(const Technician(id: 't1', label: 'Tech 1'))
              .withTechnician(const Technician(id: 't2', label: 'Tech 2'))
              .withTechnician(
                const Technician(id: 't1', label: 'Tech 1').movedTo('sci', t0),
              );
      // A replaced technician keeps their place in the list.
      expect(incident.technicians.map((t) => t.id), ['t1', 't2']);
      expect(incident.technicians.first.currentBuildingId, 'sci');
      expect(
        roundTrip(incident, (v) => v.toJson(), Incident.fromJson),
        incident,
      );
      expect(incident.withoutTechnician('t2').technicians.map((t) => t.id), [
        't1',
      ]);
    });
  });

  group('read-only collections', () {
    test('settings collections cannot be changed through the model', () {
      const settings = AppSettings();
      expect(
        () => settings.priority.plannerWeights[1] = 0,
        throwsUnsupportedError,
      );
      expect(() => settings.matching.patterns.clear(), throwsUnsupportedError);
      expect(
        () => settings.matching.aliases.add(
          const AliasEntry(alias: 'x', buildingId: 'sci'),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => settings.polling.normalIntervals[SourceKind.gve] = Duration.zero,
        throwsUnsupportedError,
      );
      expect(
        () => settings.travel.defaultServiceMinutes['projector'] = 0,
        throwsUnsupportedError,
      );
      expect(
        () => settings.travel.pairOverrides.add(
          const TravelOverride(
            fromBuildingId: 'a',
            toBuildingId: 'b',
            minutes: 1,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('a mutable map passed to a const constructor is not exposed', () {
      final weights = {1: 100.0, 2: 40.0, 3: 20.0, 4: 5.0, 5: 1.0};
      final settings = PrioritySettings(plannerWeights: weights);
      expect(() => settings.plannerWeights[1] = 1, throwsUnsupportedError);
      expect(settings.weightFor(Priority.p1), 100);
      expect(settings.weightFor(Priority.unknown), 1);
    });
  });

  group('validation', () {
    test('match patterns must have the capture groups they name', () {
      const pattern = MatchPattern(
        id: 'p',
        regex: r'^([A-Z]+)\d+',
        target: MatchTarget.roomName,
      );
      expect(pattern.groupCount, 1);
      expect(pattern.validate().map((i) => i.path), contains('roomGroup'));
      expect(
        MatchingSettings.defaultPatterns.expand((p) => p.validate()),
        isEmpty,
      );
    });

    test('AppConfig checks building references everywhere', () {
      final config = AppConfig(
        campus: campus.copyWith(
          shopLocations: [...campus.shopLocations, campus.shopLocations.first],
        ),
        buildings: [
          scienceHall,
          Building(id: ' ', name: 'Blank'),
        ],
        subnets: const [
          SubnetSpec(cidr: '10.0.0.0/24', label: 'x', buildingId: 'nope'),
        ],
        sources: [
          SourceConfig(
            id: 's',
            kind: SourceKind.gve,
            label: 'GVE',
            baseUrl: Uri.parse('https:/GVE'),
          ),
        ],
        technicians: [
          const Technician(id: 't', label: 'Tech').movedTo('nope', t0),
        ],
        settings: const AppSettings(
          matching: MatchingSettings(
            aliases: [AliasEntry(alias: 'Old Sci', buildingId: 'nope')],
            subnetBuildings: [
              SubnetBuilding(cidr: '10.1.0.0/24', buildingId: 'nope'),
            ],
          ),
          travel: TravelSettings(
            pairOverrides: [
              TravelOverride(
                fromBuildingId: 'sci',
                toBuildingId: 'nope',
                minutes: 4,
              ),
            ],
          ),
        ),
      );
      final paths = config.validate().map((i) => i.path).toSet();
      expect(
        paths,
        containsAll([
          'buildings.1.id',
          'campus.shopLocations.2.id',
          'subnets.0.buildingId',
          'sources.0.baseUrl',
          'technicians.0.currentBuildingId',
          'settings.matching.aliases.0.buildingId',
          'settings.matching.subnetBuildings.0.buildingId',
          'settings.travel.pairOverrides.0.toBuildingId',
        ]),
      );
      expect(
        paths,
        isNot(contains('settings.travel.pairOverrides.0.fromBuildingId')),
      );
    });
  });

  group('secrets', () {
    test('a bad URL in a config file never echoes its text', () {
      expect(
        () => SourceConfig.fromJson({
          'id': 's',
          'kind': 'gve',
          'label': 'GVE',
          'baseUrl': 'https://svc:hunter2-pass@[bad',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'text',
            allOf(contains('"baseUrl"'), isNot(contains('hunter2-pass'))),
          ),
        ),
      );
    });

    test('URL fragments are dropped from source addresses', () {
      final source = SourceConfig(
        id: 's',
        kind: SourceKind.avsm,
        label: 'AVSM',
        baseUrl: Uri.parse('https://avsm.example.edu/#access_token=tok-1'),
      );
      expect(source.baseUrl.toString(), 'https://avsm.example.edu/');
      expect(jsonEncode(source.toJson()), isNot(contains('tok-1')));
    });

    test('identity extras drop secret-looking keys', () {
      final identity = DeviceIdentity(
        sourceId: 's',
        kind: SourceKind.gve,
        nativeId: '1',
        extra: const {'lampHours': '1200', 'adminPassword': 'p', 'pin': '1'},
      );
      expect(identity.extra.keys, ['lampHours']);
    });

    test('more secret key names are recognized', () {
      for (final key in ['passcode', 'snmpCommunity', 'sig', 'jwt', 'otp']) {
        expect(Redaction.isSecretKey(key), isTrue, reason: key);
      }
      for (final key in ['signal', 'sidebar', 'design', 'authMode']) {
        expect(Redaction.isSecretKey(key), isFalse, reason: key);
      }
    });

    test('redactText masks numeric JSON values and key: value pairs', () {
      final redacted = Redaction.redactText(
        '{"pin": 4321, "port": 443} token: tok-9f8e password : hunter2',
      );
      for (final secret in ['4321', 'tok-9f8e', 'hunter2']) {
        expect(redacted, isNot(contains(secret)), reason: secret);
      }
      expect(redacted, contains('"port": 443'));
    });

    test('redactText leaves the English word "basic" alone', () {
      const text = 'The server uses basic authentication.';
      expect(Redaction.redactText(text), text);
      expect(
        Redaction.redactText('sent Basic dXNlcjpwYXNz'),
        isNot(contains('dXNlcjpwYXNz')),
      );
    });

    test('redactUri masks secrets in the fragment', () {
      final uri = Redaction.redactUri(
        Uri.parse('https://h.example.edu/cb#access_token=tok-1&state=ok'),
      );
      expect(uri.toString(), isNot(contains('tok-1')));
      expect(uri.fragment, contains('state=ok'));
    });
  });
}
