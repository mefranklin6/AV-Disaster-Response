import 'package:meta/meta.dart';

import '../model/codec.dart';
import '../model/priority.dart';
import '../model/room.dart';

/// One room on a technician's run.
@immutable
final class PlannedRoom {
  /// Creates a planned room.
  const PlannedRoom({
    required this.roomId,
    required this.buildingId,
    required this.roomNumber,
    required this.priority,
    required this.plannerWeight,
    this.deadline,
    required this.eta,
    required this.etaMinutes,
    required this.serviceMinutes,
    required this.latenessMinutes,
    this.inProgress = false,
    this.addedWhileThere = false,
    this.movedFromTechnicianId,
  });

  /// Decodes a room written by [toJson].
  factory PlannedRoom.fromJson(Object? json) {
    final map = asJsonMap(json, 'plannedRoom');
    return PlannedRoom(
      roomId: readString(map, 'roomId'),
      buildingId: readString(map, 'buildingId'),
      roomNumber: readString(map, 'roomNumber'),
      priority: Priority.fromJson(map['priority']),
      plannerWeight: readDouble(map, 'plannerWeight'),
      deadline: readOptDate(map, 'deadline'),
      eta: readDate(map, 'eta'),
      etaMinutes: readDouble(map, 'etaMinutes'),
      serviceMinutes: readDouble(map, 'serviceMinutes'),
      latenessMinutes: readDoubleOr(map, 'latenessMinutes', 0),
      inProgress: readBoolOr(map, 'inProgress', false),
      addedWhileThere: readBoolOr(map, 'addedWhileThere', false),
      movedFromTechnicianId: readOptString(map, 'movedFromTechnicianId'),
    );
  }

  /// The room.
  final String roomId;

  /// Its building.
  final String buildingId;

  /// The room number as given.
  final String roomNumber;

  /// Its priority.
  final Priority priority;

  /// Its weight in the objective.
  final double plannerWeight;

  /// When it should be reached by, if anything.
  final DateTime? deadline;

  /// Estimated arrival at the room.
  final DateTime eta;

  /// [eta] in minutes from the plan's start.
  final double etaMinutes;

  /// Minutes of work planned in the room.
  final double serviceMinutes;

  /// Minutes [eta] falls after [deadline]; 0 when on time or when there is no
  /// deadline.
  final double latenessMinutes;

  /// Whether work was already in progress when the plan was made.
  final bool inProgress;

  /// Whether the room was added because its technician is in the building
  /// anyway for higher-priority rooms.
  final bool addedWhileThere;

  /// The technician the room was with before this plan, when that was
  /// someone else: the one its work record names for an assigned or
  /// in-progress room, else the one the previous plan gave it to.
  final String? movedFromTechnicianId;

  /// [roomNumber] parsed for sorting.
  RoomNumber get parsedRoomNumber => RoomNumber.parse(roomNumber);

  /// Encodes this room as JSON.
  JsonMap toJson() => {
    'roomId': roomId,
    'buildingId': buildingId,
    'roomNumber': roomNumber,
    'priority': priority.toJson(),
    'plannerWeight': plannerWeight,
    if (deadline != null) 'deadline': encodeDate(deadline!),
    'eta': encodeDate(eta),
    'etaMinutes': etaMinutes,
    'serviceMinutes': serviceMinutes,
    'latenessMinutes': latenessMinutes,
    'inProgress': inProgress,
    'addedWhileThere': addedWhileThere,
    'movedFromTechnicianId': ?movedFromTechnicianId,
  };

  @override
  String toString() => 'PlannedRoom($roomId, ${priority.label})';
}

/// One building visit on a technician's run: the rooms there, low to high.
@immutable
final class PlanStop {
  /// Creates a stop.
  PlanStop({
    required this.buildingId,
    required List<PlannedRoom> rooms,
    required this.arrival,
    required this.arrivalMinutes,
    required this.departureMinutes,
    required this.travelMinutes,
    required this.inBuildingMinutes,
    required this.serviceMinutes,
    this.kept = false,
    List<String> reasons = const [],
  }) : rooms = List.unmodifiable(rooms),
       reasons = List.unmodifiable(reasons);

  /// Decodes a stop written by [toJson].
  factory PlanStop.fromJson(Object? json) {
    final map = asJsonMap(json, 'planStop');
    return PlanStop(
      buildingId: readString(map, 'buildingId'),
      rooms: readList(map, 'rooms', PlannedRoom.fromJson),
      arrival: readDate(map, 'arrival'),
      arrivalMinutes: readDouble(map, 'arrivalMinutes'),
      departureMinutes: readDouble(map, 'departureMinutes'),
      travelMinutes: readDouble(map, 'travelMinutes'),
      inBuildingMinutes: readDoubleOr(map, 'inBuildingMinutes', 0),
      serviceMinutes: readDouble(map, 'serviceMinutes'),
      kept: readBoolOr(map, 'kept', false),
      reasons: readStringList(map, 'reasons'),
    );
  }

  /// The building.
  final String buildingId;

  /// Rooms in visiting order: rooms in progress first, then low to high by
  /// room number.
  final List<PlannedRoom> rooms;

  /// Estimated arrival at the building.
  final DateTime arrival;

  /// [arrival] in minutes from the plan's start.
  final double arrivalMinutes;

  /// When the technician is expected to leave, in minutes from the plan's
  /// start.
  final double departureMinutes;

  /// Walking minutes to get here from the previous stop or the start.
  final double travelMinutes;

  /// Minutes moving between rooms inside the building.
  final double inBuildingMinutes;

  /// Minutes of work in the rooms.
  final double serviceMinutes;

  /// Whether the stop is kept first because work is in progress here.
  final bool kept;

  /// Short factual sentences on why the stop is where it is, for the
  /// expandable "Why this order" view.
  final List<String> reasons;

  /// Encodes this stop as JSON.
  JsonMap toJson() => {
    'buildingId': buildingId,
    'rooms': [for (final room in rooms) room.toJson()],
    'arrival': encodeDate(arrival),
    'arrivalMinutes': arrivalMinutes,
    'departureMinutes': departureMinutes,
    'travelMinutes': travelMinutes,
    'inBuildingMinutes': inBuildingMinutes,
    'serviceMinutes': serviceMinutes,
    'kept': kept,
    'reasons': [...reasons],
  };

  @override
  String toString() => 'PlanStop($buildingId, ${rooms.length} rooms)';
}

/// One technician's ordered run.
@immutable
final class TechnicianRoute {
  /// Creates a route.
  TechnicianRoute({
    required this.technicianId,
    required this.label,
    required List<PlanStop> stops,
  }) : stops = List.unmodifiable(stops);

  /// Decodes a route written by [toJson].
  factory TechnicianRoute.fromJson(Object? json) {
    final map = asJsonMap(json, 'technicianRoute');
    return TechnicianRoute(
      technicianId: readString(map, 'technicianId'),
      label: readString(map, 'label'),
      stops: readList(map, 'stops', PlanStop.fromJson),
    );
  }

  /// The technician.
  final String technicianId;

  /// Their name or call sign, as the commander entered it.
  final String label;

  /// Building visits in order.
  final List<PlanStop> stops;

  /// Every room on the run, in order.
  Iterable<PlannedRoom> get rooms => stops.expand((stop) => stop.rooms);

  /// Walking minutes, between and inside buildings.
  double get travelMinutes => stops.fold(
    0.0,
    (sum, stop) => sum + stop.travelMinutes + stop.inBuildingMinutes,
  );

  /// Minutes from the plan's start until the last room is finished.
  double get finishMinutes => stops.isEmpty ? 0 : stops.last.departureMinutes;

  /// Encodes this route as JSON.
  JsonMap toJson() => {
    'technicianId': technicianId,
    'label': label,
    'stops': [for (final stop in stops) stop.toJson()],
  };

  @override
  String toString() => 'TechnicianRoute($technicianId, ${stops.length} stops)';
}

/// Why a room is not on any run.
enum UnassignedReason {
  /// No technician is available.
  noTechniciansAvailable,

  /// A reason from a newer version.
  other,
}

/// A room the plan could not give to anyone.
@immutable
final class UnassignedJob {
  /// Creates an entry.
  const UnassignedJob({
    required this.roomId,
    required this.buildingId,
    required this.roomNumber,
    required this.priority,
    required this.reason,
  });

  /// Decodes an entry written by [toJson].
  factory UnassignedJob.fromJson(Object? json) {
    final map = asJsonMap(json, 'unassignedJob');
    return UnassignedJob(
      roomId: readString(map, 'roomId'),
      buildingId: readString(map, 'buildingId'),
      roomNumber: readString(map, 'roomNumber'),
      priority: Priority.fromJson(map['priority']),
      reason: readEnumOr(
        map,
        'reason',
        UnassignedReason.values,
        UnassignedReason.other,
      ),
    );
  }

  /// The room.
  final String roomId;

  /// Its building.
  final String buildingId;

  /// The room number as given.
  final String roomNumber;

  /// Its priority.
  final Priority priority;

  /// Why it is not assigned.
  final UnassignedReason reason;

  /// The reason as a sentence.
  String get reasonText => switch (reason) {
    UnassignedReason.noTechniciansAvailable => 'No technicians are available.',
    UnassignedReason.other => 'Not assigned.',
  };

  /// Encodes this entry as JSON.
  JsonMap toJson() => {
    'roomId': roomId,
    'buildingId': buildingId,
    'roomNumber': roomNumber,
    'priority': priority.toJson(),
    'reason': reason.name,
  };
}

/// The plan's objective, term by term. Costs are in weighted minutes:
/// planner weight times minutes.
@immutable
final class ObjectiveBreakdown {
  /// Creates a breakdown.
  const ObjectiveBreakdown({
    this.lateness = 0,
    this.earlyArrival = 0,
    this.travelMinutes = 0,
    this.travelCost = 0,
    this.stickiness = 0,
    this.roomsPastDeadline = 0,
    this.roomsMoved = 0,
  });

  /// Decodes a breakdown written by [toJson].
  factory ObjectiveBreakdown.fromJson(Object? json) {
    final map = asJsonMap(json, 'objective');
    return ObjectiveBreakdown(
      lateness: readDoubleOr(map, 'lateness', 0),
      earlyArrival: readDoubleOr(map, 'earlyArrival', 0),
      travelMinutes: readDoubleOr(map, 'travelMinutes', 0),
      travelCost: readDoubleOr(map, 'travelCost', 0),
      stickiness: readDoubleOr(map, 'stickiness', 0),
      roomsPastDeadline: readIntOr(map, 'roomsPastDeadline', 0),
      roomsMoved: readIntOr(map, 'roomsMoved', 0),
    );
  }

  /// Sum of weight times minutes past the deadline, for rooms with a
  /// deadline, plus weight times minutes until arrival, for rooms without.
  final double lateness;

  /// Sum of weight times `PlannerOptions.earlyArrivalFactor` times minutes
  /// until arrival, for rooms with a deadline.
  final double earlyArrival;

  /// Total walking minutes, between and inside buildings.
  final double travelMinutes;

  /// [travelMinutes] times `DispatchSettings.travelWeight`.
  final double travelCost;

  /// Penalty for rooms given to another technician than in the previous
  /// plan.
  final double stickiness;

  /// Rooms expected after their deadline.
  final int roomsPastDeadline;

  /// Rooms given to another technician than the one they were with (see
  /// `PlannedRoom.movedFromTechnicianId`).
  final int roomsMoved;

  /// The objective the planner minimizes.
  double get total => lateness + earlyArrival + travelCost + stickiness;

  /// Encodes this breakdown as JSON.
  JsonMap toJson() => {
    'lateness': lateness,
    'earlyArrival': earlyArrival,
    'travelMinutes': travelMinutes,
    'travelCost': travelCost,
    'stickiness': stickiness,
    'total': total,
    'roomsPastDeadline': roomsPastDeadline,
    'roomsMoved': roomsMoved,
  };
}

/// How much work the solver did. Deterministic for a given input.
@immutable
final class SolverStats {
  /// Creates stats.
  const SolverStats({
    this.evaluations = 0,
    this.improvingMoves = 0,
    this.reachedLimit = false,
  });

  /// Decodes stats written by [toJson].
  factory SolverStats.fromJson(Object? json) {
    final map = asJsonMap(json, 'solverStats');
    return SolverStats(
      evaluations: readIntOr(map, 'evaluations', 0),
      improvingMoves: readIntOr(map, 'improvingMoves', 0),
      reachedLimit: readBoolOr(map, 'reachedLimit', false),
    );
  }

  /// Candidate moves evaluated by the improvement phase.
  final int evaluations;

  /// Moves that improved the plan and were kept.
  final int improvingMoves;

  /// Whether the improvement phase stopped at its evaluation limit rather
  /// than because no move helped.
  final bool reachedLimit;

  /// Encodes these stats as JSON.
  JsonMap toJson() => {
    'evaluations': evaluations,
    'improvingMoves': improvingMoves,
    'reachedLimit': reachedLimit,
  };
}

/// A dispatch plan: one ordered run per technician, plus the rooms no one
/// could take.
@immutable
final class Plan {
  /// Creates a plan.
  Plan({
    required this.createdAt,
    required List<TechnicianRoute> routes,
    List<UnassignedJob> unassigned = const [],
    this.objective = const ObjectiveBreakdown(),
    List<String> explanations = const [],
    this.stats = const SolverStats(),
  }) : routes = List.unmodifiable(routes),
       unassigned = List.unmodifiable(unassigned),
       explanations = List.unmodifiable(explanations);

  /// Decodes a plan written by [toJson].
  factory Plan.fromJson(Object? json) {
    final map = asJsonMap(json, 'plan');
    final objective = map['objective'];
    final stats = map['stats'];
    return Plan(
      createdAt: readDate(map, 'createdAt'),
      routes: readList(map, 'routes', TechnicianRoute.fromJson),
      unassigned: readList(map, 'unassigned', UnassignedJob.fromJson),
      objective: objective == null
          ? const ObjectiveBreakdown()
          : ObjectiveBreakdown.fromJson(objective),
      explanations: readStringList(map, 'explanations'),
      stats: stats == null ? const SolverStats() : SolverStats.fromJson(stats),
    );
  }

  /// The moment the plan starts from.
  final DateTime createdAt;

  /// One route per available technician, in the input order. A technician
  /// with nothing to do has an empty route.
  final List<TechnicianRoute> routes;

  /// Rooms not on any route.
  final List<UnassignedJob> unassigned;

  /// The objective, term by term.
  final ObjectiveBreakdown objective;

  /// Short factual sentences about the plan as a whole.
  final List<String> explanations;

  /// Solver effort.
  final SolverStats stats;

  /// Room ID to technician ID for every planned room.
  Map<String, String> get assignments => {
    for (final route in routes)
      for (final room in route.rooms) room.roomId: route.technicianId,
  };

  /// The route of [technicianId], or `null`.
  TechnicianRoute? routeFor(String technicianId) {
    for (final route in routes) {
      if (route.technicianId == technicianId) return route;
    }
    return null;
  }

  /// Encodes this plan as JSON.
  JsonMap toJson() => {
    'createdAt': encodeDate(createdAt),
    'routes': [for (final route in routes) route.toJson()],
    'unassigned': [for (final job in unassigned) job.toJson()],
    'objective': objective.toJson(),
    'explanations': [...explanations],
    'stats': stats.toJson(),
  };

  /// Equal when the JSON forms are equal.
  @override
  bool operator ==(Object other) =>
      other is Plan && deepEquality.equals(other.toJson(), toJson());

  @override
  int get hashCode => deepEquality.hash(toJson());

  @override
  String toString() =>
      'Plan(${routes.length} routes, ${unassigned.length} unassigned)';
}
