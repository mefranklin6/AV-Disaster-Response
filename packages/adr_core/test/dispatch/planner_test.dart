import 'dart:convert';
import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'dispatch_fixtures.dart';

/// Checks every active job is planned exactly once, or unassigned.
void expectCoversJobs(Plan plan, List<Job> jobs) {
  final planned = [
    for (final route in plan.routes)
      for (final room in route.rooms) room.roomId,
    for (final job in plan.unassigned) job.roomId,
  ];
  final active = [
    for (final job in jobs)
      if (job.state != RoomWorkState.done && job.state != RoomWorkState.blocked)
        job.roomId,
  ];
  expect(planned.toSet().length, planned.length, reason: 'no duplicates');
  expect(planned.toSet(), active.toSet());
  for (final route in plan.routes) {
    final buildings = [for (final stop in route.stops) stop.buildingId];
    expect(
      buildings.toSet().length,
      buildings.length,
      reason: 'one visit per building per technician',
    );
  }
}

void main() {
  group('ordering', () {
    test('rooms in a building are visited low to high', () {
      final jobs = [
        job('a', '210'),
        job('a', '124A'),
        job('a', '101'),
        job('a', '124'),
        job('a', 'B12'),
      ];
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: jobs,
        buildings: [building('a', 1, 0)],
      );
      expect(roomsOf(plan, 't1'), [
        'a-B12',
        'a-101',
        'a-124',
        'a-124A',
        'a-210',
      ]);
      final stop = plan.routes.single.stops.single;
      expect(stop.inBuildingMinutes, 8);
      expect(stop.serviceMinutes, 25);
      // ETAs grow by service plus the per-room minutes.
      final etas = [for (final room in stop.rooms) room.etaMinutes];
      for (var i = 1; i < etas.length; i++) {
        expect(etas[i] - etas[i - 1], closeTo(7, 1e-9));
      }
    });

    test('P1 comes before P3 when the distances are comparable', () {
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: [
          job('east', '101', priority: Priority.p1, deadlineInMinutes: 50),
          job('north', '101', priority: Priority.p3, deadlineInMinutes: 40),
        ],
        // The P3 building is a little closer.
        buildings: [building('north', 2.8, 0), building('east', 0, 3)],
      );
      expect(stopsOf(plan, 't1'), ['east', 'north']);
      final first = plan.routes.single.stops.first;
      expect(
        first.reasons,
        contains(
          'Comes before Hall NORTH because it has higher-priority rooms '
          '(P1 vs P3).',
        ),
      );
    });

    test('a deadline at risk pulls an equal-priority room forward', () {
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: [
          job('near', '101', deadlineInMinutes: 90),
          job('far', '101', deadlineInMinutes: 8),
        ],
        buildings: [building('near', 1, 0), building('far', -4, 0)],
      );
      expect(stopsOf(plan, 't1'), ['far', 'near']);
      expect(plan.objective.roomsPastDeadline, 0);
      final first = plan.routes.single.stops.first;
      expect(
        first.reasons,
        contains(
          'Comes before Hall NEAR because its earliest deadline is sooner.',
        ),
      );
    });
  });

  group('room states', () {
    test('rooms in progress stay first with their technician', () {
      final jobs = [
        job('far', '300', state: RoomWorkState.inProgress, technicianId: 't2'),
        job('far', '120', priority: Priority.p4),
        job('near', '101', priority: Priority.p1, deadlineInMinutes: 30),
        job('near', '102', priority: Priority.p1, deadlineInMinutes: 30),
      ];
      final plan = planFor(
        technicians: [tech('t1', shop), tech('t2', shop)],
        jobs: jobs,
        buildings: [building('near', 1, 0), building('far', 6, 6)],
      );
      final route = plan.routeFor('t2')!;
      final first = route.stops.first;
      expect(first.buildingId, 'far');
      expect(first.kept, isTrue);
      expect(first.travelMinutes, 0);
      expect(first.arrivalMinutes, 0);
      expect(first.rooms.first.roomId, 'far-300');
      expect(first.rooms.first.inProgress, isTrue);
      expect(first.reasons.first, 'Kept first: work is in progress here.');
      expectCoversJobs(plan, jobs);
    });

    test('a room in progress counts only the minutes of work left', () {
      Job started(int minutesAgo) => Job(
        roomId: 'far-300',
        buildingId: 'far',
        roomNumber: RoomNumber.parse('300'),
        priority: Priority.p3,
        plannerWeight: prioritySettings.weightFor(Priority.p3),
        serviceMinutes: 15,
        state: RoomWorkState.inProgress,
        technicianId: 't1',
        startedAt: now.subtract(Duration(minutes: minutesAgo)),
      );
      expect(started(10).minutesLeftAt(now), closeTo(5, 1e-9));
      expect(started(40).minutesLeftAt(now), Job.minMinutesLeft);
      expect(started(-5).minutesLeftAt(now), 15, reason: 'clock skew');
      final pending = job('far', '120', service: 15);
      expect(pending.minutesLeftAt(now), 15, reason: 'not in progress');

      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: [started(10)],
        buildings: [building('far', 6, 6)],
      );
      final stop = plan.routeFor('t1')!.stops.single;
      expect(stop.serviceMinutes, closeTo(5, 1e-9));
      expect(stop.rooms.single.serviceMinutes, closeTo(5, 1e-9));
    });

    test('in progress with an unavailable technician is replanned', () {
      final jobs = [
        job('a', '101', state: RoomWorkState.inProgress, technicianId: 'gone'),
      ];
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: jobs,
        buildings: [building('a', 1, 0)],
      );
      final room = plan.routes.single.rooms.single;
      expect(room.inProgress, isFalse);
      expect(room.movedFromTechnicianId, 'gone');
    });

    test('done and blocked rooms are left out', () {
      final jobs = [
        job('a', '101'),
        job('a', '102', state: RoomWorkState.done),
        job('a', '103', state: RoomWorkState.blocked),
      ];
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: jobs,
        buildings: [building('a', 1, 0)],
      );
      expect(roomsOf(plan, 't1'), ['a-101']);
      expect(plan.unassigned, isEmpty);
      expect(
        plan.explanations,
        contains('2 rooms done or blocked and not planned.'),
      );
    });

    test('with no technicians every room is unassigned with a reason', () {
      final jobs = [job('a', '101'), job('b', '201', priority: Priority.p1)];
      final plan = planFor(
        technicians: const [],
        jobs: jobs,
        buildings: [building('a', 1, 0)],
      );
      expect(plan.routes, isEmpty);
      expect(plan.unassigned.map((u) => u.roomId), ['a-101', 'b-201']);
      expect(
        plan.unassigned.every(
          (u) => u.reason == UnassignedReason.noTechniciansAvailable,
        ),
        isTrue,
      );
      expect(
        plan.explanations.first,
        '2 rooms not assigned: no technicians are available.',
      );
    });

    test('an empty job list gives empty routes', () {
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: const [],
        buildings: const [],
      );
      expect(plan.routes.single.stops, isEmpty);
      expect(plan.objective.total, 0);
    });
  });

  group('replanning', () {
    final x = building('x', 0, 0);
    final y = building('y', 4, 0);
    final jobs = [
      job('x', '101', deadlineInMinutes: 60),
      job('y', '101', deadlineInMinutes: 60),
    ];

    Plan first() => planFor(
      technicians: [tech('a', at(0, 0)), tech('b', at(4, 0))],
      jobs: jobs,
      buildings: [x, y],
    );

    // Each technician has drifted to just past the middle, so swapping
    // buildings would now save a little walking.
    Plan replan(Plan previous, DispatchSettings settings) => planFor(
      technicians: [tech('a', at(2.2, 0)), tech('b', at(1.8, 0))],
      jobs: jobs,
      buildings: [x, y],
      previousPlan: previous,
      dispatch: settings,
    );

    test('stickiness keeps rooms with their technician', () {
      final previous = first();
      expect(previous.assignments, {'x-101': 'a', 'y-101': 'b'});

      final loose = replan(
        previous,
        const DispatchSettings(stickinessMinutes: 0),
      );
      expect(loose.assignments, {'x-101': 'b', 'y-101': 'a'});
      expect(loose.objective.roomsMoved, 2);

      final sticky = replan(previous, const DispatchSettings());
      expect(sticky.assignments, previous.assignments);
      expect(sticky.objective.roomsMoved, 0);
      expect(
        sticky.explanations,
        contains('This plan moves no rooms to another technician.'),
      );
    });

    test('assigned rooms are sticky even without a previous plan', () {
      final assigned = [
        job('x', '101', state: RoomWorkState.assigned, technicianId: 'b'),
        job('y', '101', state: RoomWorkState.assigned, technicianId: 'a'),
      ];
      final plan = planFor(
        technicians: [tech('a', at(2.2, 0)), tech('b', at(1.8, 0))],
        jobs: assigned,
        buildings: [x, y],
      );
      expect(plan.assignments, {'x-101': 'b', 'y-101': 'a'});
    });

    test('rooms reassigned by hand stay with their new technician', () {
      final previous = first();
      expect(previous.assignments, {'x-101': 'a', 'y-101': 'b'});
      // After the previous plan the commander swapped the two rooms by hand,
      // although each technician is still a little nearer their old room.
      final plan = planFor(
        technicians: [tech('a', at(1.8, 0)), tech('b', at(2.2, 0))],
        jobs: [
          job(
            'x',
            '101',
            deadlineInMinutes: 60,
            state: RoomWorkState.assigned,
            technicianId: 'b',
          ),
          job(
            'y',
            '101',
            deadlineInMinutes: 60,
            state: RoomWorkState.assigned,
            technicianId: 'a',
          ),
        ],
        buildings: [x, y],
        previousPlan: previous,
      );
      expect(plan.assignments, {'x-101': 'b', 'y-101': 'a'});
      expect(plan.objective.roomsMoved, 0);
      expect(plan.objective.stickiness, 0);
    });

    test('an in-progress room is never reported as moved', () {
      final previous = first();
      final plan = planFor(
        technicians: [tech('a', at(0, 0)), tech('b', at(4, 0))],
        jobs: [
          job(
            'x',
            '101',
            deadlineInMinutes: 60,
            state: RoomWorkState.inProgress,
            technicianId: 'b',
          ),
          jobs[1],
        ],
        buildings: [x, y],
        previousPlan: previous,
      );
      final room = plan.routeFor('b')!.stops.first.rooms.first;
      expect(room.roomId, 'x-101');
      expect(room.inProgress, isTrue);
      expect(room.movedFromTechnicianId, isNull);
    });

    test('moved rooms name the technician they came from', () {
      final previous = first();
      final loose = replan(
        previous,
        const DispatchSettings(stickinessMinutes: 0),
      );
      final stop = loose.routeFor('a')!.stops.single;
      expect(stop.rooms.single.movedFromTechnicianId, 'b');
      expect(stop.reasons, contains('Moved from Tech B: 101.'));
    });
  });

  group('while you are there', () {
    final a = building('a', 0, 0);
    final far = building('far', 6, 0);
    final jobs = [
      job('a', '101', priority: Priority.p1, deadlineInMinutes: 40),
      job('a', '105', priority: Priority.p5, service: 3),
    ];
    final techs = [tech('t1', at(0, 0), inBuilding: 'a'), tech('t2', at(1, 0))];

    test('pulls lower-priority rooms into the visit', () {
      final plan = planFor(technicians: techs, jobs: jobs, buildings: [a, far]);
      expect(roomsOf(plan, 't1'), ['a-101', 'a-105']);
      final stop = plan.routeFor('t1')!.stops.single;
      expect(stop.rooms[1].addedWhileThere, isTrue);
      expect(stop.rooms[0].addedWhileThere, isFalse);
      expect(
        stop.reasons,
        contains('Added while here: 105 (P5), about 5 min extra.'),
      );
    });

    test('respects the extra-minutes limit', () {
      final plan = planFor(
        technicians: techs,
        jobs: jobs,
        buildings: [a, far],
        dispatch: const DispatchSettings(whileThereMaxExtraMinutes: 2),
      );
      expect(roomsOf(plan, 't1'), ['a-101']);
      expect(roomsOf(plan, 't2'), ['a-105']);
      expect(
        plan.routes.expand((r) => r.rooms).any((r) => r.addedWhileThere),
        isFalse,
      );
    });
  });

  test('a large building is split when that clearly helps', () {
    final jobs = [
      for (var i = 0; i < 12; i++)
        job('big', '${101 + i}', priority: Priority.p1, deadlineInMinutes: 20),
    ];
    final plan = planFor(
      technicians: [tech('t1', shop), tech('t2', shop)],
      jobs: jobs,
      buildings: [building('big', 1, 0)],
    );
    expect(stopsOf(plan, 't1'), ['big']);
    expect(stopsOf(plan, 't2'), ['big']);
    expectCoversJobs(plan, jobs);
    // Each half stays low to high.
    for (final route in plan.routes) {
      final numbers = [
        for (final room in route.rooms) int.parse(room.roomNumber),
      ];
      expect(numbers, [...numbers]..sort());
    }
    expect(
      plan.routes.first.stops.single.reasons.last,
      startsWith('Rooms in Hall BIG are shared with Tech T2'),
    );
  });

  test('a small building is not split for a marginal gain', () {
    final jobs = [job('a', '101'), job('a', '102')];
    final plan = planFor(
      technicians: [tech('t1', shop), tech('t2', shop)],
      jobs: jobs,
      buildings: [building('a', 1, 0)],
    );
    final busy = plan.routes.where((r) => r.stops.isNotEmpty).toList();
    expect(busy, hasLength(1));
  });

  group('determinism and speed', () {
    test('the same input gives the same plan', () {
      final s = randomScenario(
        seed: 7,
        buildingCount: 10,
        jobCount: 60,
        techCount: 4,
      );
      Plan run(List<Job> jobs) =>
          planFor(technicians: s.techs, jobs: jobs, buildings: s.buildings);
      final one = run(s.jobs);
      final two = run(s.jobs);
      expect(jsonEncode(two.toJson()), jsonEncode(one.toJson()));
      expect(two, one);
      final shuffled = [...s.jobs]..shuffle(math.Random(99));
      expect(jsonEncode(run(shuffled).toJson()), jsonEncode(one.toJson()));
      expectCoversJobs(one, s.jobs);
    });

    test('200 jobs and 8 technicians plan well under a second', () {
      final s = randomScenario(
        seed: 42,
        buildingCount: 14,
        jobCount: 200,
        techCount: 8,
      );
      final watch = Stopwatch()..start();
      final plan = planFor(
        technicians: s.techs,
        jobs: s.jobs,
        buildings: s.buildings,
      );
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expectCoversJobs(plan, s.jobs);
      expect(plan.routes.where((r) => r.stops.isNotEmpty), hasLength(8));
      expect(plan.stats.evaluations, greaterThan(0));
    });

    test('improvement never makes the plan worse than construction', () {
      final s = randomScenario(
        seed: 3,
        buildingCount: 8,
        jobCount: 40,
        techCount: 3,
      );
      final tiny = const DispatchPlanner().plan(
        PlanInput(
          now: now,
          technicians: s.techs,
          jobs: s.jobs,
          buildings: s.buildings,
          options: const PlannerOptions(evaluationsPerBudgetMs: 0),
        ),
      );
      final full = planFor(
        technicians: s.techs,
        jobs: s.jobs,
        buildings: s.buildings,
      );
      expect(full.objective.total, lessThanOrEqualTo(tiny.objective.total));
    });
  });

  group('robustness', () {
    test('a zero walking speed or an invalid start point does not fail', () {
      final jobs = [job('a', '101'), job('b', '101', priority: Priority.p1)];
      final buildings = [building('a', 1, 0), building('b', 2, 0)];
      final stopped = planFor(
        technicians: [tech('t1', shop), tech('t2', shop)],
        jobs: jobs,
        buildings: buildings,
        travel: const TravelSettings(walkingSpeedMps: 0),
      );
      expectCoversJobs(stopped, jobs);
      expect(stopped.objective.total.isFinite, isTrue);
      for (final room in stopped.routes.expand((r) => r.rooms)) {
        expect(room.etaMinutes, 10, reason: 'fallback walk');
      }

      final lost = planFor(
        technicians: [
          tech('t1', const GeoPoint(double.nan, 0)),
          tech('t2', const GeoPoint(200, 0)),
        ],
        jobs: jobs,
        buildings: buildings,
      );
      expectCoversJobs(lost, jobs);
      expect(lost.objective.total.isFinite, isTrue);
    });

    test('a room listed twice is planned once, whatever the order', () {
      final jobs = [
        job('a', '101'),
        job('a', '101', state: RoomWorkState.inProgress, technicianId: 't2'),
        job('a', '102'),
      ];
      Plan run(List<Job> list) => planFor(
        technicians: [tech('t1', shop), tech('t2', shop)],
        jobs: list,
        buildings: [building('a', 1, 0)],
      );
      final plan = run(jobs);
      final rooms = plan.routes.expand((r) => r.rooms).toList();
      expect(rooms.where((r) => r.roomId == 'a-101'), hasLength(1));
      expect(rooms, hasLength(2));
      expect(plan.assignments['a-101'], 't2');
      expect(
        rooms.firstWhere((r) => r.roomId == 'a-101').inProgress,
        isTrue,
        reason: 'the entry furthest along wins',
      );
      expect(plan.explanations, contains('1 duplicate room entry ignored.'));
      expect(
        jsonEncode(run(jobs.reversed.toList()).toJson()),
        jsonEncode(plan.toJson()),
      );
    });

    test('a technician listed twice gets one route', () {
      final plan = planFor(
        technicians: [tech('t1', shop), tech('t1', at(5, 5)), tech('t2', shop)],
        jobs: [job('a', '101'), job('b', '101')],
        buildings: [building('a', 1, 0), building('b', 0, 1)],
      );
      expect(plan.routes.map((r) => r.technicianId), ['t1', 't2']);
    });

    test('a huge time budget still plans normally', () {
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: [job('a', '101')],
        buildings: [building('a', 1, 0)],
        dispatch: const DispatchSettings(solverTimeBudgetMs: 1 << 62),
      );
      expect(plan.routes.single.rooms, hasLength(1));
      expect(plan.stats.reachedLimit, isFalse);
    });
  });

  group('output', () {
    test('objective terms add up and ETAs match the plan start', () {
      final plan = planFor(
        technicians: [tech('t1', shop)],
        jobs: [
          job('a', '101', priority: Priority.p1, deadlineInMinutes: 30),
          job('b', '201', priority: Priority.p5),
        ],
        buildings: [building('a', 1, 0), building('b', 2, 0)],
      );
      final o = plan.objective;
      expect(
        o.total,
        closeTo(o.lateness + o.earlyArrival + o.travelCost, 1e-9),
      );
      expect(o.travelCost, closeTo(o.travelMinutes * 0.1, 1e-9));
      final room = plan.routes.single.rooms.first;
      expect(
        room.eta.difference(now).inMicroseconds / 60e6,
        closeTo(room.etaMinutes, 1e-6),
      );
      final stop = plan.routes.single.stops.first;
      expect(stop.reasons, contains('Rooms here: 1 P1.'));
      expect(stop.reasons.any((r) => r.startsWith('About ')), isTrue);
      expect(
        stop.reasons.any((r) => r.startsWith('Earliest deadline here is in')),
        isTrue,
      );
    });

    test('plans survive a JSON round trip', () {
      final s = randomScenario(
        seed: 11,
        buildingCount: 5,
        jobCount: 20,
        techCount: 2,
      );
      final plan = planFor(
        technicians: s.techs,
        jobs: s.jobs,
        buildings: s.buildings,
      );
      final copy = Plan.fromJson(jsonDecode(jsonEncode(plan.toJson())));
      expect(copy, plan);
      expect(copy.assignments, plan.assignments);
    });
  });
}
