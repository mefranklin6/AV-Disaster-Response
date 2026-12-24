import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:flutter/foundation.dart';

import '../services/schedule_service.dart';

/// Today's bookings and the room priorities they give, for the rooms
/// screen, the map and the dispatch board.
///
/// Schedule entries carry room, time and course facts only; no person
/// names reach this state.
class ScheduleState extends ChangeNotifier {
  /// Creates the state. Call [start] once the service has started.
  ScheduleState({required this._schedule});

  final ScheduleService _schedule;
  StreamSubscription<ScheduleSnapshot>? _sub;
  ScheduleSnapshot? _latest;
  ScheduleSnapshot? _pending;
  bool _paused = false;
  bool _refreshing = false;
  bool _disposed = false;

  /// Starts following the service.
  void start() {
    _latest = _schedule.latest;
    _sub ??= _schedule.snapshots.listen((s) {
      if (_paused) {
        _pending = s;
        return;
      }
      _latest = s;
      _notify();
    });
    _notify();
  }

  /// Whether what this state shows is frozen. `AppServices` keeps it in
  /// step with the status bar's "Pause updates" (WCAG 2.2.2), so the room
  /// priorities on screen do not change while the commander reads them.
  /// The service keeps computing; the newest result shows on resume.
  bool get updatesPaused => _paused;

  set updatesPaused(bool value) {
    if (value == _paused) return;
    _paused = value;
    if (!value) {
      final pending = _pending;
      _pending = null;
      if (pending != null) _latest = pending;
    }
    _notify();
  }

  /// The latest computation, or `null` before the first one.
  ScheduleSnapshot? get snapshot => _latest;

  /// Local midnight of the schedule's day.
  DateTime? get day => _latest?.day;

  /// When the priorities were computed.
  DateTime? get computedAt => _latest?.at;

  /// Today's bookings.
  List<ScheduleEntry> get entries => _latest?.entries ?? const [];

  /// Bookings matched to [roomId], in start order.
  List<ScheduleEntry> entriesFor(String roomId) => [
    for (final e in entries)
      if (e.roomId == roomId) e,
  ]..sort((a, b) => a.start.compareTo(b.start));

  /// Each configured room's priority, keyed by room ID.
  Map<String, RoomPriority> get priorities => _latest?.priorities ?? const {};

  /// The priority of [roomId] as shown; Unknown when no schedule was
  /// read. Rooms added since the last computation are computed on the spot.
  RoomPriority priorityFor(String roomId) =>
      _latest?.priorities[roomId] ?? _schedule.priorityFor(roomId);

  /// Whether a schedule source was read. Without one, rooms with no
  /// bookings are Unknown rather than "nothing left today".
  bool get scheduleAvailable => _latest?.scheduleAvailable ?? false;

  /// When the oldest schedule in use was last read, kept across restarts;
  /// `null` before any read. Show it with [usingSavedSchedule].
  DateTime? get scheduleAsOf => _latest?.scheduleAsOf;

  /// Whether some priorities come from a saved schedule because its source
  /// is not answering (or has not answered yet since the app started).
  bool get usingSavedSchedule => _latest?.usingSavedSchedule ?? false;

  /// Health of each schedule source.
  Map<String, SourceHealth> get health => _latest?.health ?? const {};

  /// Whether a manual refresh is running.
  bool get refreshing => _refreshing;

  /// Reads every schedule source now.
  Future<void> refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    _notify();
    try {
      await _schedule.refresh();
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
