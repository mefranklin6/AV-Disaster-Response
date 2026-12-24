import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'config_service.dart';
import 'source_registry.dart';

/// Today's schedule and the room priorities derived from it.
@immutable
final class ScheduleSnapshot {
  /// Creates a snapshot.
  ScheduleSnapshot({
    required this.at,
    required this.day,
    required List<ScheduleEntry> entries,
    required Map<String, RoomPriority> priorities,
    required Map<String, SourceHealth> health,
    required this.scheduleAvailable,
    this.scheduleAsOf,
    this.usingSavedSchedule = false,
    List<MatchReviewItem> reviewItems = const [],
    List<RoomProposal> proposals = const [],
  }) : entries = List.unmodifiable(entries),
       priorities = Map.unmodifiable(priorities),
       health = Map.unmodifiable(health),
       reviewItems = List.unmodifiable(reviewItems),
       proposals = List.unmodifiable(proposals);

  /// When the priorities were computed.
  final DateTime at;

  /// Local midnight of the day the schedule is for.
  final DateTime day;

  /// Today's bookings, matched to rooms where possible, including bookings
  /// that started the day before and run past midnight. No person fields.
  final List<ScheduleEntry> entries;

  /// Each configured room's priority at [at], keyed by room ID.
  final Map<String, RoomPriority> priorities;

  /// Health of each schedule source.
  final Map<String, SourceHealth> health;

  /// Whether some schedule source was read; without one, rooms with no
  /// bookings count as Unknown rather than "nothing left today".
  final bool scheduleAvailable;

  /// When the oldest schedule in use was last read: the earliest last
  /// successful read among the schedule sources that have one, kept across
  /// restarts. `null` when no source has been read.
  final DateTime? scheduleAsOf;

  /// Whether some bookings come from a source whose latest read failed or
  /// has not finished, such as Astra while it is down: rooms keep the
  /// priorities of the last good schedule, as of [scheduleAsOf].
  final bool usingSavedSchedule;

  /// Schedule locations that matched no room, or weakly.
  final List<MatchReviewItem> reviewItems;

  /// Rooms the schedule names that the configuration lacks.
  final List<RoomProposal> proposals;
}

/// Loads today's bookings from the schedule sources, matches their
/// locations to rooms and keeps the room priorities current.
///
/// It performs the following:
/// 1. On [start], loads today's entries saved earlier, and the saved
///    bookings of the day before that run past midnight, then reads every
///    enabled schedule source, and again every
///    `PollingSettings.intervalFor(kind)`.
/// 2. Once a day per source, after its first good read of the day, reads
///    the day before as well, keeping only bookings that run past midnight
///    (sources read a day by start date, so an overnight booking is
///    otherwise missed). After a rollover the day before was already read,
///    so no extra read is made.
/// 3. Matches locations with `CampusMatcher.matchSchedule`.
/// 4. Recomputes `PriorityEngine` results on the next minute boundary and
///    at the earliest `RoomPriority.nextChangeAt`, whichever comes first.
/// 5. At local midnight rolls over to the new day: reloads the entries and
///    reads the sources again.
///
/// A source that fails keeps the entries it supplied earlier today, which
/// are also saved, so after a restart with the source down the rooms keep
/// their priorities. Each source's health, with its last good read, is
/// saved too, so the schedule's age survives a restart
/// ([ScheduleSnapshot.scheduleAsOf]).
final class ScheduleService {
  /// Creates the service. Call [start] to begin.
  ScheduleService({
    required this._store,
    required this._registry,
    required this._config,
    Clock? clock,
  }) : _clock = clock ?? const Clock();

  final LocalStore _store;
  final SourceRegistry _registry;
  final ConfigService _config;
  final Clock _clock;

  final Map<String, _ScheduleRunner> _runners = {};
  final Map<String, List<ScheduleEntry>> _bySource = {};
  // Bookings of the day before that run past this day's midnight.
  final Map<String, List<ScheduleEntry>> _overnight = {};
  final Map<String, SourceHealth> _savedHealth = {};
  final StreamController<ScheduleSnapshot> _out =
      StreamController<ScheduleSnapshot>.broadcast();
  StreamSubscription<AppConfig>? _configSub;
  Timer? _tick;
  late DateTime _day;
  ScheduleSnapshot? _latest;
  bool _started = false;
  bool _disposed = false;

  /// Every recomputation.
  Stream<ScheduleSnapshot> get snapshots => _out.stream;

  /// The latest snapshot, or `null` before [start].
  ScheduleSnapshot? get latest => _latest;

  /// The priority of [roomId] now: from the latest snapshot, or computed on
  /// the spot for a room added since.
  RoomPriority priorityFor(String roomId) {
    final known = _latest?.priorities[roomId];
    if (known != null) return known;
    final config = _config.current;
    final room =
        config.roomById(roomId) ??
        Room(id: roomId, buildingId: '', number: roomId);
    return PriorityEngine(config.settings.priority).evaluateRoom(
      room,
      _latest?.entries ?? const [],
      now: _clock.now(),
      scheduleAvailable: _latest?.scheduleAvailable ?? false,
    );
  }

  /// Loads saved entries and starts reading the sources.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _day = _midnight(_clock.now());
    await _loadStoredDay();
    _savedHealth.addAll(await _store.loadSourceHealth());
    _configSub = _config.changes.listen((_) => unawaited(reconfigure()));
    _syncRunners();
    _recompute();
    await refresh();
  }

  /// Reads every schedule source now.
  Future<void> refresh() =>
      Future.wait([for (final r in _runners.values) _fetch(r)]);

  /// Applies a changed configuration.
  Future<void> reconfigure() async {
    if (!_started || _disposed) return;
    final added = _syncRunners();
    _bySource.removeWhere((id, _) => !_runners.containsKey(id));
    _overnight.removeWhere((id, _) => !_runners.containsKey(id));
    _recompute();
    await Future.wait([for (final r in added) _fetch(r)]);
  }

  static DateTime _midnight(DateTime t) => DateTime(t.year, t.month, t.day);

  // Local midnight of the day before [day] (a calendar day, not 24 hours).
  static DateTime _dayBefore(DateTime day) =>
      DateTime(day.year, day.month, day.day - 1);

  // The bookings in [entries] still running after [day]'s midnight.
  static List<ScheduleEntry> _runningPast(
    DateTime day,
    Iterable<ScheduleEntry> entries,
  ) => [
    for (final e in entries)
      if (e.end.isAfter(day)) e,
  ];

  Future<void> _loadStoredDay() async {
    _bySource.clear();
    _overnight.clear();
    for (final entry in await _store.loadScheduleEntries(_day)) {
      (_bySource[entry.sourceId] ??= []).add(entry);
    }
    final before = await _store.loadScheduleEntries(_dayBefore(_day));
    for (final entry in _runningPast(_day, before)) {
      (_overnight[entry.sourceId] ??= []).add(entry);
    }
  }

  List<_ScheduleRunner> _syncRunners() {
    final wanted = {
      for (final c in _config.current.sources)
        if (c.enabled && c.kind.providesSchedule) c.id: c,
    };
    for (final id in _runners.keys.toList()) {
      if (wanted[id] != _runners[id]!.config) {
        unawaited(_runners.remove(id)!.close());
      }
    }
    final added = <_ScheduleRunner>[];
    for (final config in wanted.values) {
      if (_runners.containsKey(config.id)) continue;
      final source = _registry.createScheduleSource(config);
      if (source == null) continue;
      final saved = _savedHealth[config.id];
      final runner = _ScheduleRunner(config, source);
      if (saved != null) {
        // The last good read survives a restart; the source has not been
        // read yet in this session.
        runner.health = SourceHealth(
          sourceId: config.id,
          status: SourceStatus.neverRun,
          lastAttempt: saved.lastAttempt,
          lastSuccess: saved.lastSuccess,
        );
      }
      _runners[config.id] = runner;
      added.add(runner);
    }
    return added;
  }

  Future<void> _fetch(_ScheduleRunner r) {
    final running = r.inFlight;
    if (running != null) return running;
    r.timer?.cancel();
    final day = _day;
    final done = () async {
      final now = _clock.now();
      try {
        final entries = await r.source.entriesFor(day);
        if (r.closed || day != _day) return;
        _bySource[r.config.id] = entries;
        await _store.replaceScheduleEntries(day, r.config.id, entries);
        r.health = SourceHealth(
          sourceId: r.config.id,
          status: SourceStatus.ok,
          lastAttempt: now,
          lastSuccess: now,
        );
        await _readDayBefore(r, day);
        r.lastDayRead = day;
      } on SourceException catch (e) {
        r.health = e.toHealth(
          r.config.id,
          attemptedAt: now,
          lastSuccess: r.health.lastSuccess,
        );
      } on Object {
        r.health = SourceHealth(
          sourceId: r.config.id,
          status: SourceStatus.unreachable,
          lastAttempt: now,
          lastSuccess: r.health.lastSuccess,
          message: 'The schedule could not be read.',
        );
      }
      if (!_disposed) {
        await _saveHealth(r);
        _recompute();
      }
    }();
    r.inFlight = done.whenComplete(() {
      r.inFlight = null;
      if (_disposed || r.closed) return;
      // A read that started before midnight was dropped; read the new day
      // at once instead of a full interval later.
      final missedRollover = day != _day;
      r.timer = Timer(
        missedRollover
            ? Duration.zero
            : _config.current.settings.polling.intervalFor(r.config.kind),
        () => unawaited(_fetch(r)),
      );
    });
    return r.inFlight!;
  }

  /// Reads the day before [day] once, for bookings that run past
  /// midnight. Skipped when this runner read that day itself (the rollover
  /// loaded its saved entries). A failure keeps the saved ones and is
  /// tried again on the next read; it does not change the source's health,
  /// which is about today's schedule.
  Future<void> _readDayBefore(_ScheduleRunner r, DateTime day) async {
    if (r.overnightReadFor == day) return;
    final before = _dayBefore(day);
    if (r.lastDayRead == before) {
      r.overnightReadFor = day;
      return;
    }
    final List<ScheduleEntry> entries;
    try {
      entries = await r.source.entriesFor(before);
    } on Object {
      return;
    }
    if (r.closed || day != _day) return;
    _overnight[r.config.id] = _runningPast(day, entries);
    r.overnightReadFor = day;
    try {
      await _store.replaceScheduleEntries(before, r.config.id, entries);
    } on Object {
      // Saving only helps the next restart; today's read stands.
    }
  }

  Future<void> _saveHealth(_ScheduleRunner r) async {
    if (r.closed || _savedHealth[r.config.id] == r.health) return;
    _savedHealth[r.config.id] = r.health;
    try {
      await _store.saveSourceHealth(r.health);
    } on Object {
      // The age shown after a restart is a convenience; a failed write
      // must not stop the schedule.
    }
  }

  void _recompute() {
    if (_disposed) return;
    final now = _clock.now();
    if (_midnight(now) != _day) {
      unawaited(
        _rollover().catchError((Object e, StackTrace st) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: e,
              stack: st,
              library: 'schedule service',
              context: ErrorDescription('while moving to a new day'),
            ),
          );
        }),
      );
      return;
    }
    final config = _config.current;
    // An overnight booking may be in both days' reads (a calendar that
    // lists every booking overlapping the day); keep it once.
    final seen = <String>{};
    final raw = [
      for (final list in [..._bySource.values, ..._overnight.values])
        for (final e in list)
          if (seen.add(_entryKey(e))) e,
    ];
    final report = CampusMatcher.fromConfig(config).matchSchedule(raw);
    final available = _runners.values.any(
      (r) =>
          r.health.status.isUsable ||
          (_bySource[r.config.id]?.isNotEmpty ?? false),
    );
    final saved = _runners.values.any(
      (r) =>
          !r.health.status.isUsable &&
          ((_bySource[r.config.id]?.isNotEmpty ?? false) ||
              (_overnight[r.config.id]?.isNotEmpty ?? false)),
    );
    DateTime? asOf;
    for (final r in _runners.values) {
      final last = r.health.lastSuccess;
      if (last != null && (asOf == null || last.isBefore(asOf))) asOf = last;
    }
    final priorities = PriorityEngine(config.settings.priority).evaluate(
      rooms: config.rooms,
      scheduleEntries: report.entries,
      now: now,
      scheduleAvailable: available,
    );
    final snapshot = ScheduleSnapshot(
      at: now,
      day: _day,
      entries: report.entries,
      priorities: priorities,
      health: {for (final r in _runners.values) r.config.id: r.health},
      scheduleAvailable: available,
      scheduleAsOf: asOf,
      usingSavedSchedule: saved,
      reviewItems: report.reviewItems,
      proposals: report.proposals,
    );
    _latest = snapshot;
    if (!_out.isClosed) _out.add(snapshot);
    _armTick(now, priorities.values);
  }

  static String _entryKey(ScheduleEntry e) => [
    e.sourceId,
    e.locationText,
    e.start.microsecondsSinceEpoch,
    e.end.microsecondsSinceEpoch,
    e.eventType ?? '',
  ].join('\u0000');

  void _armTick(DateTime now, Iterable<RoomPriority> priorities) {
    _tick?.cancel();
    var next = DateTime(now.year, now.month, now.day, now.hour, now.minute + 1);
    final midnight = DateTime(now.year, now.month, now.day + 1);
    if (midnight.isBefore(next)) next = midnight;
    for (final p in priorities) {
      final change = p.nextChangeAt;
      if (change != null && change.isAfter(now) && change.isBefore(next)) {
        next = change;
      }
    }
    _tick = Timer(next.difference(now), _recompute);
  }

  Future<void> _rollover() async {
    _day = _midnight(_clock.now());
    await _loadStoredDay();
    for (final r in _runners.values) {
      r.health = r.health.copyWith(status: SourceStatus.neverRun);
    }
    _recompute();
    await refresh();
  }

  /// Stops every timer and closes the sources.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _tick?.cancel();
    unawaited(_configSub?.cancel());
    for (final r in _runners.values) {
      await r.close();
    }
    _runners.clear();
    await _out.close();
  }
}

final class _ScheduleRunner {
  _ScheduleRunner(this.config, this.source)
    : health = SourceHealth.neverRun(config.id);

  final SourceConfig config;
  final ScheduleSource source;
  SourceHealth health;
  Future<void>? inFlight;
  Timer? timer;
  bool closed = false;

  /// The last day this runner read successfully.
  DateTime? lastDayRead;

  /// The day whose overnight bookings (from the day before) are loaded.
  DateTime? overnightReadFor;

  Future<void> close() async {
    closed = true;
    timer?.cancel();
    try {
      await source.close();
    } on Object {
      // Best effort.
    }
  }
}
