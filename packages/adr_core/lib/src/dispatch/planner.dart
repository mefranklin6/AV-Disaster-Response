import 'dart:math' as math;
import 'dart:typed_data';

import '../comms/plain_text.dart';
import '../model/incident.dart';
import '../model/priority.dart';
import 'plan.dart';
import 'plan_input.dart';
import 'travel_model.dart';

/// Splits affected rooms across technicians by priority and walking time.
///
/// It minimizes, over every planned room, its planner weight times its
/// lateness (minutes past the deadline, or minutes until arrival when there
/// is no deadline), plus a small charge per minute of waiting for rooms with
/// a deadline, plus `DispatchSettings.travelWeight` times walking minutes,
/// plus a stickiness charge for moving a room to another technician than in
/// the previous plan.
///
/// It performs the following:
/// 1. Drops done and blocked rooms, and keeps rooms in progress first on
///    their technician's run.
/// 2. Groups rooms into building visits and places them tier by tier (P1
///    first) with regret-2 insertion. Before each tier, rooms in a building a
///    technician already visits for higher-priority work are pulled into
///    that visit when they add at most
///    `DispatchSettings.whileThereMaxExtraMinutes`.
/// 3. Improves the plan with relocate, swap, 2-opt and room moves between
///    technicians (splitting a large building only for a clear gain).
///
/// The improvement phase stops after a fixed number of evaluated moves
/// derived from `DispatchSettings.solverTimeBudgetMs`, never at a clock
/// time, so the same input always gives the same plan.
final class DispatchPlanner {
  /// Creates a planner.
  const DispatchPlanner();

  /// Plans [input].
  Plan plan(PlanInput input) => _Solver(input).solve();
}

const double _eps = 1e-9;

final class _J {
  _J(
    this.job, {
    required this.deadlineMinutes,
    required this.previousTechnicianId,
    required this.stickyTechnicianId,
    required this.stickyIndex,
    required this.locked,
    required this.service,
  });

  final Job job;

  /// Deadline in minutes from now, or `null`.
  final double? deadlineMinutes;

  /// The technician the previous plan had, for display.
  final String? previousTechnicianId;

  /// The previous technician when they are still available; moving the job
  /// away from them costs stickiness.
  final String? stickyTechnicianId;

  /// Index of [stickyTechnicianId] in the technician list, or -1.
  final int stickyIndex;

  /// In progress with an available technician: fixed at the front.
  final bool locked;

  bool whileThere = false;

  int get tier => job.priority.level ?? 6;

  late final double weight = job.plannerWeight.isFinite && job.plannerWeight > 0
      ? job.plannerWeight
      : 0;

  /// Minutes of work in the room: what is left, for a room in progress
  /// (`Job.minutesLeftAt`).
  final double service;

  static int compare(_J a, _J b) {
    if (a.locked != b.locked) return a.locked ? -1 : 1;
    final byNumber = a.job.roomNumber.compareTo(b.job.roomNumber);
    return byNumber != 0 ? byNumber : a.job.roomId.compareTo(b.job.roomId);
  }
}

final class _Visit {
  _Visit(this.buildingId, this.b, Iterable<_J> jobs, {this.locked = false})
    : jobs = List.unmodifiable(jobs.toList()..sort(_J.compare));

  final String buildingId;

  /// Index of [buildingId] in the solver's travel matrix.
  final int b;
  final List<_J> jobs;
  final bool locked;

  int get bestTier => jobs.fold(99, (best, j) => math.min(best, j.tier));

  _Visit plus(Iterable<_J> more) =>
      _Visit(buildingId, b, [...jobs, ...more], locked: locked);

  _Visit minus(Set<_J> removed) => _Visit(buildingId, b, [
    for (final j in jobs)
      if (!removed.contains(j)) j,
  ], locked: locked);
}

final class _Chunk {
  _Chunk(this.index, this.tier, this.buildingId, this.b, this.jobs);

  final int index;
  final int tier;
  final String buildingId;
  final int b;
  List<_J> jobs;

  double get weight => jobs.fold(0.0, (sum, j) => sum + j.weight);
}

/// Where a chunk would go on one route: merged into visit [mergeIndex], or
/// as a new visit at [insertAt].
final class _Option {
  const _Option(this.delta, {this.mergeIndex = -1, this.insertAt = -1});

  final double delta;
  final int mergeIndex;
  final int insertAt;
}

final class _Solver {
  _Solver(this.input)
    : travel = TravelModel(
        input.travel,
        input.buildings,
        unknownLocationMinutes: input.options.unknownLocationMinutes,
      ),
      techs = _distinctTechnicians(input.technicians),
      buildingNames = {for (final b in input.buildings) b.id: b.name};

  /// The technicians with repeated IDs dropped (the first entry wins), so
  /// each technician has exactly one route.
  static List<PlanTechnician> _distinctTechnicians(
    List<PlanTechnician> technicians,
  ) {
    final seen = <String>{};
    return [
      for (final t in technicians)
        if (seen.add(t.id)) t,
    ];
  }

  final PlanInput input;
  final TravelModel travel;
  final List<PlanTechnician> techs;
  final Map<String, String> buildingNames;

  late final List<List<_Visit>> routes = [for (final _ in techs) <_Visit>[]];

  /// Building ID to its index in [between] and [fromStart].
  final Map<String, int> buildingIndex = {};

  /// Walking minutes from building `i` to building `j`.
  late final List<Float64List> between;

  /// Walking minutes from technician `t`'s position to building `j`.
  late final List<Float64List> fromStart;
  late final List<double> costs = List.filled(techs.length, 0);
  late final List<double> finishes = List.filled(techs.length, 0);

  int evaluations = 0;
  int improvingMoves = 0;
  bool reachedLimit = false;

  /// The most budget the evaluation limit is derived from, matching the
  /// largest `solverTimeBudgetMs` that `DispatchSettings.validate` accepts.
  static const int maxBudgetMs = 10000;

  late final int evaluationLimit = math.max(
    1,
    input.dispatch.solverTimeBudgetMs.clamp(0, maxBudgetMs) *
        math.max(0, input.options.evaluationsPerBudgetMs),
  );

  late final double perRoom = travel.perRoomMinutes;

  String nameOf(String buildingId) => buildingNames[buildingId] ?? buildingId;

  double minutesFromNow(DateTime moment) =>
      moment.difference(input.now).inMicroseconds /
      Duration.microsecondsPerMinute;

  DateTime atMinutes(double minutes) => input.now.add(
    Duration(microseconds: (minutes * Duration.microsecondsPerMinute).round()),
  );

  // ---------------------------------------------------------------------
  // Cost model.

  static double _nonNegative(double value) =>
      value.isFinite && value > 0 ? value : 0;

  late final double earlyFactor = _nonNegative(
    input.options.earlyArrivalFactor,
  );
  late final double stickinessMinutes = _nonNegative(
    input.dispatch.stickinessMinutes,
  );
  late final double travelWeight = _nonNegative(input.dispatch.travelWeight);
  late final double whileThereLimit = _nonNegative(
    input.dispatch.whileThereMaxExtraMinutes,
  );

  double jobCost(_J j, double arrival, int t) {
    final deadline = j.deadlineMinutes;
    var cost = deadline == null
        ? j.weight * arrival
        : j.weight * (math.max(0, arrival - deadline) + earlyFactor * arrival);
    if (j.stickyIndex >= 0 && j.stickyIndex != t) {
      cost += j.weight * stickinessMinutes;
    }
    return cost;
  }

  /// Fills [buildingIndex], [between] and [fromStart] for every building a
  /// job or technician refers to, so the search never hashes IDs.
  void buildMatrices(Iterable<String> buildingIds) {
    for (final id in buildingIds) {
      buildingIndex.putIfAbsent(id, () => buildingIndex.length);
    }
    final ids = buildingIndex.keys.toList();
    between = [
      for (final from in ids)
        Float64List.fromList([
          for (final to in ids) travel.minutesBetween(from, to),
        ]),
    ];
    fromStart = [
      for (final tech in techs)
        Float64List.fromList([
          for (final to in ids)
            travel.minutesFrom(
              point: tech.origin,
              fromBuildingId: tech.currentBuildingId,
              to: to,
            ),
        ]),
    ];
  }

  int indexOf(String buildingId) => buildingIndex[buildingId]!;

  double walkTo(int t, int index, List<_Visit> visits) {
    final visit = visits[index];
    if (index == 0) return visit.locked ? 0 : fromStart[t][visit.b];
    return between[visits[index - 1].b][visit.b];
  }

  /// Cost and finish time of [visits] for technician [t].
  (double, double) simulate(int t, List<_Visit> visits) {
    var time = 0.0;
    var walked = 0.0;
    var cost = 0.0;
    for (var i = 0; i < visits.length; i++) {
      final walk = walkTo(t, i, visits);
      time += walk;
      walked += walk;
      final jobs = visits[i].jobs;
      for (var k = 0; k < jobs.length; k++) {
        if (k > 0) {
          time += perRoom;
          walked += perRoom;
        }
        cost += jobCost(jobs[k], time, t);
        time += jobs[k].service;
      }
    }
    return (cost + travelWeight * walked, time);
  }

  void setRoute(int t, List<_Visit> visits) {
    routes[t] = visits;
    final (cost, finish) = simulate(t, visits);
    costs[t] = cost;
    finishes[t] = finish;
  }

  static int lockedPrefix(List<_Visit> visits) {
    var n = 0;
    while (n < visits.length && visits[n].locked) {
      n++;
    }
    return n;
  }

  static int indexOfBuilding(List<_Visit> visits, String buildingId) {
    for (var i = 0; i < visits.length; i++) {
      if (visits[i].buildingId == buildingId) return i;
    }
    return -1;
  }

  static List<_Visit> replaced(List<_Visit> visits, int index, _Visit visit) =>
      [...visits]..[index] = visit;

  static List<_Visit> inserted(List<_Visit> visits, int index, _Visit visit) =>
      [...visits]..insert(index, visit);

  static List<_Visit> removed(List<_Visit> visits, int index) =>
      [...visits]..removeAt(index);

  // ---------------------------------------------------------------------
  // Solve.

  Plan solve() {
    final (jobsByRoom, duplicates) = _dedupe(input.jobs);
    final active = [
      for (final job in jobsByRoom)
        if (job.state != RoomWorkState.done &&
            job.state != RoomWorkState.blocked)
          job,
    ]..sort(_compareJobs);
    final excluded = jobsByRoom.length - active.length;

    if (techs.isEmpty) {
      return Plan(
        createdAt: input.now,
        routes: const [],
        unassigned: [
          for (final job in active)
            UnassignedJob(
              roomId: job.roomId,
              buildingId: job.buildingId,
              roomNumber: job.roomNumber.raw,
              priority: job.priority,
              reason: UnassignedReason.noTechniciansAvailable,
            ),
        ],
        explanations: [
          if (active.isNotEmpty)
            '${PlainText.count(active.length, 'room')} not assigned: '
                'no technicians are available.',
          if (excluded > 0)
            '${PlainText.count(excluded, 'room')} done or blocked '
                'and not planned.',
          ?_duplicateText(duplicates),
        ],
      );
    }

    final techIndex = {for (var i = 0; i < techs.length; i++) techs[i].id: i};
    buildMatrices([for (final job in active) job.buildingId]);
    final previous = input.previousPlan?.assignments ?? const {};
    final jobs = <_J>[];
    for (final job in active) {
      // The room's own work record is newer than the previous plan: a room
      // the commander reassigned by hand stays with its new technician.
      final current =
          job.state == RoomWorkState.assigned ||
              job.state == RoomWorkState.inProgress
          ? job.technicianId
          : null;
      final prior = current ?? previous[job.roomId];
      final deadline = job.deadline;
      jobs.add(
        _J(
          job,
          deadlineMinutes: deadline == null ? null : minutesFromNow(deadline),
          previousTechnicianId: prior,
          stickyTechnicianId: techIndex.containsKey(prior) ? prior : null,
          stickyIndex: techIndex[prior] ?? -1,
          locked:
              job.state == RoomWorkState.inProgress &&
              techIndex.containsKey(job.technicianId),
          service: job.minutesLeftAt(input.now),
        ),
      );
    }

    _placeLocked(jobs, techIndex);
    for (var t = 0; t < techs.length; t++) {
      setRoute(t, routes[t]);
    }
    _insertTiers(jobs.where((j) => !j.locked).toList());
    _improve();
    return _buildPlan(jobs, excluded, duplicates);
  }

  static int _stateRank(RoomWorkState state) => switch (state) {
    RoomWorkState.inProgress => 0,
    RoomWorkState.assigned => 1,
    RoomWorkState.pending => 2,
    RoomWorkState.blocked => 3,
    RoomWorkState.done => 4,
  };

  /// Keeps one job per room ID, whatever the input order: the one furthest
  /// along (in progress, then assigned, then pending), then the most urgent,
  /// then the heaviest. Returns the kept jobs and how many were dropped.
  static (List<Job>, int) _dedupe(List<Job> jobs) {
    final kept = <String, Job>{};
    for (final job in jobs) {
      final other = kept[job.roomId];
      if (other == null || _preferred(job, other)) kept[job.roomId] = job;
    }
    return (kept.values.toList(), jobs.length - kept.length);
  }

  static bool _preferred(Job a, Job b) {
    final byState = _stateRank(a.state).compareTo(_stateRank(b.state));
    if (byState != 0) return byState < 0;
    final byPriority = a.priority.compareTo(b.priority);
    if (byPriority != 0) return byPriority < 0;
    final aw = a.plannerWeight.isFinite ? a.plannerWeight : 0.0;
    final bw = b.plannerWeight.isFinite ? b.plannerWeight : 0.0;
    if (aw != bw) return aw > bw;
    final byBuilding = a.buildingId.compareTo(b.buildingId);
    if (byBuilding != 0) return byBuilding < 0;
    final byNumber = a.roomNumber.compareTo(b.roomNumber);
    if (byNumber != 0) return byNumber < 0;
    final byTech = (a.technicianId ?? '').compareTo(b.technicianId ?? '');
    if (byTech != 0) return byTech < 0;
    final ad = a.deadline?.microsecondsSinceEpoch;
    final bd = b.deadline?.microsecondsSinceEpoch;
    if (ad != bd) return bd == null || (ad != null && ad < bd);
    return a.serviceMinutes < b.serviceMinutes;
  }

  static String? _duplicateText(int duplicates) => duplicates == 0
      ? null
      : '${PlainText.count(duplicates, 'duplicate room entry', 'duplicate room entries')} '
            'ignored.';

  static int _compareJobs(Job a, Job b) {
    final byBuilding = a.buildingId.compareTo(b.buildingId);
    if (byBuilding != 0) return byBuilding;
    final byNumber = a.roomNumber.compareTo(b.roomNumber);
    return byNumber != 0 ? byNumber : a.roomId.compareTo(b.roomId);
  }

  void _placeLocked(List<_J> jobs, Map<String, int> techIndex) {
    for (var t = 0; t < techs.length; t++) {
      final byBuilding = <String, List<_J>>{};
      for (final j in jobs) {
        if (j.locked && techIndex[j.job.technicianId] == t) {
          byBuilding.putIfAbsent(j.job.buildingId, () => []).add(j);
        }
      }
      final current = techs[t].currentBuildingId;
      final ids = byBuilding.keys.toList()
        ..sort((a, b) {
          if (a == current) return -1;
          if (b == current) return 1;
          return a.compareTo(b);
        });
      routes[t] = [
        for (final id in ids)
          _Visit(id, indexOf(id), byBuilding[id]!, locked: true),
      ];
    }
  }

  // ---------------------------------------------------------------------
  // Construction: tiered regret-2 insertion with "while you're there".

  void _insertTiers(List<_J> free) {
    final grouped = <(int, String), List<_J>>{};
    for (final j in free) {
      grouped.putIfAbsent((j.tier, j.job.buildingId), () => []).add(j);
    }
    final keys = grouped.keys.toList()
      ..sort((a, b) {
        final byTier = a.$1.compareTo(b.$1);
        return byTier != 0 ? byTier : a.$2.compareTo(b.$2);
      });
    final chunks = [
      for (var i = 0; i < keys.length; i++)
        _Chunk(
          i,
          keys[i].$1,
          keys[i].$2,
          indexOf(keys[i].$2),
          grouped[keys[i]]!,
        ),
    ];
    final tiers = {for (final c in chunks) c.tier}.toList()..sort();
    final whileThereUsed = <(int, String), double>{};
    for (final tier in tiers) {
      final inTier = chunks.where((c) => c.tier == tier).toList();
      for (final chunk in inTier) {
        _pullInWhileThere(chunk, whileThereUsed);
      }
      _regretInsert(inTier.where((c) => c.jobs.isNotEmpty).toList());
    }
  }

  void _pullInWhileThere(_Chunk chunk, Map<(int, String), double> used) {
    final limit = whileThereLimit;
    final remaining = <_J>[];
    for (final j in chunk.jobs) {
      var bestT = -1;
      var bestExtra = double.infinity;
      List<_Visit>? bestVisits;
      for (var t = 0; t < techs.length; t++) {
        final index = indexOfBuilding(routes[t], chunk.buildingId);
        if (index < 0 || routes[t][index].bestTier >= chunk.tier) continue;
        final visits = replaced(routes[t], index, routes[t][index].plus([j]));
        final (_, finish) = simulate(t, visits);
        final extra = finish - finishes[t];
        final total = (used[(t, chunk.buildingId)] ?? 0) + extra;
        if (total <= limit + _eps && extra < bestExtra - _eps) {
          bestT = t;
          bestExtra = extra;
          bestVisits = visits;
        }
      }
      if (bestVisits == null) {
        remaining.add(j);
        continue;
      }
      j.whileThere = true;
      used.update(
        (bestT, chunk.buildingId),
        (value) => value + bestExtra,
        ifAbsent: () => bestExtra,
      );
      setRoute(bestT, bestVisits);
    }
    chunk.jobs = remaining;
  }

  _Option _bestOption(_Chunk chunk, int t) {
    final visits = routes[t];
    final index = indexOfBuilding(visits, chunk.buildingId);
    if (index >= 0) {
      final (cost, _) = simulate(
        t,
        replaced(visits, index, visits[index].plus(chunk.jobs)),
      );
      return _Option(cost - costs[t], mergeIndex: index);
    }
    final visit = _Visit(chunk.buildingId, chunk.b, chunk.jobs);
    var best = const _Option(double.infinity);
    for (var p = lockedPrefix(visits); p <= visits.length; p++) {
      final (cost, _) = simulate(t, inserted(visits, p, visit));
      final delta = cost - costs[t];
      if (delta < best.delta - _eps) best = _Option(delta, insertAt: p);
    }
    return best;
  }

  void _regretInsert(List<_Chunk> pending) {
    final options = {
      for (final c in pending)
        c.index: [for (var t = 0; t < techs.length; t++) _bestOption(c, t)],
    };
    while (pending.isNotEmpty) {
      _Chunk? pick;
      var pickT = -1;
      var pickRegret = double.negativeInfinity;
      var pickBest = double.infinity;
      for (final chunk in pending) {
        final row = options[chunk.index]!;
        var best = double.infinity;
        var second = double.infinity;
        var bestT = -1;
        for (var t = 0; t < row.length; t++) {
          final d = row[t].delta;
          if (d < best - _eps) {
            second = best;
            best = d;
            bestT = t;
          } else if (d < second - _eps) {
            second = d;
          }
        }
        final regret = techs.length < 2 || second.isInfinite
            ? 0.0
            : second - best;
        final better =
            pick == null ||
            regret > pickRegret + _eps ||
            ((regret - pickRegret).abs() <= _eps &&
                (chunk.weight > pick.weight + _eps ||
                    ((chunk.weight - pick.weight).abs() <= _eps &&
                        best < pickBest - _eps)));
        if (better) {
          pick = chunk;
          pickT = bestT;
          pickRegret = regret;
          pickBest = best;
        }
      }
      final chunk = pick!;
      // Every delta is finite (the travel model never returns NaN or
      // infinity), so a best technician exists; fall back to the first one
      // rather than fail if that ever changes.
      if (pickT < 0) pickT = 0;
      final option = options[chunk.index]![pickT];
      final visits = routes[pickT];
      setRoute(
        pickT,
        option.mergeIndex >= 0
            ? replaced(
                visits,
                option.mergeIndex,
                visits[option.mergeIndex].plus(chunk.jobs),
              )
            : inserted(
                visits,
                option.insertAt,
                _Visit(chunk.buildingId, chunk.b, chunk.jobs),
              ),
      );
      pending.remove(chunk);
      for (final other in pending) {
        options[other.index]![pickT] = _bestOption(other, pickT);
      }
    }
  }

  // ---------------------------------------------------------------------
  // Improvement: deterministic first-improvement local search.

  bool get stop {
    if (evaluations >= evaluationLimit) reachedLimit = true;
    return reachedLimit;
  }

  /// Applies [changes] when they lower the objective by more than
  /// [minGain].
  bool attempt(
    int a,
    List<_Visit> routeA, [
    int b = -1,
    List<_Visit>? routeB,
    double minGain = _eps,
  ]) {
    if (stop) return false;
    evaluations++;
    final (costA, finishA) = simulate(a, routeA);
    var delta = costA - costs[a];
    var costB = 0.0;
    var finishB = 0.0;
    if (routeB != null) {
      (costB, finishB) = simulate(b, routeB);
      delta += costB - costs[b];
    }
    if (delta >= -minGain) return false;
    routes[a] = routeA;
    costs[a] = costA;
    finishes[a] = finishA;
    if (routeB != null) {
      routes[b] = routeB;
      costs[b] = costB;
      finishes[b] = finishB;
    }
    improvingMoves++;
    return true;
  }

  void _improve() {
    while (!stop) {
      if (_relocate() || _swap() || _twoOpt() || _moveRooms()) continue;
      break;
    }
  }

  bool _relocate() {
    for (var a = 0; a < techs.length; a++) {
      final routeA = routes[a];
      for (var i = lockedPrefix(routeA); i < routeA.length; i++) {
        final visit = routeA[i];
        final without = removed(routeA, i);
        for (var b = 0; b < techs.length; b++) {
          if (stop) return false;
          if (b == a) {
            for (var p = lockedPrefix(without); p <= without.length; p++) {
              if (p == i) continue;
              if (attempt(a, inserted(without, p, visit))) return true;
            }
            continue;
          }
          final routeB = routes[b];
          final merge = indexOfBuilding(routeB, visit.buildingId);
          if (merge >= 0) {
            final merged = replaced(
              routeB,
              merge,
              routeB[merge].plus(visit.jobs),
            );
            if (attempt(a, without, b, merged)) return true;
            continue;
          }
          for (var p = lockedPrefix(routeB); p <= routeB.length; p++) {
            if (attempt(a, without, b, inserted(routeB, p, visit))) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  bool _swap() {
    for (var a = 0; a < techs.length; a++) {
      final routeA = routes[a];
      for (var i = lockedPrefix(routeA); i < routeA.length; i++) {
        for (var b = a; b < techs.length; b++) {
          final routeB = routes[b];
          for (var j = lockedPrefix(routeB); j < routeB.length; j++) {
            if (stop) return false;
            if (b == a) {
              if (j <= i) continue;
              final swapped = [...routeA]
                ..[i] = routeA[j]
                ..[j] = routeA[i];
              if (attempt(a, swapped)) return true;
              continue;
            }
            final va = routeA[i];
            final vb = routeB[j];
            final clashA = indexOfBuilding(routeA, vb.buildingId);
            final clashB = indexOfBuilding(routeB, va.buildingId);
            if ((clashA >= 0 && clashA != i) || (clashB >= 0 && clashB != j)) {
              continue;
            }
            if (attempt(
              a,
              replaced(routeA, i, vb),
              b,
              replaced(routeB, j, va),
            )) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  bool _twoOpt() {
    for (var a = 0; a < techs.length; a++) {
      final route = routes[a];
      for (var i = lockedPrefix(route); i < route.length - 1; i++) {
        for (var j = i + 2; j < route.length; j++) {
          if (stop) return false;
          final candidate = [
            ...route.sublist(0, i),
            ...route.sublist(i, j + 1).reversed,
            ...route.sublist(j + 1),
          ];
          if (attempt(a, candidate)) return true;
        }
      }
    }
    return false;
  }

  bool _moveRooms() {
    final largeMin = input.options.largeBuildingMinRooms;
    for (var a = 0; a < techs.length; a++) {
      final routeA = routes[a];
      for (var i = 0; i < routeA.length; i++) {
        final visit = routeA[i];
        final movable = [
          for (final j in visit.jobs)
            if (!j.locked) j,
        ];
        final large = visit.jobs.length >= largeMin;
        final subsets = <List<_J>>[
          if (movable.length > 1 || movable.length < visit.jobs.length)
            for (final j in movable) [j],
          if (large)
            for (var k = 2; k < movable.length; k++) ...[
              movable.sublist(0, k),
              movable.sublist(movable.length - k),
            ],
        ];
        for (final subset in subsets) {
          if (subset.length >= visit.jobs.length) continue;
          final remainingA = replaced(routeA, i, visit.minus(subset.toSet()));
          for (var b = 0; b < techs.length; b++) {
            if (b == a) continue;
            if (stop) return false;
            final routeB = routes[b];
            final merge = indexOfBuilding(routeB, visit.buildingId);
            if (merge >= 0) {
              final merged = replaced(
                routeB,
                merge,
                routeB[merge].plus(subset),
              );
              if (attempt(a, remainingA, b, merged)) return true;
              continue;
            }
            if (!large) continue;
            final split = _Visit(visit.buildingId, visit.b, subset);
            for (var p = lockedPrefix(routeB); p <= routeB.length; p++) {
              if (attempt(
                a,
                remainingA,
                b,
                inserted(routeB, p, split),
                input.options.minSplitGain,
              )) {
                return true;
              }
            }
          }
        }
      }
    }
    return false;
  }

  // ---------------------------------------------------------------------
  // Output.

  Plan _buildPlan(List<_J> jobs, int excluded, int duplicates) {
    var lateness = 0.0;
    var early = 0.0;
    var walkedTotal = 0.0;
    var stickiness = 0.0;
    var pastDeadline = 0;
    var moved = 0;
    final previousLabels = {
      for (final route in input.previousPlan?.routes ?? <TechnicianRoute>[])
        route.technicianId: route.label,
      for (final tech in techs) tech.id: tech.label,
    };
    final factor = earlyFactor;

    final builtRoutes = <TechnicianRoute>[];
    final stopWalks = <List<double>>[];
    for (var t = 0; t < techs.length; t++) {
      final visits = routes[t];
      final stops = <PlanStop>[];
      final walks = <double>[];
      var time = 0.0;
      for (var i = 0; i < visits.length; i++) {
        final walk = walkTo(t, i, visits);
        walks.add(walk);
        time += walk;
        walkedTotal += walk;
        final arrival = time;
        final rooms = <PlannedRoom>[];
        var service = 0.0;
        for (var k = 0; k < visits[i].jobs.length; k++) {
          final j = visits[i].jobs[k];
          if (k > 0) {
            time += perRoom;
            walkedTotal += perRoom;
          }
          final deadline = j.deadlineMinutes;
          final late = deadline == null ? 0.0 : math.max(0.0, time - deadline);
          if (deadline == null) {
            lateness += j.weight * time;
          } else {
            lateness += j.weight * late;
            early += j.weight * factor * time;
            if (late > _eps) pastDeadline++;
          }
          final sticky = j.stickyTechnicianId;
          if (sticky != null && sticky != techs[t].id) {
            stickiness += j.weight * stickinessMinutes;
          }
          final prior = j.previousTechnicianId;
          final movedFrom = prior != null && prior != techs[t].id
              ? prior
              : null;
          if (movedFrom != null) moved++;
          rooms.add(
            PlannedRoom(
              roomId: j.job.roomId,
              buildingId: j.job.buildingId,
              roomNumber: j.job.roomNumber.raw,
              priority: j.job.priority,
              plannerWeight: j.weight,
              deadline: j.job.deadline,
              eta: atMinutes(time),
              etaMinutes: time,
              serviceMinutes: j.service,
              latenessMinutes: late,
              inProgress: j.locked,
              addedWhileThere:
                  j.whileThere &&
                  visits[i].jobs.any((o) => o.tier < j.tier && !o.whileThere),
              movedFromTechnicianId: movedFrom,
            ),
          );
          time += j.service;
          service += j.service;
        }
        stops.add(
          PlanStop(
            buildingId: visits[i].buildingId,
            rooms: rooms,
            arrival: atMinutes(arrival),
            arrivalMinutes: arrival,
            departureMinutes: time,
            travelMinutes: walk,
            inBuildingMinutes: travel.inBuildingMinutes(rooms.length),
            serviceMinutes: service,
            kept: visits[i].locked,
          ),
        );
      }
      builtRoutes.add(
        TechnicianRoute(
          technicianId: techs[t].id,
          label: techs[t].label,
          stops: stops,
        ),
      );
      stopWalks.add(walks);
    }

    final explained = [
      for (var t = 0; t < builtRoutes.length; t++)
        TechnicianRoute(
          technicianId: builtRoutes[t].technicianId,
          label: builtRoutes[t].label,
          stops: [
            for (var i = 0; i < builtRoutes[t].stops.length; i++)
              _explainStop(builtRoutes, t, i, previousLabels),
          ],
        ),
    ];

    final travelCost = travelWeight * walkedTotal;
    final objective = ObjectiveBreakdown(
      lateness: lateness,
      earlyArrival: early,
      travelMinutes: walkedTotal,
      travelCost: travelCost,
      stickiness: stickiness,
      roomsPastDeadline: pastDeadline,
      roomsMoved: moved,
    );
    final planned = jobs.length;
    final buildingCount = {for (final j in jobs) j.job.buildingId}.length;
    final inProgress = jobs.where((j) => j.locked).length;
    final finish = explained.fold(
      0.0,
      (latest, route) => math.max(latest, route.finishMinutes),
    );
    final explanations = [
      '${PlainText.count(techs.length, 'technician')}, '
          '${PlainText.count(planned, 'room')} in '
          '${PlainText.count(buildingCount, 'building')}.',
      if (inProgress > 0)
        '${PlainText.count(inProgress, 'room')} in progress '
            '${inProgress == 1 ? 'stays' : 'stay'} first on '
            'the technician\'s run.',
      if (excluded > 0)
        '${PlainText.count(excluded, 'room')} done or blocked '
            'and not planned.',
      ?_duplicateText(duplicates),
      if (planned > 0)
        'The last room is expected to be finished in about '
            '${PlainText.minutes(finish)}.',
      if (pastDeadline > 0)
        '${PlainText.count(pastDeadline, 'room')} expected after '
            'the deadline.',
      if (input.previousPlan != null || moved > 0)
        moved == 0
            ? 'This plan moves no rooms to another technician.'
            : 'This plan moves ${PlainText.count(moved, 'room')} to another '
                  'technician.',
      if (reachedLimit)
        'The improvement search stopped at its limit of '
            '$evaluationLimit checked moves.',
    ];
    return Plan(
      createdAt: input.now,
      routes: explained,
      objective: objective,
      explanations: explanations,
      stats: SolverStats(
        evaluations: evaluations,
        improvingMoves: improvingMoves,
        reachedLimit: reachedLimit,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Explanations.

  static Priority _best(PlanStop stop) =>
      stop.rooms.map((r) => r.priority).reduce((a, b) => a <= b ? a : b);

  double? _earliestDeadline(PlanStop stop) {
    double? earliest;
    for (final room in stop.rooms) {
      final deadline = room.deadline;
      if (room.inProgress || deadline == null) continue;
      final d = minutesFromNow(deadline);
      earliest = earliest == null ? d : math.min(earliest, d);
    }
    return earliest;
  }

  PlanStop _explainStop(
    List<TechnicianRoute> built,
    int t,
    int i,
    Map<String, String> labels,
  ) {
    final route = built[t];
    final stop = route.stops[i];
    final reasons = <String>[];
    final name = nameOf(stop.buildingId);

    if (stop.kept) reasons.add('Kept first: work is in progress here.');

    final counts = <Priority, int>{};
    for (final room in stop.rooms) {
      counts[room.priority] = (counts[room.priority] ?? 0) + 1;
    }
    final levels = counts.keys.toList()..sort();
    reasons.add(
      'Rooms here: ${levels.map((p) => '${counts[p]} ${p.label}').join(', ')}.',
    );

    if (!stop.kept) {
      final walk = PlainText.minutes(stop.travelMinutes);
      final current = techs[t].currentBuildingId;
      if (i == 0 && stop.travelMinutes <= _eps && current == stop.buildingId) {
        reasons.add('Already in this building.');
      } else if (i == 0) {
        reasons.add(
          current == null
              ? 'About $walk walk from the start point.'
              : 'About $walk walk from ${nameOf(current)}.',
        );
      } else {
        reasons.add(
          'About $walk walk from ${nameOf(route.stops[i - 1].buildingId)}.',
        );
      }
      if (!travel.hasLocation(stop.buildingId)) {
        reasons.add(
          'This building has no location set; walks use '
          '${PlainText.minutes(input.options.unknownLocationMinutes)}.',
        );
      }
    }

    final deadline = _deadlineFacts(stop);
    if (deadline != null) reasons.add(deadline);
    final late = [
      for (final room in stop.rooms)
        if (room.latenessMinutes > 0.5)
          '${room.roomNumber} (${PlainText.minutes(room.latenessMinutes)})',
    ];
    if (late.isNotEmpty) {
      reasons.add('Expected after the deadline: ${PlainText.list(late)}.');
    }

    if (i + 1 < route.stops.length) {
      reasons.add(_orderReason(route, t, i));
    }

    final extra = [
      for (final room in stop.rooms)
        if (room.addedWhileThere) room,
    ];
    if (extra.isNotEmpty) {
      final minutes = extra.fold(
        0.0,
        (sum, room) => sum + room.serviceMinutes + perRoom,
      );
      reasons.add(
        'Added while here: ${PlainText.list([for (final r in extra) '${r.roomNumber} (${r.priority.label})'])}, '
        'about ${PlainText.minutes(minutes)} extra.',
      );
    }

    final sharedWith = [
      for (var other = 0; other < built.length; other++)
        if (other != t &&
            built[other].stops.any((s) => s.buildingId == stop.buildingId))
          built[other].label,
    ];
    if (sharedWith.isNotEmpty) {
      reasons.add(
        'Rooms in $name are shared with ${PlainText.list(sharedWith)}.',
      );
    }

    final movedFrom = <String, List<String>>{};
    for (final room in stop.rooms) {
      final from = room.movedFromTechnicianId;
      if (from == null) continue;
      movedFrom
          .putIfAbsent(labels[from] ?? 'another technician', () => [])
          .add(room.roomNumber);
    }
    for (final MapEntry(:key, :value) in movedFrom.entries) {
      reasons.add('Moved from $key: ${PlainText.list(value)}.');
    }

    return PlanStop(
      buildingId: stop.buildingId,
      rooms: stop.rooms,
      arrival: stop.arrival,
      arrivalMinutes: stop.arrivalMinutes,
      departureMinutes: stop.departureMinutes,
      travelMinutes: stop.travelMinutes,
      inBuildingMinutes: stop.inBuildingMinutes,
      serviceMinutes: stop.serviceMinutes,
      kept: stop.kept,
      reasons: reasons,
    );
  }

  String? _deadlineFacts(PlanStop stop) {
    final earliest = _earliestDeadline(stop);
    if (earliest == null) return null;
    final arrival = PlainText.minutes(stop.arrivalMinutes);
    if (earliest <= 0) {
      return 'The earliest deadline here has already passed; '
          'arrival in about $arrival.';
    }
    return 'Earliest deadline here is in ${PlainText.minutes(earliest)}; '
        'arrival in about $arrival.';
  }

  String _orderReason(TechnicianRoute route, int t, int i) {
    final stop = route.stops[i];
    final next = route.stops[i + 1];
    final nextName = nameOf(next.buildingId);
    final mine = _best(stop);
    final theirs = _best(next);
    if (mine < theirs) {
      return 'Comes before $nextName because it has higher-priority rooms '
          '(${mine.label} vs ${theirs.label}).';
    }
    final myDeadline = _earliestDeadline(stop);
    final theirDeadline = _earliestDeadline(next);
    if (mine == theirs &&
        myDeadline != null &&
        (theirDeadline == null || myDeadline < theirDeadline - 0.5)) {
      return 'Comes before $nextName because its earliest deadline '
          'is sooner.';
    }
    final from = i == 0
        ? techs[t].currentBuildingId
        : route.stops[i - 1].buildingId;
    final toThis = stop.kept
        ? 0.0
        : travel.minutesFrom(
            point: techs[t].origin,
            fromBuildingId: from,
            to: stop.buildingId,
          );
    final toNext = stop.kept
        ? travel.minutesBetween(stop.buildingId, next.buildingId)
        : travel.minutesFrom(
            point: techs[t].origin,
            fromBuildingId: from,
            to: next.buildingId,
          );
    if (mine == theirs && toThis < toNext - 0.5) {
      return 'Comes before $nextName because it is a shorter walk '
          '(${PlainText.minutes(toThis)} vs ${PlainText.minutes(toNext)}).';
    }
    if (mine > theirs) {
      return 'Comes before $nextName, which has higher-priority rooms '
          '(${theirs.label}), because this order gives a lower weighted '
          'total for the run.';
    }
    return 'Comes before $nextName because this order gives a lower '
        'weighted total for the run.';
  }
}

extension on Priority {
  bool operator <(Priority other) => compareTo(other) < 0;
  bool operator <=(Priority other) => compareTo(other) <= 0;
  bool operator >(Priority other) => compareTo(other) > 0;
}
