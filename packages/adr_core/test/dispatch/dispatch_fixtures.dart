// Small fictional campus for the dispatch tests. Buildings sit on a grid
// north and east of the AV shop; 0.001 degrees of latitude is about 111 m,
// or about 1.4 minutes of walking with the default settings.

import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';

final DateTime now = DateTime.utc(2026, 9, 1, 14, 0);

const GeoPoint shop = GeoPoint(44.0, -93.0);

/// A point [north] and [east] thousandths of a degree from the shop.
GeoPoint at(double north, double east) =>
    GeoPoint(44.0 + north / 1000, -93.0 + east / 1000);

Building building(String id, double north, double east, {String? name}) =>
    Building(
      id: id,
      name: name ?? 'Hall ${id.toUpperCase()}',
      acronym: id.toUpperCase(),
      entrance: at(north, east),
    );

const PrioritySettings prioritySettings = PrioritySettings();

Job job(
  String buildingId,
  String number, {
  Priority priority = Priority.p3,
  double? weight,
  int? deadlineInMinutes,
  double service = 5,
  RoomWorkState state = RoomWorkState.pending,
  String? technicianId,
}) => Job(
  roomId: '$buildingId-$number',
  buildingId: buildingId,
  roomNumber: RoomNumber.parse(number),
  priority: priority,
  plannerWeight: weight ?? prioritySettings.weightFor(priority),
  deadline: deadlineInMinutes == null
      ? null
      : now.add(Duration(minutes: deadlineInMinutes)),
  serviceMinutes: service,
  state: state,
  technicianId: technicianId,
);

PlanTechnician tech(String id, GeoPoint origin, {String? inBuilding}) =>
    PlanTechnician(
      id: id,
      label: 'Tech ${id.toUpperCase()}',
      origin: origin,
      currentBuildingId: inBuilding,
    );

Plan planFor({
  required List<PlanTechnician> technicians,
  required List<Job> jobs,
  required List<Building> buildings,
  Plan? previousPlan,
  DispatchSettings dispatch = const DispatchSettings(),
  TravelSettings travel = const TravelSettings(),
}) => const DispatchPlanner().plan(
  PlanInput(
    now: now,
    technicians: technicians,
    jobs: jobs,
    buildings: buildings,
    previousPlan: previousPlan,
    dispatch: dispatch,
    travel: travel,
  ),
);

/// Room IDs on [technicianId]'s run, in order.
List<String> roomsOf(Plan plan, String technicianId) => [
  for (final room in plan.routeFor(technicianId)!.rooms) room.roomId,
];

/// Building IDs on [technicianId]'s run, in order.
List<String> stopsOf(Plan plan, String technicianId) => [
  for (final stop in plan.routeFor(technicianId)!.stops) stop.buildingId,
];

/// A seeded campus of [buildingCount] buildings and [jobCount] jobs with
/// mixed priorities, deadlines and service times.
({List<Building> buildings, List<Job> jobs, List<PlanTechnician> techs})
randomScenario({
  required int seed,
  required int buildingCount,
  required int jobCount,
  required int techCount,
}) {
  final random = math.Random(seed);
  final buildings = [
    for (var i = 0; i < buildingCount; i++)
      building(
        'b${i.toString().padLeft(2, '0')}',
        random.nextDouble() * 8,
        random.nextDouble() * 8,
      ),
  ];
  final used = <String>{};
  final jobs = <Job>[];
  while (jobs.length < jobCount) {
    final b = buildings[random.nextInt(buildings.length)];
    final number = '${1 + random.nextInt(4)}${random.nextInt(40) + 10}';
    if (!used.add('${b.id}-$number')) continue;
    final level = 1 + random.nextInt(5);
    final deadline = switch (level) {
      1 || 2 => 15 + random.nextInt(60),
      3 => 10 + random.nextInt(50),
      4 => 60 + random.nextInt(240),
      _ => null,
    };
    jobs.add(
      job(
        b.id,
        number,
        priority: Priority.of(level),
        deadlineInMinutes: deadline,
        service: 2 + random.nextInt(6).toDouble(),
      ),
    );
  }
  final techs = [
    for (var i = 0; i < techCount; i++)
      tech('t$i', at(random.nextDouble() * 2, random.nextDouble() * 2)),
  ];
  return (buildings: buildings, jobs: jobs, techs: techs);
}
