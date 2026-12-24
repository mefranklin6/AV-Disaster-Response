import 'package:meta/meta.dart';

import '../model/campus.dart';
import '../model/geo.dart';
import '../model/incident.dart';
import '../model/priority.dart';
import '../model/room.dart';
import '../model/settings/travel_settings.dart';
import '../model/technician.dart';
import 'plan.dart';

/// One affected room for the dispatch planner to place on a technician's
/// run.
///
/// The caller fills it from the priority engine and the incident's room
/// work, so the planner does not depend on either.
@immutable
final class Job {
  /// Creates a job.
  const Job({
    required this.roomId,
    required this.buildingId,
    required this.roomNumber,
    required this.priority,
    required this.plannerWeight,
    this.deadline,
    required this.serviceMinutes,
    this.state = RoomWorkState.pending,
    this.technicianId,
    this.startedAt,
  });

  /// The room.
  final String roomId;

  /// The building the room is in.
  final String buildingId;

  /// The room number, for low-to-high order inside a building.
  final RoomNumber roomNumber;

  /// The room's priority. The planner places P1 work first.
  final Priority priority;

  /// How much reaching this room early is worth, usually
  /// `PrioritySettings.weightFor(priority)` times the room's weight.
  final double plannerWeight;

  /// When the room should be reached by, such as the end of the class in
  /// session or the start of the next one; `null` when there is none.
  final DateTime? deadline;

  /// Minutes of work in the room once there. For a room in progress with
  /// [startedAt], the planner counts only the minutes left (see
  /// [minutesLeftAt]); without [startedAt], this is taken as the minutes
  /// left.
  final double serviceMinutes;

  /// The room's work status. Done and blocked rooms are not planned.
  final RoomWorkState state;

  /// The technician the room is assigned to or being worked by, if any.
  final String? technicianId;

  /// When work in the room began, for a room in progress
  /// (`RoomWork.startedAt`). Ignored in other states.
  final DateTime? startedAt;

  /// The least time a room in progress is planned to take, even when the
  /// work has run past [serviceMinutes]: the technician is still there.
  static const double minMinutesLeft = 1;

  /// Minutes of work left at [now]: [serviceMinutes], less the time since
  /// [startedAt] for a room in progress, but at least [minMinutesLeft]
  /// (or [serviceMinutes] when that is less). A missing, negative or
  /// non-finite [serviceMinutes] is 0.
  double minutesLeftAt(DateTime now) {
    final total = serviceMinutes.isFinite && serviceMinutes > 0
        ? serviceMinutes
        : 0.0;
    final started = startedAt;
    if (state != RoomWorkState.inProgress || started == null || total == 0) {
      return total;
    }
    final spent =
        now.difference(started).inMicroseconds / Duration.microsecondsPerMinute;
    if (spent <= 0) return total;
    final left = total - spent;
    final floor = total < minMinutesLeft ? total : minMinutesLeft;
    return left < floor ? floor : left;
  }

  @override
  String toString() => 'Job($roomId, ${priority.label}, ${state.name})';
}

/// A technician available to the planner.
@immutable
final class PlanTechnician {
  /// Creates a technician entry.
  const PlanTechnician({
    required this.id,
    required this.label,
    required this.origin,
    this.currentBuildingId,
  });

  /// Builds an entry from a roster [technician], starting at [origin] (see
  /// `Technician.origin`).
  factory PlanTechnician.fromTechnician(
    Technician technician,
    GeoPoint origin,
  ) => PlanTechnician(
    id: technician.id,
    label: technician.label,
    origin: origin,
    currentBuildingId: technician.currentBuildingId,
  );

  /// Stable identifier.
  final String id;

  /// The name or call sign shown on run sheets.
  final String label;

  /// Where the technician is now, or starts from.
  final GeoPoint origin;

  /// The building the technician is in, when known. Walks from here use
  /// building-to-building times, including overrides.
  final String? currentBuildingId;

  @override
  String toString() => 'PlanTechnician($id)';
}

/// Tuning for the planner beyond `DispatchSettings`. The defaults suit most
/// campuses; change them in tests or for experiments.
@immutable
final class PlannerOptions {
  /// Creates options.
  const PlannerOptions({
    this.earlyArrivalFactor = 0.5,
    this.largeBuildingMinRooms = 4,
    this.minSplitGain = 10,
    this.evaluationsPerBudgetMs = 250,
    this.unknownLocationMinutes = 10,
  });

  /// Share of a job's weight charged per minute of waiting even before its
  /// deadline, so that among rooms that will all be reached in time, the
  /// higher-weight ones still come first. 0 turns it off.
  ///
  /// With the default planner weights (100, 40, 20, 5, 1) and deadlines only
  /// on P1 to P3 rooms, 0.5 makes a minute of waiting cost 50, 20, 10, 5 and
  /// 1 for P1 to P5, so priorities stay in order until a deadline is at
  /// risk.
  final double earlyArrivalFactor;

  /// A building visit with at least this many rooms may be split across
  /// technicians.
  final int largeBuildingMinRooms;

  /// The least objective gain, in weighted minutes, that justifies splitting
  /// a building visit across technicians.
  final double minSplitGain;

  /// Candidate moves the improvement phase may evaluate per millisecond of
  /// `DispatchSettings.solverTimeBudgetMs`. The phase stops at this count,
  /// never at a wall-clock time, so the same input always gives the same
  /// plan.
  final int evaluationsPerBudgetMs;

  /// Minutes assumed for a walk to or from a building with no location.
  final double unknownLocationMinutes;
}

/// Everything the planner needs for one plan.
@immutable
final class PlanInput {
  /// Creates an input. The lists are copied.
  PlanInput({
    required this.now,
    required List<PlanTechnician> technicians,
    required List<Job> jobs,
    required List<Building> buildings,
    this.previousPlan,
    this.dispatch = const DispatchSettings(),
    this.travel = const TravelSettings(),
    this.options = const PlannerOptions(),
  }) : technicians = List.unmodifiable(technicians),
       jobs = List.unmodifiable(jobs),
       buildings = List.unmodifiable(buildings);

  /// The moment the plan starts from. Arrival times count from here.
  final DateTime now;

  /// Technicians who can take work, in the order the commander lists them.
  /// A repeated ID is planned once, as its first entry.
  final List<PlanTechnician> technicians;

  /// Affected rooms, in any order.
  ///
  /// Jobs that share a room ID are planned once: the one furthest along
  /// (in progress, assigned, pending), then the most urgent, is kept.
  final List<Job> jobs;

  /// Buildings, for walking times. Buildings missing here, or with no
  /// location, use `PlannerOptions.unknownLocationMinutes`.
  final List<Building> buildings;

  /// The plan being replaced, if any. Moving a room to another technician
  /// than in this plan costs `DispatchSettings.stickinessMinutes`.
  ///
  /// An assigned or in-progress job's own `Job.technicianId` is newer than
  /// this plan and wins, so a room the commander reassigned by hand stays
  /// with its new technician.
  final Plan? previousPlan;

  /// Solver tuning.
  final DispatchSettings dispatch;

  /// Walking-time model.
  final TravelSettings travel;

  /// Further tuning.
  final PlannerOptions options;
}
