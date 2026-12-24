import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'change_feed.dart';
import 'config_service.dart';
import 'source_registry.dart';

/// Everything the monitor knows after one update, for the status board.
@immutable
final class MonitorSnapshot {
  /// Creates a snapshot.
  MonitorSnapshot({
    required this.at,
    required List<Device> devices,
    required Map<String, FusedStatus> statuses,
    required Map<String, SourceHealth> health,
    List<DedupeReviewItem> dedupeReview = const [],
    List<MatchReviewItem> matchReview = const [],
    List<RoomProposal> proposals = const [],
    this.detection,
    List<DeviceTransition> transitions = const [],
    this.monitoringPaused = false,
    this.lastUpdated,
    Set<String> polling = const {},
  }) : devices = List.unmodifiable(devices),
       statuses = Map.unmodifiable(statuses),
       health = Map.unmodifiable(health),
       dedupeReview = List.unmodifiable(dedupeReview),
       matchReview = List.unmodifiable(matchReview),
       proposals = List.unmodifiable(proposals),
       transitions = List.unmodifiable(transitions),
       polling = Set.unmodifiable(polling);

  /// When the snapshot was made.
  final DateTime at;

  /// Canonical devices, retired ones included.
  final List<Device> devices;

  /// Fused status of each non-retired device.
  final Map<String, FusedStatus> statuses;

  /// Health of each enabled device source, keyed by source ID.
  final Map<String, SourceHealth> health;

  /// Possible duplicates and MAC conflicts from de-duplication.
  final List<DedupeReviewItem> dedupeReview;

  /// Unmatched, low-confidence and conflicting room matches.
  final List<MatchReviewItem> matchReview;

  /// Rooms that devices name but the configuration lacks.
  final List<RoomProposal> proposals;

  /// The detection result of this update, when detection ran.
  final DetectionResult? detection;

  /// The device state changes in this update.
  final List<DeviceTransition> transitions;

  /// Whether polling is paused from the tray or the status board.
  final bool monitoringPaused;

  /// When a source last returned data, or `null` before any did.
  final DateTime? lastUpdated;

  /// Sources with a poll in flight.
  final Set<String> polling;

  /// Counts by state overall, per building and per source.
  FusionSummary get summary =>
      FusionSummary.of(devices: devices, statuses: statuses);
}

/// A source started or stopped failing, for a desktop notification.
@immutable
final class SourceAlert {
  /// Creates an alert.
  const SourceAlert({
    required this.sourceId,
    required this.label,
    required this.failing,
    required this.status,
  });

  /// The source.
  final String sourceId;

  /// The source's label.
  final String label;

  /// Whether the source is failing (true) or recovered (false).
  final bool failing;

  /// The source's status.
  final SourceStatus status;
}

/// Polls every enabled device source and turns the results into fused
/// device states, review items and detection results.
///
/// ## Polling
///
/// 1. Each source is polled on its own timer, at
///    `PollingSettings.intervalFor(kind)`, or the incident interval while
///    [incidentMode] is on. The next poll is scheduled only when the
///    previous one has finished, so polls of one source never overlap; a
///    poll still running after [pollTimeout] marks the source unreachable,
///    but the next poll still waits for it to end.
/// 2. After a failure the interval doubles per consecutive failure, up to
///    the larger of the interval and five minutes.
/// 3. Sources that push (`DeviceSource.watch`, AV-System-Metrics) are
///    subscribed to after their first good poll. Pushed changes update the
///    display at once; the timer keeps polling as a full resync.
/// 4. A source that fails keeps its last identities, so its devices stay
///    on the board, and its readings turn Unknown, never Offline.
///
/// ## Pipeline
///
/// After each update: `DeviceMerger` (de-duplication, with the
/// commander's links and splits) → room assignments from the review queue
/// → `CampusMatcher` → `StatusFuser`. The results are saved to the
/// [LocalStore] and sent on [snapshots]. Every [freshnessInterval] the
/// statuses are fused again, so data from a hung source goes stale on
/// time.
///
/// ## Detection cadence
///
/// `IncidentDetector` runs on its own timer, once every
/// [detectionInterval], over the latest data from every source, and not
/// after each source's poll. Sources poll at different rates (and
/// AV-System-Metrics pushes), so counting source polls would let a fast
/// source confirm a rule within seconds. On a fixed cadence the debounce
/// `DetectionSettings.confirmPolls` means real time: a rule must hold for
/// `confirmPolls` evaluations, one [detectionInterval] apart. Detection
/// waits for the first finished poll after [start], so it never judges
/// only the data saved by an earlier session, and it does not run while
/// monitoring is paused.
///
/// ## Devices already offline
///
/// Every fused map, not only the ones detection evaluates, goes to
/// `IncidentDetector.observe`, so the detector's offline tracker knows
/// which devices were seen online before they went offline. Devices that
/// have been offline since the tracker first knew them are left out of the
/// building rules, and never count as newly offline, so starting the app
/// does not suggest an incident from devices that were already down.
///
/// After a restart the tracker is seeded from the saved statuses, but only
/// when the saved data is no older than the new-offline window
/// (`DetectionSettings.newOfflineWindowMinutes`): then a device that was
/// online a few minutes ago and is offline now counts as newly offline.
/// After a longer gap nothing is known about when devices changed, so
/// every device found offline counts as already offline. The tracker's own
/// records are not saved, so a device offline at the last shutdown counts
/// as already offline even if it was seen failing before.
///
/// ## Pause
///
/// [pauseMonitoring] stops polling (the tray's Pause monitoring). The WCAG
/// 2.2.2 "Pause updates" control is different: it freezes what the status
/// board shows while polling, detection and notifications carry on (see
/// `StatusState.updatesPaused`).
final class MonitorService {
  /// Creates the service. Call [start] to begin polling.
  MonitorService({
    required this._store,
    required this._registry,
    required this._config,
    this._changes,
    Clock? clock,
    this._merger = const DeviceMerger(),
    this._fuser = const StatusFuser(),
    IncidentDetector? detector,
    this.pollTimeout = const Duration(minutes: 5),
    this.freshnessInterval = const Duration(seconds: 30),
    this.maxBackoff = const Duration(minutes: 5),
    this.failuresBeforeAlert = 2,
    this.detectionInterval = const Duration(minutes: 1),
  }) : _clock = clock ?? const Clock(),
       detector = detector ?? IncidentDetector();

  final LocalStore _store;
  final SourceRegistry _registry;
  final ConfigService _config;
  final ChangeFeed? _changes;
  final Clock _clock;
  final DeviceMerger _merger;
  final StatusFuser _fuser;

  /// The detector; its state (debounce, offline tracker) lives as long as
  /// the service.
  final IncidentDetector detector;

  /// How long a poll may run before the source counts as unreachable.
  final Duration pollTimeout;

  /// How often statuses are fused again so stale data turns Unknown.
  final Duration freshnessInterval;

  /// The longest wait between polls after failures (unless the source's
  /// own interval is longer).
  final Duration maxBackoff;

  /// Consecutive failures before a [SourceAlert] is sent.
  final int failuresBeforeAlert;

  /// How often incident detection runs (see "Detection cadence").
  final Duration detectionInterval;

  /// Tells detection whether an incident is open; set by the incident
  /// service.
  bool Function() isIncidentOpen = _never;
  static bool _never() => false;

  final Map<String, _Runner> _runners = {};
  Map<String, Device> _devices = {};
  // The devices as last saved. Flags and names are changed in [_devices]
  // before the pipeline runs, so saving compares with this, not with it.
  Map<String, Device> _savedDevices = {};
  Map<String, FusedStatus> _statuses = {};
  final Map<String, Observation> _storedObservations = {};
  final Map<String, SourceHealth> _persistedHealth = {};
  ReviewDecisions _decisions = ReviewDecisions.empty;
  final StreamController<MonitorSnapshot> _snapshots =
      StreamController<MonitorSnapshot>.broadcast();
  final StreamController<SourceAlert> _alerts =
      StreamController<SourceAlert>.broadcast();
  StreamSubscription<AppConfig>? _configSub;
  Timer? _freshnessTimer;
  Timer? _detectionTimer;
  bool _polledSinceStart = false;
  Future<void> _pipeline = Future.value();
  MonitorSnapshot? _latest;
  bool _incidentMode = false;
  bool _paused = false;
  bool _started = false;
  bool _disposed = false;
  DateTime? _lastUpdated;

  /// Every update, newest last.
  Stream<MonitorSnapshot> get snapshots => _snapshots.stream;

  /// Source failures and recoveries.
  Stream<SourceAlert> get alerts => _alerts.stream;

  /// The latest snapshot, or `null` before [start].
  MonitorSnapshot? get latest => _latest;

  /// Whether polling is paused.
  bool get monitoringPaused => _paused;

  /// Whether the shorter incident intervals are in use.
  bool get incidentMode => _incidentMode;

  /// The commander's review decisions in use.
  ReviewDecisions get decisions => _decisions;

  /// The live device sources, keyed by source ID (for enrichment).
  Map<String, DeviceSource> get sources => {
    for (final r in _runners.values) r.config.id: r.source,
  };

  /// Every identity currently known, across sources.
  List<DeviceIdentity> get identities => [
    for (final r in _runners.values) ...r.allIdentities,
  ];

  /// Loads the last known state from the store and starts polling every
  /// enabled device source.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _devices = {for (final d in await _store.loadDevices()) d.id: d};
    _savedDevices = Map.of(_devices);
    _statuses = await _store.loadStatuses();
    for (final o in await _store.loadObservations()) {
      _storedObservations[o.key] = o;
    }
    _persistedHealth.addAll(await _store.loadSourceHealth());
    _decisions = await _store.loadDecisions();
    _seedTracker();
    _configSub = _config.changes.listen((_) => unawaited(reconfigure()));
    _syncRunners();
    _publish(
      MonitorSnapshot(
        at: _clock.now(),
        devices: _devices.values.toList(),
        statuses: _statuses,
        health: _health(),
        monitoringPaused: _paused,
        polling: _polling(),
      ),
    );
    _freshnessTimer = Timer.periodic(
      freshnessInterval,
      (_) => _enqueue(detect: false),
    );
    _detectionTimer = Timer.periodic(detectionInterval, (_) => _detectTick());
    if (!_paused) {
      for (final r in _runners.values) {
        unawaited(_poll(r));
      }
    }
  }

  /// Applies a changed configuration: starts new sources, stops removed or
  /// disabled ones, and rebuilds changed ones.
  Future<void> reconfigure() async {
    if (!_started || _disposed) return;
    final added = _syncRunners();
    if (!_paused) {
      for (final r in added) {
        unawaited(_poll(r));
      }
    }
    _enqueue(detect: false);
  }

  /// Switches between normal and incident polling intervals.
  set incidentMode(bool value) {
    if (value == _incidentMode) return;
    _incidentMode = value;
    for (final r in _runners.values) {
      _reschedule(r);
    }
  }

  /// Stops polling until [resumeMonitoring]. Polls already running finish
  /// and are applied.
  void pauseMonitoring() {
    if (_paused) return;
    _paused = true;
    for (final r in _runners.values) {
      r.timer?.cancel();
      r.timer = null;
      unawaited(r.stopWatch());
    }
    _enqueue(detect: false);
  }

  /// Resumes polling: every source is polled now.
  void resumeMonitoring() {
    if (!_paused) return;
    _paused = false;
    for (final r in _runners.values) {
      unawaited(_poll(r));
    }
  }

  /// Polls [sourceId], or every source, now. Returns when the polls end.
  /// A poll already running is awaited rather than repeated.
  Future<void> pollNow([String? sourceId]) => Future.wait([
    for (final r in _runners.values)
      if (sourceId == null || r.config.id == sourceId) _poll(r),
  ]);

  /// Adds identities found by an enrichment lookup (NetDisco) for
  /// [sourceId], merged by identity key with what that source polled.
  void addEnrichment(String sourceId, Iterable<DeviceIdentity> found) {
    final r = _runners[sourceId];
    if (r == null) return;
    for (final identity in found) {
      r.enrichment[identity.key] = identity;
    }
    _enqueue(detect: false);
  }

  /// Saves new review decisions and re-runs the pipeline with them.
  Future<void> setDecisions(ReviewDecisions decisions) async {
    _decisions = decisions;
    await _store.saveDecisions(decisions);
    await _enqueue(detect: false);
  }

  /// Sets the retired or critical flag on a device. The merger carries the
  /// flags forward across re-merges.
  Future<void> setDeviceFlags(
    String deviceId, {
    bool? retired,
    bool? critical,
  }) => _editDevice(
    deviceId,
    (device) => device.copyWith(retired: retired, critical: critical),
  );

  /// Renames a device; the merger keeps a name the commander changed.
  Future<void> renameDevice(String deviceId, String displayName) {
    final name = displayName.trim();
    if (name.isEmpty) return Future.value();
    return _editDevice(
      deviceId,
      (device) => device.copyWith(displayName: name),
    );
  }

  /// Applies [change] to a device between pipeline runs, then runs the
  /// pipeline. Queued like a run, so an update already running (which
  /// replaces the device map when it ends) cannot undo the change.
  Future<void> _editDevice(
    String deviceId,
    Device Function(Device) change,
  ) async {
    var changed = false;
    final edit = _pipeline.then((_) {
      final device = _devices[deviceId];
      if (_disposed || device == null) return;
      _devices[deviceId] = change(device);
      changed = true;
    });
    // The queue itself must never fail, or later runs would be skipped.
    _pipeline = edit.then((_) {}, onError: (Object _) {});
    await edit;
    if (changed) await _enqueue(detect: false);
  }

  /// Seeds the detector's offline tracker with the saved statuses when
  /// they are recent (see "Devices already offline").
  void _seedTracker() {
    if (_statuses.isEmpty) return;
    final now = _clock.now();
    DateTime? last;
    void consider(DateTime? t) {
      if (t != null && !t.isAfter(now) && (last == null || t.isAfter(last!))) {
        last = t;
      }
    }

    // Device sources only: the store also keeps the schedule sources'
    // health, which says nothing about when devices were last seen.
    final deviceSources = {
      for (final c in _config.current.sources)
        if (c.kind.providesDevices) c.id,
    };
    for (final h in _persistedHealth.values) {
      if (!deviceSources.contains(h.sourceId)) continue;
      consider(h.lastAttempt);
      consider(h.lastSuccess);
    }
    for (final s in _statuses.values) {
      consider(s.since);
    }
    final savedAt = last;
    if (savedAt == null) return;
    final window = Duration(
      minutes: _config.current.settings.detection.newOfflineWindowMinutes,
    );
    if (now.difference(savedAt) > window) return;
    detector.observe(_statuses, savedAt);
  }

  /// One detection round: skipped before the first finished poll and
  /// while monitoring is paused.
  void _detectTick() {
    if (_disposed || _paused || !_polledSinceStart) return;
    _enqueue(detect: true);
  }

  // ---------------------------------------------------------------- runners

  List<_Runner> _syncRunners() {
    final wanted = {
      for (final c in _config.current.sources)
        if (c.enabled && c.kind.providesDevices) c.id: c,
    };
    for (final id in _runners.keys.toList()) {
      final runner = _runners[id]!;
      if (wanted[id] != runner.config) {
        _runners.remove(id);
        unawaited(runner.close());
      }
    }
    final added = <_Runner>[];
    for (final config in wanted.values) {
      if (_runners.containsKey(config.id)) continue;
      final source = _registry.createDeviceSource(config);
      if (source == null) continue;
      final runner = _Runner(
        config,
        source,
        _persistedHealth[config.id] ?? SourceHealth.neverRun(config.id),
      );
      // Seed with the last known identities and readings, so a source that
      // is down at start keeps its devices on the board (as Unknown).
      for (final device in _devices.values) {
        for (final identity in device.identities) {
          if (identity.sourceId == config.id) {
            runner.identities[identity.key] = identity;
          }
        }
      }
      for (final o in _storedObservations.values) {
        if (o.sourceId == config.id) runner.observations[o.key] = o;
      }
      _runners[config.id] = runner;
      added.add(runner);
    }
    return added;
  }

  Duration _interval(_Runner r) => _config.current.settings.polling.intervalFor(
    r.config.kind,
    incident: _incidentMode,
  );

  Duration _delayAfter(_Runner r) {
    final interval = _interval(r);
    if (r.failures == 0) return interval;
    final factor = 1 << (r.failures - 1).clamp(0, 16);
    final cap = interval > maxBackoff ? interval : maxBackoff;
    final backoff = interval * factor;
    return backoff > cap ? cap : backoff;
  }

  void _schedule(_Runner r) {
    r.timer?.cancel();
    r.timer = null;
    if (_paused || _disposed || !identical(_runners[r.config.id], r)) return;
    r.timer = Timer(_delayAfter(r), () => unawaited(_poll(r)));
  }

  void _reschedule(_Runner r) {
    if (r.inFlight != null || _paused || r.timer == null) return;
    final last = r.lastStart;
    final due = last == null ? _clock.now() : last.add(_delayAfter(r));
    final wait = due.difference(_clock.now());
    r.timer?.cancel();
    r.timer = Timer(
      wait.isNegative ? Duration.zero : wait,
      () => unawaited(_poll(r)),
    );
  }

  Future<void> _poll(_Runner r) {
    final running = r.inFlight;
    if (running != null) return running;
    if (_disposed) return Future.value();
    r.timer?.cancel();
    r.timer = null;
    r.lastStart = _clock.now();
    final done = _runPoll(r).whenComplete(() {
      r.inFlight = null;
      _polledSinceStart = true;
      _schedule(r);
    });
    r.inFlight = done;
    _enqueue(detect: false, quiet: true);
    return done;
  }

  Future<void> _runPoll(_Runner r) async {
    final Future<SourceSnapshot> raw;
    try {
      // An adapter that throws before returning its future still counts as
      // a failed poll, never as an error that escapes the timer.
      raw = r.source.poll();
    } on Object catch (e) {
      _failed(r, e);
      if (!_disposed) await _enqueue(detect: false);
      return;
    }
    try {
      final snapshot = await raw.timeout(pollTimeout);
      _applyPoll(r, snapshot);
    } on TimeoutException {
      _failed(
        r,
        SourceUnreachableException(
          'The source did not answer within ${pollTimeout.inMinutes} '
          'minutes.',
          sourceId: r.config.id,
        ),
      );
      await _enqueue(detect: false);
      // The next poll waits for this one, so polls never overlap.
      try {
        _applyPoll(r, await raw);
      } on Object catch (e) {
        _failed(r, e);
      }
    } on Object catch (e) {
      _failed(r, e);
    }
    if (!_disposed) await _enqueue(detect: false);
  }

  void _applyPoll(_Runner r, SourceSnapshot snapshot) {
    if (r.closed) return;
    r.identities
      ..clear()
      ..addEntries(snapshot.identities.map((i) => MapEntry(i.key, i)));
    final keys = r.identities.keys.toSet()..addAll(r.enrichment.keys);
    r.observations.removeWhere((key, _) => !keys.contains(key));
    for (final o in snapshot.observations) {
      r.observations[o.key] = o;
      r.dirtyObservations[o.key] = o;
    }
    _succeeded(r, snapshot);
    if (!_paused && r.watch == null) _startWatch(r);
  }

  void _applyPush(_Runner r, SourceSnapshot snapshot) {
    if (r.closed) return;
    for (final i in snapshot.identities) {
      r.identities[i.key] = i;
    }
    for (final o in snapshot.observations) {
      r.observations[o.key] = o;
      r.dirtyObservations[o.key] = o;
    }
    _succeeded(r, snapshot);
  }

  void _succeeded(_Runner r, SourceSnapshot snapshot) {
    final h = snapshot.health;
    final now = _clock.now();
    r.health = h.status.isUsable
        ? h.copyWith(
            lastAttempt: h.lastAttempt ?? now,
            lastSuccess: h.lastSuccess ?? snapshot.fetchedAt,
          )
        : h.copyWith(lastAttempt: h.lastAttempt ?? now);
    if (h.status.isUsable) {
      _lastUpdated = now;
      if (r.alerted) {
        r.alerted = false;
        _alert(r, failing: false);
      }
      r.failures = 0;
    } else {
      _countFailure(r);
    }
  }

  void _failed(_Runner r, Object error) {
    if (r.closed) return;
    final now = _clock.now();
    r.health = switch (error) {
      SourceException() => error.toHealth(
        r.config.id,
        attemptedAt: now,
        lastSuccess: r.health.lastSuccess,
      ),
      // Anything else is a bug in an adapter; its text could hold anything,
      // so it is not shown.
      _ => SourceHealth(
        sourceId: r.config.id,
        status: SourceStatus.unreachable,
        lastAttempt: now,
        lastSuccess: r.health.lastSuccess,
        message: 'The source failed with an unexpected error.',
      ),
    };
    _countFailure(r);
  }

  void _countFailure(_Runner r) {
    r.failures++;
    if (!r.alerted && r.failures >= failuresBeforeAlert) {
      r.alerted = true;
      _alert(r, failing: true);
    }
  }

  void _alert(_Runner r, {required bool failing}) {
    if (_alerts.isClosed) return;
    _alerts.add(
      SourceAlert(
        sourceId: r.config.id,
        label: r.config.label,
        failing: failing,
        status: r.health.status,
      ),
    );
  }

  void _startWatch(_Runner r) {
    final Stream<SourceSnapshot>? stream;
    try {
      stream = r.source.watch();
    } on Object {
      return;
    }
    if (stream == null) return;
    r.watch = stream.listen(
      (snapshot) {
        _applyPush(r, snapshot);
        _enqueue(detect: false);
      },
      onError: (Object error) {
        _failed(r, error);
        _enqueue(detect: false);
      },
      onDone: () => r.watch = null,
      cancelOnError: false,
    );
  }

  // --------------------------------------------------------------- pipeline

  Map<String, SourceHealth> _health() => {
    for (final r in _runners.values) r.config.id: r.health,
  };

  Set<String> _polling() => {
    for (final r in _runners.values)
      if (r.inFlight != null) r.config.id,
  };

  /// Runs the pipeline after everything queued before it. [quiet] only
  /// republishes the latest snapshot with the polling flags.
  ///
  /// The returned future never fails: a pipeline error is a bug, reported
  /// through [FlutterError.reportError] (which fails a test), and the next
  /// update tries again.
  Future<void> _enqueue({required bool detect, bool quiet = false}) {
    return _pipeline = _pipeline.then((_) async {
      if (_disposed) return;
      try {
        if (quiet) {
          final latest = _latest;
          if (latest != null) _publish(_copy(latest));
          return;
        }
        await _recompute(detect: detect);
      } on Object catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'monitor service',
            context: ErrorDescription('while updating device states'),
          ),
        );
      }
    });
  }

  MonitorSnapshot _copy(MonitorSnapshot s) => MonitorSnapshot(
    at: s.at,
    devices: s.devices,
    statuses: s.statuses,
    health: _health(),
    dedupeReview: s.dedupeReview,
    matchReview: s.matchReview,
    proposals: s.proposals,
    monitoringPaused: _paused,
    lastUpdated: _lastUpdated,
    polling: _polling(),
  );

  Future<void> _recompute({required bool detect}) async {
    final now = _clock.now();
    final config = _config.current;
    final identities = [for (final r in _runners.values) ...r.allIdentities];
    final merged = _merger.merge(
      identities,
      previous: _devices.values,
      links: _decisions.links,
      splits: _decisions.splits,
      now: now,
    );
    final placed = [
      for (final device in merged.devices) _applyRoomDecision(device),
    ];
    final report = CampusMatcher.fromConfig(config).matchDevices(placed);
    final devices = report.devices;
    final health = _health();
    final observations = [
      for (final r in _runners.values) ...r.observations.values,
    ];
    final statuses = _fuser.fuse(
      devices: devices,
      observations: observations,
      sourceHealth: health,
      previous: _statuses,
      now: now,
      polling: config.settings.polling,
      incident: _incidentMode,
    );
    final transitions = TransitionLog.diff(_statuses, statuses);

    DetectionResult? detection;
    if (!detect) {
      // Detection records the map itself; between rounds the tracker still
      // needs it to know which devices were online before.
      detector.observe(statuses, now);
    } else {
      detector.settings = config.settings.detection;
      detection = detector.evaluate(
        DetectionInput(
          devices: devices,
          statuses: statuses,
          buildings: config.buildings,
          rooms: config.rooms,
          sources: config.sources,
          sourceHealth: health.values,
        ),
        now: now,
        incidentOpen: isIncidentOpen(),
      );
    }

    await _persist(devices, statuses, health);
    _devices = {for (final d in devices) d.id: d};
    _statuses = statuses;

    var offline = 0;
    var online = 0;
    for (final t in transitions) {
      if (t.from == null) continue;
      if (t.to == DeviceState.offline) offline++;
      if (t.to == DeviceState.online && t.from != DeviceState.online) online++;
    }
    if (offline + online > 0) {
      _changes?.addDeviceChanges(wentOffline: offline, cameOnline: online);
    }

    _publish(
      MonitorSnapshot(
        at: now,
        devices: devices,
        statuses: statuses,
        health: health,
        dedupeReview: merged.reviewItems,
        matchReview: report.reviewItems,
        proposals: report.proposals,
        detection: detection,
        transitions: transitions,
        monitoringPaused: _paused,
        lastUpdated: _lastUpdated,
        polling: _polling(),
      ),
    );
  }

  /// The review queue's room decisions are the only source of manual
  /// assignments: a device whose decision was removed goes back to
  /// automatic matching, even though the merger carries the flag forward.
  Device _applyRoomDecision(Device device) {
    final decision = _decisions.roomFor(device);
    if (decision == null) {
      return device.manualRoomAssignment
          ? device.copyWith(
              manualRoomAssignment: false,
              clearRoomId: true,
              clearBuildingId: true,
            )
          : device;
    }
    return device.copyWith(
      roomId: decision.roomId,
      clearRoomId: decision.roomId == null,
      buildingId: decision.buildingId,
      manualRoomAssignment: true,
    );
  }

  Future<void> _persist(
    List<Device> devices,
    Map<String, FusedStatus> statuses,
    Map<String, SourceHealth> health,
  ) async {
    final ids = {for (final d in devices) d.id};
    await _store.saveDevices(
      upsert: [
        for (final d in devices)
          if (_savedDevices[d.id] != d) d,
      ],
      delete: [
        for (final id in _savedDevices.keys)
          if (!ids.contains(id)) id,
      ],
    );
    _savedDevices = {for (final d in devices) d.id: d};
    await _store.saveStatuses(
      upsert: [
        for (final s in statuses.values)
          if (_statuses[s.deviceId] != s) s,
      ],
      delete: [
        for (final id in _statuses.keys)
          if (!statuses.containsKey(id)) id,
      ],
    );
    final dirty = [
      for (final r in _runners.values) ...r.dirtyObservations.values,
    ];
    for (final r in _runners.values) {
      r.dirtyObservations.clear();
    }
    if (dirty.isNotEmpty) {
      await _store.saveObservations(dirty);
      // A runner rebuilt after a settings change seeds from these, so they
      // must be the latest readings, not the ones loaded at start.
      for (final o in dirty) {
        _storedObservations[o.key] = o;
      }
    }
    for (final h in health.values) {
      if (_persistedHealth[h.sourceId] != h) {
        await _store.saveSourceHealth(h);
        _persistedHealth[h.sourceId] = h;
      }
    }
  }

  void _publish(MonitorSnapshot snapshot) {
    _latest = snapshot;
    if (!_snapshots.isClosed) _snapshots.add(snapshot);
  }

  /// Stops polling and closes every source.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _freshnessTimer?.cancel();
    _detectionTimer?.cancel();
    unawaited(_configSub?.cancel());
    final runners = _runners.values.toList();
    _runners.clear();
    for (final r in runners) {
      await r.close();
    }
    await _pipeline;
    await _snapshots.close();
    await _alerts.close();
  }
}

final class _Runner {
  _Runner(this.config, this.source, this.health);

  final SourceConfig config;
  final DeviceSource source;
  SourceHealth health;
  final Map<String, DeviceIdentity> identities = {};
  final Map<String, DeviceIdentity> enrichment = {};
  final Map<String, Observation> observations = {};
  final Map<String, Observation> dirtyObservations = {};
  Timer? timer;
  Future<void>? inFlight;
  DateTime? lastStart;
  int failures = 0;
  bool alerted = false;
  bool closed = false;
  StreamSubscription<SourceSnapshot>? watch;

  Iterable<DeviceIdentity> get allIdentities sync* {
    yield* identities.values;
    for (final e in enrichment.values) {
      if (!identities.containsKey(e.key)) {
        yield e;
      } else {
        // The lookup carries a cross-reference the poll lacks; keep both
        // facts in one identity.
        final polled = identities[e.key]!;
        yield polled.copyWith(extra: {...polled.extra, ...e.extra});
      }
    }
  }

  Future<void> stopWatch() async {
    final sub = watch;
    watch = null;
    await sub?.cancel();
  }

  Future<void> close() async {
    closed = true;
    timer?.cancel();
    await stopWatch();
    try {
      await source.close();
    } on Object {
      // Closing is best effort.
    }
  }
}
