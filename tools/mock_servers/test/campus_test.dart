import 'dart:convert';

import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 12, 23, 10, 20);
  final campus = FakeCampus.generate(seed: 42, now: now);

  group('determinism', () {
    test('the same seed gives the same campus', () {
      final again = FakeCampus.generate(seed: 42, now: now);
      expect(jsonEncode(again.toJson()), jsonEncode(campus.toJson()));
      expect(
        again.schedule.map(_eventKey).toList(),
        campus.schedule.map(_eventKey).toList(),
      );
    });

    test('a different seed gives a different campus', () {
      final other = FakeCampus.generate(seed: 7, now: now);
      expect(
        other.devices.map((d) => d.mac).toList(),
        isNot(campus.devices.map((d) => d.mac).toList()),
      );
    });

    test('device data does not depend on the schedule reference time', () {
      final later = FakeCampus.generate(
        seed: 42,
        now: DateTime(2026, 12, 23, 15, 0),
      );
      expect(
        jsonEncode(later.toJson()['devices']),
        jsonEncode(campus.toJson()['devices']),
      );
    });

    test('several seeds generate without errors', () {
      for (var seed = 0; seed < 25; seed++) {
        final c = FakeCampus.generate(seed: seed, now: now);
        expect(c.buildings, hasLength(12));
        expect(c.devices.map((d) => d.ip).toSet(), hasLength(c.devices.length));
      }
    });
  });

  group('buildings and rooms', () {
    test('about 12 buildings within 1 km of the centre', () {
      expect(campus.buildings, hasLength(12));
      for (final b in campus.buildings) {
        expect(b.entrance.distanceTo(FakeCampus.center), lessThan(1000));
        expect(b.outline.length, greaterThanOrEqualTo(4));
        for (final p in b.outline) {
          expect(p.distanceTo(b.center), lessThan(100));
        }
      }
    });

    test('codes, subnets and hostname codes are unique', () {
      expect(campus.buildings.map((b) => b.code).toSet(), hasLength(12));
      expect(campus.buildings.map((b) => b.subnet).toSet(), hasLength(12));
      expect(
        campus.buildings.map((b) => b.hostnameCode).toSet(),
        hasLength(12),
      );
    });

    test('room numbers look real: 101-350, suffixes and basements', () {
      final numbers = campus.rooms.map((r) => r.number).toList();
      expect(numbers.any((n) => RegExp(r'^\d{3}[A-Z]$').hasMatch(n)), isTrue);
      expect(numbers.any((n) => RegExp(r'^B\d{2}$').hasMatch(n)), isTrue);
      for (final n in numbers.where((n) => !n.startsWith('B'))) {
        final value = int.parse(RegExp(r'^\d+').stringMatch(n)!);
        expect(value, inInclusiveRange(101, 350));
      }
      expect(campus.rooms.map((r) => r.id).toSet(), hasLength(numbers.length));
    });

    test('rooms are sorted low to high within a building', () {
      final lib = campus.buildings.firstWhere(
        (b) => b.rooms.any((r) => r.number.endsWith('A')),
      );
      final ordered = lib.rooms.map((r) => r.number).toList();
      final i = ordered.indexWhere((n) => n.endsWith('A'));
      expect(ordered[i - 1], ordered[i].substring(0, ordered[i].length - 1));
    });

    test('some rooms have switched PDUs', () {
      expect(campus.rooms.where((r) => r.hasSwitchedPdu), isNotEmpty);
      expect(campus.rooms.where((r) => !r.hasSwitchedPdu), isNotEmpty);
    });
  });

  group('naming variety', () {
    test('every naming style is used by some building', () {
      Set<Object> used(Object Function(BuildingNaming n) f) =>
          campus.naming.values.map(f).toSet();
      expect(used((n) => n.gve), GveRoomStyle.values.toSet());
      expect(used((n) => n.hostname), HostnameStyle.values.toSet());
      expect(used((n) => n.schedule), ScheduleLocationStyle.values.toSet());
      expect(used((n) => n.avsm), AvsmClientStyle.values.toSet());
    });

    test('GVE, schedule and hostnames spell rooms differently', () {
      final gve = campus.rooms.map((r) => r.names[CampusSource.gve]);
      final astra = campus.rooms.map((r) => r.names[CampusSource.astra]);
      expect(gve, contains(matches(RegExp(r'^[A-Z]+ \d'))));
      expect(gve, contains(matches(RegExp(r'^[A-Z][a-z]+-\d'))));
      expect(gve, contains(matches(RegExp(r'^[A-Z]+\d'))));
      expect(astra, contains(matches(RegExp(r' - \d'))));
      expect(astra, contains(matches(RegExp(r'^[A-Z]+ 0\d{3}'))));
      expect(astra, contains(matches(RegExp(r' Room \d'))));
      final hosts = campus.devices.map((d) => d.hostname);
      expect(hosts, contains(matches(RegExp(r'^[A-Z]+-\d+[A-Z]?-[A-Z]+\d$'))));
      expect(hosts, contains(matches(RegExp(r'^[a-z]+\d+[a-z]?-[a-z]+\d$'))));
      expect(hosts, contains(matches(RegExp(r'^[A-Z]+\d+[A-Z]?-[A-Z]+-\d$'))));
    });

    test('some sources use a variant building acronym', () {
      final variants = campus.buildings.where(
        (b) =>
            b.codeFor(CampusSource.gve) != b.code ||
            b.codeFor(CampusSource.astra) != b.code ||
            b.hostnameCode != b.code,
      );
      expect(variants.length, greaterThanOrEqualTo(4));
      final tamarack = campus.buildingByCode('TAMK')!;
      expect(tamarack.codeFor(CampusSource.gve), 'TAMR');
      expect(tamarack.hostnameCode, 'TAM');
      expect(tamarack.aliases, containsAll(['TAMR', 'TAM']));
      for (final b in variants) {
        for (final code in [
          b.codeFor(CampusSource.gve),
          b.codeFor(CampusSource.astra),
          b.hostnameCode,
        ]) {
          if (code != b.code) expect(b.aliases, contains(code));
        }
      }
    });
  });

  group('devices and sources', () {
    test('every room has a control processor', () {
      for (final r in campus.rooms) {
        expect(
          r.devices.where((d) => d.role == DeviceRole.controlProcessor),
          hasLength(1),
        );
      }
    });

    test('MACs are unique, well formed, and mostly from real-looking OUIs', () {
      final macs = campus.devices.map((d) => d.mac).toList();
      expect(macs.toSet(), hasLength(macs.length));
      for (final m in macs) {
        expect(m, matches(RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$')));
      }
      final ouis = macs.map((m) => m.substring(0, 8)).toSet();
      expect(ouis, containsAll(['00:05:A6', '00:10:7F', '00:60:74']));
    });

    test('IPs sit in the building subnet', () {
      for (final d in campus.devices) {
        expect(d.ip, startsWith('${d.building.subnetPrefix}.'));
        if (d.staleIp != null) {
          expect(d.staleIp, startsWith('${d.building.subnetPrefix}.'));
          expect(d.staleIp, isNot(d.ip));
        }
      }
    });

    test('deliberate overlaps between sources exist', () {
      bool has(Set<CampusSource> want) =>
          campus.devices.any((d) => want.every(d.sources.contains));
      expect(has({CampusSource.gve, CampusSource.netdisco}), isTrue);
      expect(has({CampusSource.gve, CampusSource.avsm}), isTrue);
      expect(has({CampusSource.avsm, CampusSource.netdisco}), isTrue);
      expect(
        has({CampusSource.gve, CampusSource.avsm, CampusSource.netdisco}),
        isTrue,
      );
      expect(campus.devices.where((d) => d.isPingOnly), isNotEmpty);
      expect(
        campus.devices.where(
          (d) => d.sources.length == 1 && d.knownTo(CampusSource.gve),
        ),
        isNotEmpty,
        reason: 'some devices are invisible to ping and NetDisco',
      );
      expect(campus.devices.where((d) => d.staleIp != null), isNotEmpty);
      expect(campus.devices.every((d) => d.sources.isNotEmpty), isTrue);
      expect(campus.devicesKnownTo(CampusSource.astra), isEmpty);
    });

    test('source labels differ from the hostname', () {
      final cps = campus.devicesKnownTo(CampusSource.avsm);
      expect(
        cps.any((d) => d.labels[CampusSource.avsm]!.contains('_')),
        isTrue,
      );
      final dns = campus.devices
          .map((d) => d.labels[CampusSource.netdisco])
          .nonNulls;
      expect(dns, everyElement(endsWith('.${FakeCampus.dnsSuffix}')));
      expect(
        campus.devices.any(
          (d) =>
              d.knownTo(CampusSource.netdisco) &&
              d.labels[CampusSource.netdisco] == null,
        ),
        isTrue,
        reason: 'some devices have no reverse DNS',
      );
    });

    test('the firmware-brick target exists in several buildings', () {
      final bricked = campus.devices.where(
        (d) =>
            d.model == FakeCampus.brickModel &&
            d.firmware == FakeCampus.brickFirmware,
      );
      expect(
        bricked.map((d) => d.building.code).toSet().length,
        greaterThan(3),
      );
      expect(
        campus.devices.any(
          (d) =>
              d.model == FakeCampus.brickModel &&
              d.firmware != FakeCampus.brickFirmware,
        ),
        isTrue,
      );
    });
  });

  group('schedule', () {
    test('rooms cover every priority shape at the reference time', () {
      var inSessionLong = 0;
      var inSessionEnding = 0;
      var startingSoon = 0;
      var laterToday = 0;
      var nothingLeft = 0;
      for (final r in campus.rooms) {
        final events = campus.eventsForRoom(r.id);
        final current = events.where((e) => e.inSessionAt(now)).firstOrNull;
        final next = events.where((e) => e.start.isAfter(now)).firstOrNull;
        if (current != null) {
          if (current.end.difference(now) > const Duration(minutes: 15)) {
            inSessionLong++;
          } else {
            inSessionEnding++;
          }
        } else if (next == null) {
          nothingLeft++;
        } else if (next.start.difference(now) <= const Duration(minutes: 60)) {
          startingSoon++;
        } else {
          laterToday++;
        }
      }
      expect(inSessionLong, greaterThan(3));
      expect(inSessionEnding, greaterThan(3));
      expect(startingSoon, greaterThan(3));
      expect(laterToday, greaterThan(3));
      expect(nothingLeft, greaterThan(3));
    });

    test('events in a room do not overlap and fit the room', () {
      for (final r in campus.rooms) {
        final events = campus.eventsForRoom(r.id);
        for (var i = 1; i < events.length; i++) {
          expect(events[i].start.isBefore(events[i - 1].end), isFalse);
        }
        for (final e in events) {
          expect(e.expectedHeadcount, inInclusiveRange(1, r.capacity));
          expect(e.end.isAfter(e.start), isTrue);
        }
      }
    });

    test('events carry a fake instructor name for PII-stripping tests', () {
      expect(campus.schedule.every((e) => e.instructorName.isNotEmpty), isTrue);
      final dump = jsonEncode(campus.toJson());
      for (final e in campus.schedule) {
        expect(dump, isNot(contains(e.instructorName)));
        expect(e.toString(), isNot(contains(e.instructorName)));
      }
    });

    test('some events match no room', () {
      final orphans = campus.schedule.where((e) => e.room == null);
      expect(orphans.map((e) => e.location), contains('ONLINE'));
    });

    test('event locations use the source spelling', () {
      for (final e in campus.schedule.where((e) => e.room != null)) {
        final astra = e.room!.names[CampusSource.astra];
        if (astra != null) expect(e.location, astra);
      }
    });
  });
}

String _eventKey(ScheduleEvent e) =>
    '${e.id}|${e.location}|${e.start}|${e.end}|${e.expectedHeadcount}';
