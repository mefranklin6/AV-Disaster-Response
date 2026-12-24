import 'dart:async';
import 'dart:math';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'change_feed.dart';
import 'config_service.dart';
import 'monitor_service.dart';
import 'schedule_service.dart';

/// A message template filled from the current incident.
@immutable
final class MessageDraft {
  /// Creates a draft.
  const MessageDraft({
    required this.template,
    required this.message,
    this.issues = const [],
  });

  /// The template used.
  final MessageTemplate template;

  /// The filled message, ready to copy.
  final RenderedMessage message;

  /// Problems in the template (unknown placeholders and the like).
  final List<MessageTemplateIssue> issues;
}

/// [kind] in plain words, as the Incident screen offers it ("Data
/// source", "Not sure"), for timeline text.
String incidentKindLabel(IncidentKind kind) => switch (kind) {
  IncidentKind.power => 'Power',
  IncidentKind.network => 'Network',
  IncidentKind.firmware => 'Firmware',
  IncidentKind.dataSource => 'Data source',
  IncidentKind.other => 'Other',
  IncidentKind.unspecified => 'Not sure',
};

/// The formats of the after-action export.
enum AfterActionFormat {
  /// The full report in Markdown.
  markdown,

  /// One row per room and its outcome.
  roomWorkCsv,

  /// One row per timeline entry.
  timelineCsv,
}

/// Everything the incident screen shows, as one immutable value.
@immutable
final class IncidentSnapshot {
  /// Creates a snapshot.
  IncidentSnapshot({
    this.current,
    this.suggestion,
    this.plans,
    Map<String, String> runSheets = const {},
    this.recovery,
    List<Incident> history = const [],
  }) : runSheets = Map.unmodifiable(runSheets),
       history = List.unmodifiable(history);

  /// The open incident, or `null`.
  final Incident? current;

  /// A detection result offering a new incident, waiting for the
  /// commander to confirm or dismiss.
  final DetectionResult? suggestion;

  /// The current incident's plan and the plan before it.
  final IncidentPlans? plans;

  /// Each technician's run sheet text, keyed by technician ID.
  final Map<String, String> runSheets;

  /// How recovery looks, with a suggested state change.
  final RecoveryReport? recovery;

  /// Every stored incident, newest first.
  final List<Incident> history;
}

/// Opens incidents and runs them: life cycle with timeline, technicians,
/// room work, dispatch plans, run sheets, message drafts and the
/// after-action export.
///
/// Detection never opens an incident by itself. A suggestion waits in
/// [IncidentSnapshot.suggestion] until the commander confirms it
/// ([confirmSuggestion]) or dismisses it.
///
/// Planning builds one job per affected room that still needs a visit: a
/// room with an affected device that is not back (offline or unknown), or
/// room work in progress. Priority, deadline and weight come from the
/// [ScheduleService]; service minutes are the longest
/// `TravelSettings.serviceMinutesFor` among the room's devices that are
/// not back, because one visit deals with every device in the room. The
/// previous plan is passed to the planner so it limits churn.
final class IncidentService {
  /// Creates the service. Call [start] to load stored incidents and listen
  /// to the monitor.
  IncidentService({
    required this._store,
    required this._config,
    required this._monitor,
    required this._schedule,
    this._changes,
    Clock? clock,
    this._planner = const DispatchPlanner(),
    String Function()? newId,
  }) : _clock = clock ?? const Clock(),
       _newId = newId ?? _randomId;

  final LocalStore _store;
  final ConfigService _config;
  final MonitorService _monitor;
  final ScheduleService _schedule;
  final ChangeFeed? _changes;
  final Clock _clock;
  final DispatchPlanner _planner;
  final String Function() _newId;

  final StreamController<IncidentSnapshot> _out =
      StreamController<IncidentSnapshot>.broadcast();
  final StreamController<DetectionResult> _suggestions =
      StreamController<DetectionResult>.broadcast();
  StreamSubscription<MonitorSnapshot>? _monitorSub;
  Incident? _current;
  DetectionResult? _suggestion;
  IncidentPlans? _plans;
  RecoveryReport? _recovery;
  List<Incident> _history = const [];
  IncidentSnapshot _latest = IncidentSnapshot();
  Future<void> _queue = Future.value();

  static String _randomId() {
    final r = Random.secure();
    final suffix = List.generate(
      6,
      (_) => r.nextInt(36).toRadixString(36),
    ).join();
    return 'inc-${DateTime.now().toUtc().millisecondsSinceEpoch}-$suffix';
  }

  /// Every change.
  Stream<IncidentSnapshot> get snapshots => _out.stream;

  /// New suggestions only, for desktop notifications.
  Stream<DetectionResult> get suggestions => _suggestions.stream;

  /// The latest state.
  IncidentSnapshot get latest => _latest;

  /// The open incident, or `null`.
  Incident? get current => _current;

  /// Loads stored incidents and the open one's plans, and starts listening
  /// to monitor updates.
  Future<void> start() async {
    _history = await _store.loadIncidents();
    _current = _history.where((i) => i.isOpen).firstOrNull;
    if (_current case final open?) _plans = await _store.loadPlans(open.id);
    _monitor.isIncidentOpen = () => _current != null;
    _monitor.incidentMode =
        _current != null && _current!.state != IncidentState.suspected;
    _monitorSub = _monitor.snapshots.listen(
      (s) => unawaited(
        _serial(() => _onMonitor(s)).catchError((Object e, StackTrace st) {
          // A failed save here is retried with the next update; report it
          // rather than lose it in the zone.
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: e,
              stack: st,
              library: 'incident service',
              context: ErrorDescription('while following monitor updates'),
            ),
          );
        }),
      ),
    );
    _publish();
  }

  Future<T> _serial<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _onMonitor(MonitorSnapshot snapshot) async {
    final detection = snapshot.detection;
    final now = _clock.now();
    var current = _current;
    if (detection != null) {
      if (current == null && detection.isNewIncidentSuggested) {
        _suggestion = detection;
        _changes?.addIncidentSuggested();
        if (!_suggestions.isClosed) _suggestions.add(detection);
      } else if (current != null) {
        final absorbed = IncidentActions.absorbDetection(
          current,
          detection,
          now: now,
        );
        if (!identical(absorbed, current)) {
          current = absorbed;
          await _save(current);
        }
      }
    }
    if (current != null) {
      _recovery = RecoveryMonitor(
        settings: _config.current.settings.detection,
      ).assess(current, snapshot.statuses, now: now, devices: snapshot.devices);
    }
    _publish();
  }

  /// Opens the suggested incident: Suspected from the detection, then
  /// Active as confirmed by the commander. Returns `null` when there is no
  /// suggestion or an incident is already open.
  Future<Incident?> confirmSuggestion() => _serial(() async {
    final suggestion = _suggestion;
    if (suggestion == null || _current != null) return null;
    final now = _clock.now();
    var incident = IncidentActions.suspect(
      id: _newId(),
      now: now,
      result: suggestion,
    );
    incident = IncidentActions.moveTo(
      incident,
      IncidentState.active,
      now: now,
      detail: 'Confirmed by the commander.',
    );
    incident = incident.copyWith(technicians: _config.current.technicians);
    _suggestion = null;
    await _opened(incident);
    return incident;
  });

  /// Drops the current suggestion. Detection does not offer the same rule
  /// again until its condition has cleared.
  void dismissSuggestion() {
    _suggestion = null;
    _publish();
  }

  /// Declares an incident by hand, covering every device offline now.
  /// Returns the open incident if there already is one.
  Future<Incident> declare({IncidentKind kind = IncidentKind.unspecified}) =>
      _serial(() async {
        final open = _current;
        if (open != null) return open;
        final snapshot = _monitor.latest;
        final offline = snapshot == null
            ? <String>{}
            : IncidentActions.currentOfflineDeviceIds(
                snapshot.devices,
                snapshot.statuses,
              );
        final incident = IncidentActions.declare(
          id: _newId(),
          now: _clock.now(),
          offlineDeviceIds: offline,
          patternHints: snapshot?.detection?.hints ?? const [],
          kind: kind,
        ).copyWith(technicians: _config.current.technicians);
        _suggestion = null;
        await _opened(incident);
        return incident;
      });

  Future<void> _opened(Incident incident) async {
    _plans = null;
    _recovery = null;
    await _save(incident);
    _monitor.incidentMode = true;
    _changes?.addIncidentOpened();
  }

  /// Moves the open incident to [next], with an optional factual [detail]
  /// for the timeline. Closing ends incident polling.
  Future<void> moveTo(IncidentState next, {String? detail}) =>
      _serial(() async {
        final current = _require();
        final moved = IncidentActions.moveTo(
          current,
          next,
          now: _clock.now(),
          detail: detail,
        );
        await _save(moved);
        if (!moved.isOpen) _monitor.incidentMode = false;
      });

  /// Sets what kind of incident it is, with a timeline entry in plain
  /// words ("Kind set to Data source.").
  Future<void> setKind(IncidentKind kind) => _serial(() async {
    final current = _require();
    if (current.kind == kind) return;
    await _save(
      current
          .copyWith(kind: kind)
          .withTimelineEntry(
            TimelineEntry(
              at: _clock.now(),
              kind: TimelineKind.note,
              text: 'Kind set to ${incidentKindLabel(kind)}.',
            ),
          ),
    );
  });

  /// Adds a factual note to the timeline. Do not enter people's names.
  Future<void> addNote(String text) => _serial(() async {
    final trimmed = PlainText.clean(text, singleLine: true);
    if (trimmed.isEmpty) return;
    await _save(
      _require().withTimelineEntry(
        TimelineEntry(at: _clock.now(), kind: TimelineKind.note, text: trimmed),
      ),
    );
  });

  /// Makes the incident's technicians [count] people labelled `Tech 1` to
  /// `Tech N`, keeping the first [count] existing entries and their
  /// positions. New technicians start at the campus default shop.
  Future<void> setTechnicianCount(int count) => _serial(() async {
    final current = _require();
    final n = max(0, count);
    final shop = _config.current.campus?.defaultShop;
    // Nothing to change: no save and no timeline entry. (Typing a count
    // and pressing Enter commits it twice, on submit and on focus loss.)
    if (n == current.technicians.length) return;
    final kept = current.technicians.take(n).toList();
    final used = {for (final t in kept) t.id};
    var next = 1;
    while (kept.length < n) {
      while (used.contains('tech-$next')) {
        next++;
      }
      kept.add(
        Technician(
          id: 'tech-$next',
          label: 'Tech $next',
          start: shop == null ? null : TechnicianStart.place(shop.id),
        ),
      );
      used.add('tech-$next');
    }
    await _save(
      current
          .copyWith(technicians: kept)
          .withTimelineEntry(
            TimelineEntry(
              at: _clock.now(),
              kind: TimelineKind.technician,
              text: 'Technicians on duty: ${kept.length}.',
            ),
          ),
    );
  });

  /// Adds or replaces [technician] on the incident.
  Future<void> upsertTechnician(Technician technician) => _serial(() async {
    final current = _require();
    final isNew = !current.technicians.any((t) => t.id == technician.id);
    var updated = current.withTechnician(technician);
    if (isNew) {
      updated = updated.withTimelineEntry(
        TimelineEntry(
          at: _clock.now(),
          kind: TimelineKind.technician,
          text: 'Technician ${technician.label} joined.',
        ),
      );
    }
    await _save(updated);
  });

  /// Removes a technician. Their unfinished rooms go back to pending.
  Future<void> removeTechnician(String technicianId) => _serial(() async {
    final current = _require();
    final tech = current.technicians.where((t) => t.id == technicianId);
    if (tech.isEmpty) return;
    final now = _clock.now();
    var updated = current.withoutTechnician(technicianId);
    for (final work in current.roomWork.values) {
      if (work.technicianId == technicianId &&
          (work.state == RoomWorkState.assigned ||
              work.state == RoomWorkState.inProgress)) {
        updated = updated.withRoomWork(
          RoomWork(
            roomId: work.roomId,
            state: RoomWorkState.pending,
            updatedAt: now,
          ),
        );
      }
    }
    await _save(
      updated.withTimelineEntry(
        TimelineEntry(
          at: now,
          kind: TimelineKind.technician,
          text: 'Technician ${tech.first.label} left.',
        ),
      ),
    );
  });

  /// Records the commander's update for one room. Marking a room done or in
  /// progress moves its technician to the room's building, so the next
  /// plan starts there.
  Future<void> updateRoom(
    String roomId,
    RoomWorkState state, {
    String? technicianId,
    String? note,
  }) => _serial(() async {
    final current = _require();
    final now = _clock.now();
    final config = _config.current;
    final previous = current.roomWork[roomId];
    final techId = technicianId ?? previous?.technicianId;
    // A room already in progress keeps its start, so editing the note does
    // not reset the minutes left.
    final startedAt = state != RoomWorkState.inProgress
        ? null
        : previous?.state == RoomWorkState.inProgress
        ? previous!.startedAt ?? previous.updatedAt
        : now;
    var updated = current.withRoomWork(
      RoomWork(
        roomId: roomId,
        state: state,
        technicianId: techId,
        updatedAt: now,
        note: note == null ? null : PlainText.clean(note, singleLine: true),
        startedAt: startedAt,
      ),
    );
    final room = config.roomById(roomId);
    if (techId != null &&
        room != null &&
        (state == RoomWorkState.done || state == RoomWorkState.inProgress)) {
      final tech = current.technicians.where((t) => t.id == techId);
      if (tech.isNotEmpty) {
        updated = updated.withTechnician(
          tech.first.movedTo(room.buildingId, now),
        );
      }
    }
    final label = _roomLabel(config, roomId);
    updated = updated.withTimelineEntry(
      TimelineEntry(
        at: now,
        kind: TimelineKind.roomUpdate,
        text: '$label: ${_workLabel(state)}.',
      ),
    );
    await _save(updated);
  });

  /// Makes a new plan for the open incident from the rooms that still need
  /// a visit, replacing the current plan (kept as the previous one).
  Future<Plan> replan() => _serial(() async {
    final current = _require();
    final config = _config.current;
    final now = _clock.now();
    final input = PlanInput(
      now: now,
      technicians: _planTechnicians(current, config),
      jobs: buildJobs(current),
      buildings: config.buildings,
      previousPlan: _plans?.current,
      dispatch: config.settings.dispatch,
      travel: config.settings.travel,
    );
    final plan = _planner.plan(input);
    await _store.savePlan(current.id, plan);
    _plans = IncidentPlans(current: plan, previous: _plans?.current);
    var updated = current;
    for (final MapEntry(key: roomId, value: techId)
        in plan.assignments.entries) {
      final work = updated.roomWork[roomId];
      if (work == null ||
          work.state == RoomWorkState.pending ||
          (work.state == RoomWorkState.assigned &&
              work.technicianId != techId)) {
        updated = updated.withRoomWork(
          RoomWork(
            roomId: roomId,
            state: RoomWorkState.assigned,
            technicianId: techId,
            updatedAt: now,
          ),
        );
      }
    }
    // A room the new plan gives to nobody is no longer anyone's to visit:
    // leaving it "assigned" would show it on a technician's list that the
    // run sheets no longer carry.
    for (final job in plan.unassigned) {
      final work = updated.roomWork[job.roomId];
      if (work != null && work.state == RoomWorkState.assigned) {
        updated = updated.withRoomWork(
          RoomWork(
            roomId: job.roomId,
            state: RoomWorkState.pending,
            updatedAt: now,
          ),
        );
      }
    }
    final rooms = plan.routes.fold(0, (n, r) => n + r.rooms.length);
    updated = updated.withTimelineEntry(
      TimelineEntry(
        at: now,
        kind: TimelineKind.plan,
        text:
            'Plan made: ${PlainText.count(rooms, 'room')} across '
            '${PlainText.count(plan.routes.length, 'technician')}'
            '${plan.unassigned.isEmpty ? '' : ', ${plan.unassigned.length} not assigned'}.',
      ),
    );
    await _save(updated);
    return plan;
  });

  /// The planner jobs for [incident]: see the class notes.
  List<Job> buildJobs(Incident incident) {
    final config = _config.current;
    final snapshot = _monitor.latest;
    final devices = {for (final d in snapshot?.devices ?? <Device>[]) d.id: d};
    final statuses = snapshot?.statuses ?? const <String, FusedStatus>{};
    final travel = config.settings.travel;
    final priority = config.settings.priority;

    final minutesByRoom = <String, double>{};
    for (final id in incident.affectedDeviceIds) {
      final device = devices[id];
      final roomId = device?.roomId;
      if (device == null || roomId == null || device.retired) continue;
      final state = statuses[id]?.state ?? DeviceState.unknown;
      if (state == DeviceState.online || state == DeviceState.degraded) {
        continue;
      }
      final minutes = travel.serviceMinutesFor(device.deviceType);
      minutesByRoom[roomId] = max(minutesByRoom[roomId] ?? 0, minutes);
    }
    for (final work in incident.roomWork.values) {
      if (work.state == RoomWorkState.inProgress) {
        minutesByRoom.putIfAbsent(
          work.roomId,
          () => travel.fallbackServiceMinutes,
        );
      }
    }

    final jobs = <Job>[];
    for (final MapEntry(key: roomId, value: minutes) in minutesByRoom.entries) {
      final room = config.roomById(roomId);
      if (room == null) continue;
      final rp = _schedule.priorityFor(roomId);
      final work = incident.roomWork[roomId];
      jobs.add(
        Job(
          roomId: roomId,
          buildingId: room.buildingId,
          roomNumber: room.roomNumber,
          priority: rp.effectivePriority,
          plannerWeight: rp.plannerWeight > 0
              ? rp.plannerWeight
              : priority.weightFor(rp.effectivePriority) * room.weight,
          deadline: rp.deadline,
          serviceMinutes: minutes,
          state: work?.state ?? RoomWorkState.pending,
          technicianId: work?.technicianId,
          // The planner counts only the minutes left in a room under way.
          startedAt: work?.state == RoomWorkState.inProgress
              ? work!.startedAt ?? work.updatedAt
              : null,
        ),
      );
    }
    jobs.sort((a, b) => a.roomId.compareTo(b.roomId));
    return jobs;
  }

  List<PlanTechnician> _planTechnicians(Incident incident, AppConfig config) {
    final campus = config.campus;
    final fallback =
        campus?.defaultShop?.point ?? campus?.center ?? const GeoPoint(0, 0);
    return [
      for (final t in incident.technicians)
        if (t.available)
          PlanTechnician.fromTechnician(
            t,
            (campus == null ? null : t.origin(campus, config.buildingById)) ??
                fallback,
          ),
    ];
  }

  /// Run sheet text for every technician in the current plan.
  Map<String, String> runSheets() {
    final plans = _plans;
    final incident = _current;
    if (plans == null || incident == null) return const {};
    final sheet = RunSheet(
      buildings: _config.current.buildings,
      roomFacts: _roomFacts(incident),
    );
    return {
      for (final route in plans.current.routes)
        route.technicianId: sheet.route(
          route,
          plannedAt: plans.current.createdAt,
        ),
    };
  }

  /// The whole plan as one text, for pasting into a group chat.
  String? planText() {
    final plans = _plans;
    final incident = _current;
    if (plans == null || incident == null) return null;
    return RunSheet(
      buildings: _config.current.buildings,
      roomFacts: _roomFacts(incident),
    ).plan(plans.current);
  }

  Map<String, RoomFacts> _roomFacts(Incident incident) {
    final snapshot = _monitor.latest;
    final devices = snapshot?.devices ?? const <Device>[];
    final statuses = snapshot?.statuses ?? const <String, FusedStatus>{};
    final byRoom = <String, List<Device>>{};
    for (final d in devices) {
      final roomId = d.roomId;
      if (roomId != null && !d.retired) (byRoom[roomId] ??= []).add(d);
    }
    final facts = <String, RoomFacts>{};
    final rooms = {
      ...incident.roomWork.keys,
      for (final id in incident.affectedDeviceIds)
        ?devices.where((d) => d.id == id).firstOrNull?.roomId,
    };
    for (final roomId in rooms) {
      final inRoom = byRoom[roomId] ?? const <Device>[];
      final down = [
        for (final d in inRoom)
          if (statuses[d.id]?.state == DeviceState.offline) d,
      ];
      final types = {for (final d in down) d.deviceType ?? 'Device'}.toList()
        ..sort();
      final rp = _schedule.priorityFor(roomId);
      final current = rp.currentEntry;
      facts[roomId] = RoomFacts(
        offline: down.isEmpty
            ? null
            : '${types.join(', ')} offline (${down.length} of '
                  '${inRoom.length} devices)',
        inSessionUntil: current?.end,
        nextClassStart: rp.nextEntry?.start,
      );
    }
    return facts;
  }

  /// The impact summary of the open incident (or of [incident]).
  ImpactSummary impact([Incident? incident]) {
    final target = incident ?? _require();
    final config = _config.current;
    final snapshot = _monitor.latest;
    final devices = snapshot?.devices ?? const <Device>[];
    final statuses = snapshot?.statuses ?? const <String, FusedStatus>{};
    final summary = FusionSummary.of(devices: devices, statuses: statuses);
    final buildings = [
      for (final b in config.buildings)
        BuildingImpactInput(
          buildingId: b.id,
          name: b.name,
          offlineDevices: summary.byBuilding[b.id]?.offline ?? 0,
          totalDevices: summary.byBuilding[b.id]?.total ?? 0,
        ),
    ];
    final needVisit = {
      for (final job in buildJobs(target))
        if (job.state != RoomWorkState.done) job.roomId,
    };
    final affectedRoomIds = {
      for (final id in target.affectedDeviceIds)
        ?devices.where((d) => d.id == id).firstOrNull?.roomId,
      ...target.roomWork.keys,
    };
    ImpactRoomInput input(String roomId) {
      final room = config.roomById(roomId);
      return ImpactRoomInput(
        roomId: roomId,
        buildingId: room?.buildingId ?? '',
        label: room?.label ?? roomId,
        priority: _schedule.priorityFor(roomId).effectivePriority,
      );
    }

    return ImpactSummary.build(
      state: target.state,
      kind: target.kind,
      openedAt: target.openedAt,
      asOf: _clock.now(),
      buildings: buildings,
      affectedRooms: [
        for (final id in needVisit)
          if (config.roomById(id) != null) input(id),
      ],
      restoredRooms: [
        for (final id in affectedRoomIds)
          if (!needVisit.contains(id) && config.roomById(id) != null) input(id),
      ],
      technicianCount: target.technicians.where((t) => t.available).length,
    );
  }

  /// Every saved template filled from the open incident's impact.
  Future<List<MessageDraft>> drafts() async {
    final templates = await _store.loadTemplates() ?? MessageTemplate.defaults;
    final summary = impact();
    return [
      for (final t in templates)
        MessageDraft(
          template: t,
          message: t.render(summary),
          issues: t.validate(),
        ),
    ];
  }

  /// Records in the timeline that the commander copied a message.
  Future<void> noteMessageCopied(MessageTemplate template) => _serial(() async {
    await _save(
      _require().withTimelineEntry(
        TimelineEntry(
          at: _clock.now(),
          kind: TimelineKind.message,
          text:
              'Message "${PlainText.clean(template.name, singleLine: true)}" '
              'copied for sending.',
        ),
      ),
    );
  });

  /// Deletes the stored incident with [incidentId] and its plans, and
  /// removes it from the history.
  ///
  /// Throws a [StateError] with a plain message when the incident is still
  /// open: close it first.
  Future<void> deleteIncident(String incidentId) => _serial(() async {
    if (_current?.id == incidentId ||
        _history.any((i) => i.id == incidentId && i.isOpen)) {
      throw StateError('Close the incident before deleting it.');
    }
    await _store.deleteIncident(incidentId);
    _history = [
      for (final i in _history)
        if (i.id != incidentId) i,
    ];
    _publish();
  });

  /// Reads the history again from the store, such as after the retention
  /// prune removed old incidents.
  Future<void> reloadHistory() => _serial(() async {
    _history = await _store.loadIncidents();
    _publish();
  });

  /// The after-action report of [incidentId] in [format]. Technician
  /// labels are replaced by numbers unless [includeTechnicianLabels].
  Future<String> exportAfterAction(
    String incidentId, {
    AfterActionFormat format = AfterActionFormat.markdown,
    bool includeTechnicianLabels = false,
  }) async {
    final incident =
        (_current?.id == incidentId ? _current : null) ??
        (await _store.loadIncidents()).firstWhere(
          (i) => i.id == incidentId,
          orElse: () => throw ArgumentError.value(incidentId, 'incidentId'),
        );
    final config = _config.current;
    final report = AfterActionReport(
      incident,
      rooms: config.rooms,
      buildings: config.buildings,
      otherTechnicians: config.technicians,
      includeTechnicianLabels: includeTechnicianLabels,
      now: _clock.now(),
    );
    return switch (format) {
      AfterActionFormat.markdown => report.toMarkdown(),
      AfterActionFormat.roomWorkCsv => report.roomWorkCsv(),
      AfterActionFormat.timelineCsv => report.timelineCsv(),
    };
  }

  Incident _require() {
    final current = _current;
    if (current == null) throw StateError('No incident is open.');
    return current;
  }

  Future<void> _save(Incident incident) async {
    await _store.saveIncident(incident);
    _current = incident.isOpen ? incident : null;
    if (!incident.isOpen) {
      _plans = null;
      _recovery = null;
    }
    _history = [
      incident,
      for (final i in _history)
        if (i.id != incident.id) i,
    ]..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    _publish();
  }

  void _publish() {
    _latest = IncidentSnapshot(
      current: _current,
      suggestion: _suggestion,
      plans: _plans,
      runSheets: runSheets(),
      recovery: _recovery,
      history: _history,
    );
    if (!_out.isClosed) _out.add(_latest);
  }

  static String _roomLabel(AppConfig config, String roomId) {
    final room = config.roomById(roomId);
    if (room == null) return roomId;
    final building = config.buildingById(room.buildingId);
    final code = building?.acronym ?? building?.name ?? room.buildingId;
    return '$code ${room.label}';
  }

  static String _workLabel(RoomWorkState state) => switch (state) {
    RoomWorkState.pending => 'pending',
    RoomWorkState.assigned => 'assigned',
    RoomWorkState.inProgress => 'in progress',
    RoomWorkState.done => 'done',
    RoomWorkState.blocked => 'blocked',
  };

  /// Stops listening.
  Future<void> dispose() async {
    unawaited(_monitorSub?.cancel());
    await _queue;
    await _out.close();
    await _suggestions.close();
  }
}
