import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'detection_fixtures.dart';

RuleEvaluation rule(DetectionResult r, String id) =>
    r.rules.singleWhere((e) => e.ruleId == id);

void main() {
  late List<Device> devices;
  setUp(() => devices = campusDevices());

  group('new-offline rule', () {
    // Only the new-offline rule can fire: spread over too few buildings and
    // too small a share of any building.
    const settings = DetectionSettings(
      buildingOfflinePercent: 100,
      minBuildings: 10,
    );
    final down = ['sci-2', 'sci-3', 'lib-2', 'art-2', 'eng-2'];

    test('fires after confirmPolls consecutive polls, and suggests once', () {
      final d = IncidentDetector(settings: settings);
      var r = d.evaluate(input(devices, at(0)), now: at(0));
      expect(r.isFiring, isFalse);
      expect(rule(r, DetectionRuleIds.newOffline).holds, isFalse);

      r = d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      final first = rule(r, DetectionRuleIds.newOffline);
      expect(first.holds, isTrue);
      expect(first.consecutivePolls, 1);
      expect(first.firing, isFalse, reason: 'debounced');
      expect(r.isNewIncidentSuggested, isFalse);

      r = d.evaluate(input(devices, at(2), offline(down)), now: at(2));
      final second = rule(r, DetectionRuleIds.newOffline);
      expect(second.firing, isTrue);
      expect(second.facts['newOffline'], 5);
      expect(second.text, contains('5 devices that were online went offline'));
      expect(r.isNewIncidentSuggested, isTrue);
      expect(r.affectedDeviceIds, down.toSet());
      expect(r.suggestedKind, IncidentKind.unspecified);
      expect(r.firingRules.map((e) => e.ruleId), [DetectionRuleIds.newOffline]);

      r = d.evaluate(input(devices, at(3), offline(down)), now: at(3));
      expect(r.isFiring, isTrue);
      expect(r.isNewIncidentSuggested, isFalse, reason: 'once per episode');
    });

    test('one fewer than the threshold does not hold', () {
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0)), now: at(0));
      for (var i = 1; i <= 4; i++) {
        final r = d.evaluate(
          input(devices, at(i), offline(down.take(4))),
          now: at(i),
        );
        expect(r.isFiring, isFalse);
      }
    });

    test('devices offline longer than the window do not count', () {
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0)), now: at(0));
      d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      // At 11 minutes the window (10) still includes minute 1.
      var r = d.evaluate(input(devices, at(11), offline(down)), now: at(11));
      expect(rule(r, DetectionRuleIds.newOffline).holds, isTrue);
      r = d.evaluate(input(devices, at(12), offline(down)), now: at(12));
      expect(rule(r, DetectionRuleIds.newOffline).holds, isFalse);
      expect(r.isFiring, isFalse);
    });

    test('devices already offline at start-up do not count', () {
      final d = IncidentDetector(settings: settings);
      for (var i = 0; i < 4; i++) {
        final r = d.evaluate(input(devices, at(i), offline(down)), now: at(i));
        expect(r.isFiring, isFalse);
        expect(r.offlineDeviceIds, down.toSet());
      }
    });

    test('a break in the streak restarts the debounce', () {
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0)), now: at(0));
      d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      var r = d.evaluate(input(devices, at(2)), now: at(2));
      expect(rule(r, DetectionRuleIds.newOffline).consecutivePolls, 0);
      r = d.evaluate(input(devices, at(3), offline(down)), now: at(3));
      expect(rule(r, DetectionRuleIds.newOffline).firing, isFalse);
      r = d.evaluate(input(devices, at(4), offline(down)), now: at(4));
      expect(rule(r, DetectionRuleIds.newOffline).firing, isTrue);
    });

    test('retired devices are ignored', () {
      final withRetired = [
        for (final dv in devices)
          down.contains(dv.id) && dv.id == 'eng-2'
              ? dv.copyWith(retired: true)
              : dv,
      ];
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(withRetired, at(0)), now: at(0));
      d.evaluate(input(withRetired, at(1), offline(down)), now: at(1));
      final r = d.evaluate(
        input(withRetired, at(2), offline(down)),
        now: at(2),
      );
      expect(r.isFiring, isFalse);
      expect(r.offlineDeviceIds, isNot(contains('eng-2')));
    });

    test('an open incident suppresses the suggestion until rules clear', () {
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0)), now: at(0));
      d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      var r = d.evaluate(
        input(devices, at(2), offline(down)),
        now: at(2),
        incidentOpen: true,
      );
      expect(r.isFiring, isTrue);
      expect(r.isNewIncidentSuggested, isFalse);
      // The incident closes but the same episode continues: no new prompt.
      r = d.evaluate(input(devices, at(3), offline(down)), now: at(3));
      expect(r.isNewIncidentSuggested, isFalse);
      // Everything recovers, then a new episode starts.
      d.evaluate(input(devices, at(4)), now: at(4));
      d.evaluate(input(devices, at(5), offline(down)), now: at(5));
      r = d.evaluate(input(devices, at(6), offline(down)), now: at(6));
      expect(r.isNewIncidentSuggested, isTrue);
    });

    test('changing settings restarts the debounce', () {
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0)), now: at(0));
      d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      d.settings = settings.copyWith(minNewOffline: 4);
      final r = d.evaluate(input(devices, at(2), offline(down)), now: at(2));
      expect(rule(r, DetectionRuleIds.newOffline).consecutivePolls, 1);
      expect(r.isFiring, isFalse);
    });
  });

  group('building-share rule', () {
    const settings = DetectionSettings(minNewOffline: 100, minBuildings: 10);

    test('holds at exactly the percentage', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      // Library has 4 devices; 2 offline is exactly 50%.
      final states = offline(['lib-1', 'lib-2']);
      d.evaluate(input(devices, at(0), states), now: at(0));
      final r = d.evaluate(input(devices, at(1), states), now: at(1));
      final share = rule(r, DetectionRuleIds.buildingShare);
      expect(share.firing, isTrue);
      expect(share.text, contains('Library (2 of 4)'));
      expect(r.affectedDeviceIds, {'lib-1', 'lib-2'});
      expect(
        r.hints.where((h) => h.kind == PatternKind.buildingWide).single.text,
        '2 of 4 devices in Library are offline.',
      );
    });

    test('just under the percentage does not hold', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      // Science Hall has 6 devices; 2 offline is 33%.
      final states = offline(['sci-1', 'sci-2']);
      d.evaluate(input(devices, at(0), states), now: at(0));
      final r = d.evaluate(input(devices, at(1), states), now: at(1));
      expect(rule(r, DetectionRuleIds.buildingShare).holds, isFalse);
    });

    test('buildings below the minimum device count are ignored', () {
      final small = [dev('x-1', 'tiny'), dev('x-2', 'tiny'), ...devices];
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(small, at(-1)), at(-1));
      final states = offline(['x-1', 'x-2']);
      d.evaluate(input(small, at(0), states), now: at(0));
      final r = d.evaluate(input(small, at(1), states), now: at(1));
      expect(rule(r, DetectionRuleIds.buildingShare).holds, isFalse);
    });

    test('unknown devices count in the total, never as offline', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      // 1 offline, 5 unknown in Science Hall: 1 of 6.
      final states = {
        ...offline(['sci-1']),
        for (var i = 2; i <= 6; i++) 'sci-$i': DeviceState.unknown,
      };
      d.evaluate(input(devices, at(0), states), now: at(0));
      final r = d.evaluate(input(devices, at(1), states), now: at(1));
      expect(rule(r, DetectionRuleIds.buildingShare).holds, isFalse);
    });

    test('a device known only through its room counts in that building', () {
      final roomed = [
        for (var i = 1; i <= 3; i++)
          Device(id: 'r-$i', displayName: 'R$i', roomId: 'sci-124'),
      ];
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(roomed, at(-1)), at(-1));
      DetectionInput make(DateTime now) => DetectionInput(
        devices: roomed,
        statuses: statuses(roomed, now, offline(['r-1', 'r-2'])),
        buildings: buildings,
        rooms: [Room(id: 'sci-124', buildingId: 'sci', number: '124')],
      );
      d.evaluate(make(at(0)), now: at(0));
      final r = d.evaluate(make(at(1)), now: at(1));
      expect(rule(r, DetectionRuleIds.buildingShare).firing, isTrue);
      expect(r.hints.first.facts['buildingName'], 'Science Hall');
    });
  });

  group('building-count rule', () {
    const settings = DetectionSettings(
      minNewOffline: 100,
      buildingOfflinePercent: 100,
    );

    test('fires when offline devices span minBuildings buildings', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      final states = offline(['sci-2', 'lib-2', 'art-2']);
      d.evaluate(input(devices, at(0), states), now: at(0));
      final r = d.evaluate(input(devices, at(1), states), now: at(1));
      final count = rule(r, DetectionRuleIds.buildingCount);
      expect(count.firing, isTrue);
      expect(count.facts['buildingCount'], 3);
      expect(count.facts['buildingIds'], ['art', 'lib', 'sci']);
      final multi = r.hints.singleWhere(
        (h) => h.kind == PatternKind.multiBuilding,
      );
      expect(multi.text, startsWith('Offline devices are in 3 buildings: '));
    });

    test('two buildings do not hold', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      final states = offline(['sci-2', 'lib-2']);
      d.evaluate(input(devices, at(0), states), now: at(0));
      final r = d.evaluate(input(devices, at(1), states), now: at(1));
      expect(rule(r, DetectionRuleIds.buildingCount).holds, isFalse);
    });
  });

  group('source down', () {
    test('never fires a rule, even over many polls', () {
      final d = IncidentDetector(
        settings: const DetectionSettings(confirmPolls: 1),
      );
      d.evaluate(input(devices, at(0)), now: at(0));
      final unknownAll = {for (final dv in devices) dv.id: DeviceState.unknown};
      final health = [
        SourceHealth(
          sourceId: 'gve',
          status: SourceStatus.unreachable,
          lastAttempt: at(5),
          lastSuccess: at(0),
        ),
      ];
      for (var i = 1; i <= 5; i++) {
        final r = d.evaluate(
          input(devices, at(i), unknownAll, health),
          now: at(i),
        );
        expect(r.isFiring, isFalse);
        expect(r.isNewIncidentSuggested, isFalse);
        expect(r.offlineDeviceIds, isEmpty);
        expect(r.suggestedKind, IncidentKind.dataSource);
        final hint = r.hints.single;
        expect(hint.kind, PatternKind.sourceDown);
        expect(hint.text, startsWith('GVE (main) has not answered since '));
        expect(hint.text, contains('18 devices it reports show as Unknown.'));
        expect(hint.facts['unknownDevices'], 18);
        expect(hint.facts['status'], 'unreachable');
      }
      // The source comes back with everything online: still no incident.
      final r = d.evaluate(input(devices, at(6)), now: at(6));
      expect(r.isFiring, isFalse);
    });

    test('rules still see devices other sources report offline', () {
      final d = IncidentDetector(
        settings: const DetectionSettings(
          buildingOfflinePercent: 100,
          minBuildings: 10,
        ),
      );
      final mixed = [
        ...devices,
        for (var i = 1; i <= 5; i++)
          dev('p-$i', 'eng', source: 'ping', ip: '10.1.9.$i'),
      ];
      final health = [
        SourceHealth(sourceId: 'gve', status: SourceStatus.authFailed),
      ];
      final states = {
        for (final dv in devices) dv.id: DeviceState.unknown,
        ...offline([for (var i = 1; i <= 5; i++) 'p-$i']),
      };
      d.evaluate(input(mixed, at(0), const {}, health), now: at(0));
      d.evaluate(input(mixed, at(1), states, health), now: at(1));
      final r = d.evaluate(input(mixed, at(2), states, health), now: at(2));
      expect(rule(r, DetectionRuleIds.newOffline).firing, isTrue);
      expect(r.affectedDeviceIds, {for (var i = 1; i <= 5; i++) 'p-$i'});
      expect(r.suggestedKind, IncidentKind.unspecified);
      final down = r.hints.singleWhere((h) => h.kind == PatternKind.sourceDown);
      expect(
        down.text,
        'GVE (main) did not accept the sign-in and has not returned data '
        'yet. 18 devices it reports show as Unknown.',
      );
    });

    test('a disabled or never-run source is not down', () {
      final d = IncidentDetector();
      final r = d.evaluate(
        DetectionInput(
          devices: devices,
          statuses: statuses(devices, at(0)),
          sources: [gve.copyWith(enabled: false), ping],
          sourceHealth: [
            SourceHealth(sourceId: 'gve', status: SourceStatus.unreachable),
            SourceHealth.neverRun('ping'),
          ],
        ),
        now: at(0),
      );
      expect(r.hints, isEmpty);
      expect(r.suggestedKind, IncidentKind.unspecified);
    });
  });

  group('suggestion latch', () {
    // Seen online, then offline from the first poll in three buildings: the
    // building-count rule holds from then on and never stops.
    final chronic = ['sci-6', 'lib-4', 'art-4'];
    final burst = ['sci-2', 'sci-3', 'lib-2', 'art-2', 'eng-2'];
    const settings = DetectionSettings(buildingOfflinePercent: 100);

    test('a rule that keeps firing does not hide a new rule firing', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      var r = d.evaluate(input(devices, at(0), offline(chronic)), now: at(0));
      r = d.evaluate(input(devices, at(1), offline(chronic)), now: at(1));
      expect(r.firingRules.map((e) => e.ruleId), [
        DetectionRuleIds.buildingCount,
      ]);
      expect(r.isNewIncidentSuggested, isTrue);
      // The commander dismisses it; the same rule keeps firing quietly.
      for (var i = 2; i <= 9; i++) {
        r = d.evaluate(input(devices, at(i), offline(chronic)), now: at(i));
        expect(r.isNewIncidentSuggested, isFalse, reason: 'minute $i');
      }
      // Five devices that were online go offline.
      final both = offline([...chronic, ...burst]);
      r = d.evaluate(input(devices, at(10), both), now: at(10));
      expect(r.isNewIncidentSuggested, isFalse, reason: 'debounced');
      r = d.evaluate(input(devices, at(11), both), now: at(11));
      expect(rule(r, DetectionRuleIds.newOffline).firing, isTrue);
      expect(r.isNewIncidentSuggested, isTrue);
      expect(r.affectedDeviceIds, containsAll(burst));
      r = d.evaluate(input(devices, at(12), both), now: at(12));
      expect(r.isNewIncidentSuggested, isFalse);
    });

    test('a settings change does not repeat a suggestion', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      d.evaluate(input(devices, at(0), offline(chronic)), now: at(0));
      var r = d.evaluate(input(devices, at(1), offline(chronic)), now: at(1));
      expect(r.isNewIncidentSuggested, isTrue);
      d.settings = settings.copyWith(minNewOffline: 6);
      r = d.evaluate(input(devices, at(2), offline(chronic)), now: at(2));
      expect(r.isFiring, isFalse, reason: 'debounce restarted');
      r = d.evaluate(input(devices, at(3), offline(chronic)), now: at(3));
      expect(r.isFiring, isTrue);
      expect(r.isNewIncidentSuggested, isFalse);
    });

    test('reset forgets the latch', () {
      final d = IncidentDetector(settings: settings);
      d.observe(statuses(devices, at(-1)), at(-1));
      d.evaluate(input(devices, at(0), offline(chronic)), now: at(0));
      d.evaluate(input(devices, at(1), offline(chronic)), now: at(1));
      d.reset();
      // The tracker is forgotten too, so the devices must be seen online
      // again before they count.
      d.observe(statuses(devices, at(2)), at(2));
      d.evaluate(input(devices, at(3), offline(chronic)), now: at(3));
      final r = d.evaluate(input(devices, at(4), offline(chronic)), now: at(4));
      expect(r.isNewIncidentSuggested, isTrue);
    });
  });

  group('devices offline since first seen', () {
    // Seven devices across three buildings: enough for the building-count
    // rule and for Library's share, were they counted.
    final already = ['sci-6', 'lib-1', 'lib-2', 'lib-3', 'art-4', 'eng-4'];
    const settings = DetectionSettings(confirmPolls: 1);

    test('never fire the building rules at start-up', () {
      final d = IncidentDetector(settings: settings);
      for (var i = 0; i < 5; i++) {
        final r = d.evaluate(
          input(devices, at(i), offline(already)),
          now: at(i),
        );
        expect(r.isFiring, isFalse, reason: 'minute $i');
        expect(r.isNewIncidentSuggested, isFalse);
        expect(r.offlineDeviceIds, already.toSet(), reason: 'still listed');
        final share = rule(r, DetectionRuleIds.buildingShare);
        expect(share.facts['alreadyOfflineLeftOut'], already.length);
        expect(
          rule(r, DetectionRuleIds.buildingCount).facts['buildingCount'],
          0,
        );
      }
    });

    test('an unknown gap at start-up does not make them count', () {
      final d = IncidentDetector(settings: settings);
      final unknown = {for (final id in already) id: DeviceState.unknown};
      d.observe(statuses(devices, at(0), unknown), at(0));
      final r = d.evaluate(input(devices, at(1), offline(already)), now: at(1));
      expect(r.isFiring, isFalse);
    });

    test('are left out of the building totals, like retired devices', () {
      // Library: 3 of 4 offline from the start, then the fourth goes
      // offline. 1 of 1 is below the 3-device minimum.
      final d = IncidentDetector(
        settings: settings.copyWith(minNewOffline: 100, minBuildings: 10),
      );
      d.evaluate(input(devices, at(0), offline(already)), now: at(0));
      final r = d.evaluate(
        input(devices, at(1), offline([...already, 'lib-4'])),
        now: at(1),
      );
      expect(rule(r, DetectionRuleIds.buildingShare).holds, isFalse);
    });

    test('count again once they have been seen working', () {
      final d = IncidentDetector(
        settings: settings.copyWith(minNewOffline: 100),
      );
      d.evaluate(input(devices, at(0), offline(already)), now: at(0));
      d.evaluate(input(devices, at(1)), now: at(1)); // all back
      final r = d.evaluate(input(devices, at(2), offline(already)), now: at(2));
      expect(rule(r, DetectionRuleIds.buildingCount).firing, isTrue);
      expect(rule(r, DetectionRuleIds.buildingShare).firing, isTrue);
      expect(r.isNewIncidentSuggested, isTrue);
    });

    test('the count left out holds only devices offline now', () {
      // The tracker remembers a device for hours after it leaves the map;
      // one retired since must not be counted as left out.
      final d = IncidentDetector(settings: settings);
      d.evaluate(input(devices, at(0), offline(already)), now: at(0));
      final kept = [
        for (final device in devices)
          if (device.id == 'sci-6') device.copyWith(retired: true) else device,
      ];
      final r = d.evaluate(input(kept, at(1), offline(already)), now: at(1));
      expect(
        rule(r, DetectionRuleIds.buildingShare).facts['alreadyOfflineLeftOut'],
        already.length - 1,
      );
      expect(
        rule(r, DetectionRuleIds.buildingCount).facts['alreadyOfflineLeftOut'],
        already.length - 1,
      );
    });

    test('observe between evaluations counts as having seen them online', () {
      final d = IncidentDetector(
        settings: settings.copyWith(minNewOffline: 100),
      );
      d.observe(statuses(devices, at(0)), at(0));
      final r = d.evaluate(input(devices, at(1), offline(already)), now: at(1));
      expect(r.isNewIncidentSuggested, isTrue);
    });
  });

  test('a source outage cannot raise a building over the share', () {
    // Science Hall: 2 offline, 4 unknown because GVE is down. Without the
    // unknown devices in the total, 2 of 2 would be 100%.
    final d = IncidentDetector(
      settings: const DetectionSettings(
        minNewOffline: 100,
        minBuildings: 10,
        confirmPolls: 1,
      ),
    );
    final states = {
      ...offline(['sci-1', 'sci-2']),
      for (var i = 3; i <= 6; i++) 'sci-$i': DeviceState.unknown,
    };
    final health = [
      SourceHealth(sourceId: 'gve', status: SourceStatus.unreachable),
    ];
    final r = d.evaluate(input(devices, at(0), states, health), now: at(0));
    expect(rule(r, DetectionRuleIds.buildingShare).holds, isFalse);
    expect(r.hints.single.kind, PatternKind.sourceDown);
  });

  test('turned off: no rules, but source-down hints remain', () {
    final d = IncidentDetector(
      settings: const DetectionSettings(enabled: false, confirmPolls: 1),
    );
    final all = offline([for (final dv in devices) dv.id]);
    d.evaluate(input(devices, at(0)), now: at(0));
    final r = d.evaluate(
      input(devices, at(1), all, [
        SourceHealth(sourceId: 'ping', status: SourceStatus.misconfigured),
      ]),
      now: at(1),
    );
    expect(r.rules, isEmpty);
    expect(r.isNewIncidentSuggested, isFalse);
    expect(r.offlineDeviceIds, hasLength(18));
    expect(r.hints.single.kind, PatternKind.sourceDown);
    expect(
      r.hints.single.text,
      'Ping sweep settings could not be used and it has not returned data '
      'yet.',
    );
  });
}
