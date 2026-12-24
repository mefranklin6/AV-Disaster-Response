import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'detection_fixtures.dart';

void main() {
  late List<Device> devices;
  setUp(() => devices = campusDevices());
  const finder = PatternHintFinder();

  List<PatternHint> hintsFor(
    List<Device> devs,
    Set<String> down, {
    List<SourceHealth> health = const [],
  }) => finder.find(input(devs, t0, offline(down), health), down, t0);

  test('building-wide: one hint per building over the threshold', () {
    final hints = hintsFor(devices, {
      'sci-1',
      'sci-2',
      'sci-3',
      'sci-4',
      'lib-1',
      'lib-2',
      'art-1',
    });
    final wide = hints.where((h) => h.kind == PatternKind.buildingWide);
    expect(wide.map((h) => h.text), [
      '4 of 6 devices in Science Hall are offline.',
      '2 of 4 devices in Library are offline.',
    ]);
    expect(wide.first.facts, {
      'buildingId': 'sci',
      'buildingName': 'Science Hall',
      'offline': 4,
      'total': 6,
    });
  });

  test('building-wide: only buildings holding affected devices', () {
    // Library is mostly offline, but the affected devices are elsewhere.
    final all = {'lib-1', 'lib-2', 'lib-3', 'sci-1', 'sci-2', 'sci-3', 'sci-4'};
    final campusNow = input(devices, t0, offline(all));
    final hints = finder.find(campusNow, {
      'sci-1',
      'sci-2',
      'sci-3',
      'sci-4',
    }, t0);
    expect(
      hints.where((h) => h.kind == PatternKind.buildingWide).map((h) => h.text),
      ['4 of 6 devices in Science Hall are offline.'],
    );
    // Without an affected set every building over the threshold is listed.
    expect(finder.buildingWide(campusNow).map((h) => h.facts['buildingId']), [
      'sci',
      'lib',
    ]);
  });

  test('a names limit below one still lists one building', () {
    const tight = PatternHintFinder(
      settings: PatternHintSettings(maxNamesListed: 0),
    );
    final down = {'sci-2', 'lib-2', 'art-2'};
    final multi = tight.multiBuilding(input(devices, t0, offline(down)), down);
    expect(
      multi!.text,
      'Offline devices are in 3 buildings: Arts Center and 2 more.',
    );
  });

  test('multi-building lists buildings, most affected first', () {
    final hints = hintsFor(devices, {'sci-2', 'sci-3', 'lib-2', 'art-2'});
    final multi = hints.singleWhere((h) => h.kind == PatternKind.multiBuilding);
    expect(
      multi.text,
      'Offline devices are in 3 buildings: Science Hall, Arts Center and '
      'Library.',
    );
    expect(multi.facts['buildingIds'], ['sci', 'art', 'lib']);
  });

  test('multi-building needs minBuildings buildings', () {
    final hints = hintsFor(devices, {'sci-2', 'lib-2'});
    expect(hints.where((h) => h.kind == PatternKind.multiBuilding), isEmpty);
  });

  test('subnet: most offline devices share a mostly offline /24', () {
    final hints = hintsFor(devices, {
      'sci-1',
      'sci-2',
      'sci-3',
      'sci-4',
      'sci-5',
      'lib-2',
    });
    final subnet = hints.singleWhere((h) => h.kind == PatternKind.subnet);
    expect(
      subnet.text,
      '5 of the 6 offline devices with a known address are on 10.1.1.0/24, '
      'where 5 of 6 tracked devices are offline.',
    );
    expect(subnet.facts['subnet'], '10.1.1.0/24');
  });

  test('subnet: no hint when the subnet is not mostly offline', () {
    // 3 of 6 on 10.1.1.0/24 is not "most".
    final hints = hintsFor(devices, {'sci-1', 'sci-2', 'sci-3'});
    expect(hints.where((h) => h.kind == PatternKind.subnet), isEmpty);
  });

  test('subnet: no hint when offline devices are spread out', () {
    final hints = hintsFor(devices, {
      'sci-2',
      'sci-3',
      'sci-4',
      'lib-2',
      'lib-3',
      'art-2',
      'art-3',
    });
    expect(hints.where((h) => h.kind == PatternKind.subnet), isEmpty);
  });

  test('same firmware across buildings, covering the model hint', () {
    final hints = hintsFor(devices, {'sci-1', 'lib-1', 'art-1'});
    final fw = hints.singleWhere((h) => h.kind == PatternKind.sameFirmware);
    expect(
      fw.text,
      '3 offline devices in 3 buildings share model DTP-X 400 and firmware '
      '2.1.0; 3 of the 4 tracked devices with that model and firmware are '
      'offline.',
    );
    expect(hints.where((h) => h.kind == PatternKind.sameModel), isEmpty);
  });

  test('same model when firmware differs', () {
    final mixed = [
      for (final d in devices)
        switch (d.id) {
          'sci-1' || 'lib-1' => d.copyWith(
            identities: [d.identities.single.copyWith(firmware: '2.0.0')],
          ),
          _ => d,
        },
    ];
    final hints = hintsFor(mixed, {'sci-1', 'lib-1', 'art-1'});
    expect(hints.where((h) => h.kind == PatternKind.sameFirmware), isEmpty);
    final model = hints.singleWhere((h) => h.kind == PatternKind.sameModel);
    expect(
      model.text,
      '3 offline devices in 3 buildings are model DTP-X 400; 3 of the 4 '
      'tracked devices of that model are offline.',
    );
  });

  test('no model hint when the devices are in one building', () {
    final one = [
      ...devices,
      for (var i = 1; i <= 3; i++) dev('m-$i', 'sci', model: 'Cam 9'),
    ];
    final hints = hintsFor(one, {'m-1', 'm-2', 'm-3'});
    expect(hints.where((h) => h.kind == PatternKind.sameModel), isEmpty);
  });

  test('no model hint when the model is mostly still online', () {
    final many = [
      ...devices,
      for (final b in ['sci', 'lib', 'art', 'eng'])
        for (var i = 1; i <= 2; i++)
          dev('$b-dtp$i', b, model: 'DTP-X 400', firmware: '2.1.0'),
    ];
    // 3 of 12 DTP-X 400 (all on 2.1.0) offline.
    final hints = hintsFor(many, {'sci-1', 'lib-1', 'art-1'});
    expect(hints.where((h) => h.kind == PatternKind.sameModel), isEmpty);
    expect(hints.where((h) => h.kind == PatternKind.sameFirmware), isEmpty);
  });

  test('source-down hint wording uses the label and last success', () {
    final hints = finder.sourceDown(
      input(devices, at(30), const {}, [
        SourceHealth(
          sourceId: 'gve',
          status: SourceStatus.unreachable,
          lastSuccess: at(0),
        ),
      ]),
      at(30),
    );
    final local = at(0).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    expect(
      hints.single.text,
      'GVE (main) has not answered since '
      '${two(local.hour)}:${two(local.minute)}.',
    );
    expect(hints.single.facts['lastSuccess'], at(0).toIso8601String());
  });

  group('wording states facts only', () {
    test('no hint, rule or timeline text uses diagnostic words', () {
      final texts = <String>[];
      final scenarios = <Set<String>>[
        {for (final d in devices) d.id},
        {'sci-1', 'sci-2', 'sci-3', 'sci-4', 'sci-5', 'sci-6'},
        {'sci-1', 'lib-1', 'art-1'},
        {'sci-2', 'lib-2', 'art-2', 'eng-2', 'eng-3'},
      ];
      final healths = [
        for (final status in [
          SourceStatus.unreachable,
          SourceStatus.authFailed,
          SourceStatus.misconfigured,
        ])
          for (final last in [null, at(-1)])
            SourceHealth(sourceId: 'gve', status: status, lastSuccess: last),
      ];
      for (final down in scenarios) {
        for (final health in healths) {
          final d = IncidentDetector(
            settings: const DetectionSettings(confirmPolls: 1),
          );
          d.evaluate(input(devices, at(0)), now: at(0));
          final r = d.evaluate(
            input(devices, at(1), offline(down), [health]),
            now: at(1),
          );
          texts
            ..addAll(r.hints.map((h) => h.text))
            ..addAll(r.rules.map((e) => e.text));
          if (r.isFiring) {
            var incident = IncidentActions.suspect(
              id: 'inc-1',
              now: at(1),
              result: r,
            );
            incident = IncidentActions.moveTo(
              incident,
              IncidentState.active,
              now: at(2),
            );
            final report = const RecoveryMonitor().assess(
              incident,
              statuses(devices, at(3)),
              now: at(30),
            );
            texts
              ..addAll(incident.timeline.map((e) => e.text))
              ..add(report.text);
          }
        }
      }
      // Texts not reached above: the model hint, manual declaration,
      // absorbed detections and the other recovery wordings.
      final mixed = [
        for (final d in devices)
          switch (d.id) {
            'sci-1' || 'lib-1' => d.copyWith(
              identities: [d.identities.single.copyWith(firmware: '2.0.0')],
            ),
            _ => d,
          },
      ];
      final modelDown = {'sci-1', 'lib-1', 'art-1'};
      final modelHints = finder.find(
        input(mixed, t0, offline(modelDown)),
        modelDown,
        t0,
      );
      expect(modelHints.map((h) => h.kind), contains(PatternKind.sameModel));
      texts.addAll(modelHints.map((h) => h.text));
      var declared = IncidentActions.declare(
        id: 'inc-9',
        now: at(0),
        offlineDeviceIds: {'sci-1', 'sci-2'},
      );
      final detector = IncidentDetector(
        settings: const DetectionSettings(confirmPolls: 1),
      );
      detector.evaluate(input(devices, at(0)), now: at(0));
      final firing = detector.evaluate(
        input(devices, at(1), offline(scenarios[3])),
        now: at(1),
      );
      declared = IncidentActions.absorbDetection(declared, firing, now: at(1));
      for (final next in [
        IncidentState.recovering,
        IncidentState.active,
        IncidentState.closed,
      ]) {
        declared = IncidentActions.moveTo(declared, next, now: at(2));
      }
      texts.addAll(declared.timeline.map((e) => e.text));
      for (final states in <Map<String, DeviceState>>[
        {'sci-1': DeviceState.degraded, 'sci-2': DeviceState.unknown},
        {'sci-1': DeviceState.offline},
        const {},
      ]) {
        texts.add(
          const RecoveryMonitor()
              .assess(declared, statuses(devices, at(0), states), now: at(5))
              .text,
        );
      }
      texts.add(
        const RecoveryMonitor()
            .assess(
              IncidentActions.declare(
                id: 'inc-10',
                now: at(0),
                offlineDeviceIds: const {},
              ),
              const {},
              now: at(5),
            )
            .text,
      );
      for (final id in DetectionRuleIds.all) {
        texts.add(DetectionRuleIds.label(id));
      }

      expect(texts, isNotEmpty);
      for (final text in texts) {
        expect(diagnosticWordsIn(text), isEmpty, reason: text);
      }
      // Every hint kind was exercised.
      expect(texts.any((t) => t.contains('share model')), isTrue);
      expect(texts.any((t) => t.contains('are model')), isTrue);
      expect(texts.any((t) => t.contains('respond again')), isTrue);
      expect(texts.any((t) => t.contains('more device')), isTrue);
      expect(texts.any((t) => t.contains('/24')), isTrue);
    });

    test('the forbidden-word check works', () {
      expect(diagnosticWordsIn('Power failure in Science Hall'), [
        'failure',
        'power failure',
      ]);
    });
  });
}
