import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'detection_fixtures.dart';

FusedStatus st(String id, DeviceState state, DateTime since) =>
    FusedStatus(deviceId: id, state: state, since: since);

void main() {
  final affected = {for (var i = 1; i <= 10; i++) 'd$i'};

  Incident activeIncident() => IncidentActions.declare(
    id: 'inc-1',
    now: at(0),
    offlineDeviceIds: affected,
  );

  Map<String, FusedStatus> back(int count, DateTime since) => {
    for (var i = 1; i <= 10; i++)
      'd$i': st(
        'd$i',
        i <= count ? DeviceState.online : DeviceState.offline,
        since,
      ),
  };

  group('RecoveryMonitor', () {
    const monitor = RecoveryMonitor(
      settings: DetectionSettings(recoveryQuietMinutes: 15),
    );

    test('half back is not "most": no suggestion', () {
      final r = monitor.assess(activeIncident(), back(5, at(10)), now: at(11));
      expect(r.recoveredDeviceIds, hasLength(5));
      expect(r.offlineDeviceIds, hasLength(5));
      expect(r.suggestedState, isNull);
      expect(
        r.text,
        '5 of 10 affected devices are back online; 5 are offline.',
      );
    });

    test('most back suggests Recovering', () {
      final r = monitor.assess(activeIncident(), back(6, at(10)), now: at(11));
      expect(r.suggestedState, IncidentState.recovering);
      expect(r.readyToClose, isFalse);
      expect(r.recoveredShare, closeTo(0.6, 1e-9));
    });

    test('all back but not yet quiet: stays, then suggests Closed', () {
      final incident = IncidentActions.moveTo(
        activeIncident(),
        IncidentState.recovering,
        now: at(10),
      );
      var r = monitor.assess(incident, back(10, at(20)), now: at(34));
      expect(r.readyToClose, isFalse);
      expect(r.suggestedState, isNull);
      expect(r.lastRecoveryAt, at(20));
      expect(r.text, contains('the quiet period is 15 minutes'));
      r = monitor.assess(incident, back(10, at(20)), now: at(35));
      expect(r.readyToClose, isTrue);
      expect(r.suggestedState, IncidentState.closed);
    });

    test('the quiet period runs from the last device to come back', () {
      final statuses = {
        ...back(10, at(5)),
        'd7': st('d7', DeviceState.online, at(30)),
      };
      final r = monitor.assess(activeIncident(), statuses, now: at(40));
      expect(r.lastRecoveryAt, at(30));
      expect(r.readyToClose, isFalse);
      expect(r.suggestedState, IncidentState.recovering);
    });

    test('unknown devices block closing', () {
      final statuses = {
        ...back(10, at(0)),
        'd3': st('d3', DeviceState.unknown, at(0)),
      };
      final r = monitor.assess(activeIncident(), statuses, now: at(60));
      expect(r.unknownDeviceIds, {'d3'});
      expect(r.readyToClose, isFalse);
      expect(r.text, contains('1 is Unknown'));
    });

    test(
      'a missing status counts as unknown, and retired devices drop out',
      () {
        final statuses = back(10, at(0))..remove('d4');
        final r = monitor.assess(
          activeIncident(),
          statuses,
          now: at(60),
          devices: [Device(id: 'd4', displayName: 'D4', retired: true)],
        );
        expect(r.total, 9);
        expect(r.readyToClose, isTrue);
      },
    );

    test('a relapse while recovering suggests Active', () {
      final incident = IncidentActions.moveTo(
        activeIncident(),
        IncidentState.recovering,
        now: at(10),
      );
      final r = monitor.assess(incident, back(3, at(12)), now: at(13));
      expect(r.suggestedState, IncidentState.active);
    });

    test('degraded counts as back', () {
      final statuses = {
        ...back(10, at(0)),
        'd1': st('d1', DeviceState.degraded, at(0)),
      };
      final r = monitor.assess(activeIncident(), statuses, now: at(30));
      expect(r.recoveredDeviceIds, contains('d1'));
      expect(r.suggestedState, IncidentState.closed);
    });

    test('degraded devices are reported as degraded, not online', () {
      final statuses = {
        ...back(8, at(0)),
        'd1': st('d1', DeviceState.degraded, at(0)),
      };
      final r = monitor.assess(activeIncident(), statuses, now: at(5));
      expect(
        r.text,
        '8 of 10 affected devices respond again (7 online, 1 degraded); '
        '2 are offline.',
      );
    });

    test('an incident with no counted devices says so', () {
      final empty = IncidentActions.declare(
        id: 'inc-0',
        now: at(0),
        offlineDeviceIds: const {},
      );
      final r = monitor.assess(empty, const {}, now: at(60));
      expect(r.total, 0);
      expect(r.suggestedState, isNull);
      expect(r.readyToClose, isFalse);
      expect(
        r.text,
        'No affected devices are being tracked for this incident.',
      );
    });

    test('closed incidents get no suggestion', () {
      final closed = IncidentActions.moveTo(
        activeIncident(),
        IncidentState.closed,
        now: at(5),
      );
      final r = monitor.assess(closed, back(10, at(0)), now: at(60));
      expect(r.suggestedState, isNull);
    });
  });

  group('IncidentActions', () {
    test('declare opens an active, manual incident with a timeline entry', () {
      final devices = campusDevices();
      final offlineIds = IncidentActions.currentOfflineDeviceIds(devices, {
        ...statuses(devices, at(0), offline(['sci-1', 'lib-2'])),
        'art-1': st('art-1', DeviceState.unknown, at(0)),
      });
      expect(offlineIds, {'sci-1', 'lib-2'});
      final incident = IncidentActions.declare(
        id: 'inc-7',
        now: at(0),
        offlineDeviceIds: offlineIds,
      );
      expect(incident.state, IncidentState.active);
      expect(incident.trigger, const ManualTrigger());
      expect(incident.openedAt, at(0));
      expect(incident.affectedDeviceIds, offlineIds);
      expect(incident.timeline.single.kind, TimelineKind.stateChange);
      expect(
        incident.timeline.single.text,
        'Incident declared by the commander as Active; 2 devices offline.',
      );
    });

    test('suspect opens a suspected incident from a firing result', () {
      final devices = campusDevices();
      final d = IncidentDetector(
        settings: const DetectionSettings(confirmPolls: 1),
      );
      d.evaluate(input(devices, at(0)), now: at(0));
      final down = ['sci-1', 'sci-2', 'sci-3', 'sci-4', 'sci-5'];
      final r = d.evaluate(input(devices, at(1), offline(down)), now: at(1));
      expect(r.isNewIncidentSuggested, isTrue);
      final incident = IncidentActions.suspect(
        id: 'inc-2',
        now: at(1),
        result: r,
      );
      expect(incident.state, IncidentState.suspected);
      expect(incident.trigger, const AutoTrigger(DetectionRuleIds.newOffline));
      expect(incident.affectedDeviceIds, down.toSet());
      expect(incident.patternHints, r.hints);
      expect(incident.timeline.map((e) => e.kind), [
        TimelineKind.detection,
        TimelineKind.detection,
        TimelineKind.stateChange,
      ]);
      expect(
        incident.timeline.last.text,
        'Incident opened as Suspected by the rule "Devices newly offline"; '
        '5 devices offline.',
      );
    });

    test('suspect needs a firing rule', () {
      expect(
        () => IncidentActions.suspect(
          id: 'x',
          now: at(0),
          result: DetectionResult(evaluatedAt: at(0)),
        ),
        throwsArgumentError,
      );
    });

    test('moveTo writes each state change and sets closedAt', () {
      var incident = activeIncident();
      incident = IncidentActions.moveTo(
        incident,
        IncidentState.recovering,
        now: at(10),
        detail: '6 of 10 affected devices are back online.',
      );
      incident = IncidentActions.moveTo(
        incident,
        IncidentState.closed,
        now: at(40),
      );
      expect(incident.state, IncidentState.closed);
      expect(incident.closedAt, at(40));
      expect(incident.timeline.map((e) => e.text).skip(1), [
        'State changed from Active to Recovering: 6 of 10 affected devices '
            'are back online.',
        'State changed from Recovering to Closed.',
      ]);
    });

    test('moveTo refuses moves the life cycle forbids', () {
      final closed = IncidentActions.moveTo(
        activeIncident(),
        IncidentState.closed,
        now: at(1),
      );
      expect(
        () => IncidentActions.moveTo(closed, IncidentState.active, now: at(2)),
        throwsStateError,
      );
      final same = activeIncident();
      expect(
        IncidentActions.moveTo(same, IncidentState.active, now: at(2)),
        same,
      );
    });

    DetectionResult firingResult(Set<String> ids, List<PatternHint> hints) =>
        DetectionResult(
          evaluatedAt: at(5),
          rules: [
            RuleEvaluation(
              ruleId: DetectionRuleIds.newOffline,
              holds: true,
              consecutivePolls: 2,
              firing: true,
              text: '5 devices that were online went offline.',
              deviceIds: ids,
            ),
          ],
          hints: hints,
          affectedDeviceIds: ids,
        );

    final buildingHint = PatternHint(
      kind: PatternKind.buildingWide,
      text: '4 of 6 devices in Science Hall are offline.',
    );
    final sourceHint = PatternHint(
      kind: PatternKind.sourceDown,
      text: 'GVE (main) has not returned data yet.',
    );

    test('absorbDetection adds newly affected devices', () {
      final incident = activeIncident();
      final updated = IncidentActions.absorbDetection(
        incident,
        firingResult({'d1', 'd11', 'd12'}, [buildingHint]),
        now: at(5),
      );
      expect(updated.affectedDeviceIds, hasLength(12));
      expect(updated.patternHints, [buildingHint]);
      expect(
        updated.timeline.last.text,
        '2 more devices are offline; 12 devices affected in total.',
      );
      final single = IncidentActions.absorbDetection(
        incident,
        firingResult({'d13'}, const []),
        now: at(5),
      );
      expect(
        single.timeline.last.text,
        '1 more device is offline; 11 devices affected in total.',
      );
    });

    test('a quiet poll does not wipe the hints found earlier', () {
      final incident = activeIncident().copyWith(patternHints: [buildingHint]);
      // No rule fires; only a source-down hint is present.
      final quiet = DetectionResult(evaluatedAt: at(6), hints: [sourceHint]);
      final updated = IncidentActions.absorbDetection(
        incident,
        quiet,
        now: at(6),
      );
      expect(updated, incident);
      expect(updated.patternHints, [buildingHint]);
    });

    test('a closed incident absorbs nothing', () {
      final closed = IncidentActions.moveTo(
        activeIncident(),
        IncidentState.closed,
        now: at(3),
      );
      final updated = IncidentActions.absorbDetection(
        closed,
        firingResult({'d11'}, [buildingHint]),
        now: at(5),
      );
      expect(updated, closed);
    });
  });
}
