/// How a [SimClock] moves.
enum SimClockMode {
  /// Simulated time follows the wall clock from [SimClock.start], plus any
  /// manual advances.
  real,

  /// Simulated time moves only when [SimClock.advance] is called. Use this in
  /// tests.
  manual,
}

/// The simulation's clock.
///
/// Times are local wall-clock [DateTime]s, like the times printed on a class
/// schedule.
final class SimClock {
  /// A clock that stands still at [start] until [advance] is called.
  SimClock.manual(this.start)
    : mode = SimClockMode.manual,
      _wall = DateTime.now {
    _wallAtReset = _wall();
  }

  /// A clock that starts at [start] and runs in real time.
  ///
  /// [wallClock] is the source of real time; tests can inject their own.
  SimClock.real(this.start, {DateTime Function()? wallClock})
    : mode = SimClockMode.real,
      _wall = wallClock ?? DateTime.now {
    _wallAtReset = _wall();
  }

  /// A clock of [mode] starting at [start].
  factory SimClock(SimClockMode mode, DateTime start) => switch (mode) {
    SimClockMode.real => SimClock.real(start),
    SimClockMode.manual => SimClock.manual(start),
  };

  /// Whether time runs by itself.
  final SimClockMode mode;

  /// Simulated time at creation and after [reset].
  final DateTime start;

  final DateTime Function() _wall;
  late DateTime _wallAtReset;
  Duration _manualOffset = Duration.zero;

  /// Current simulated time.
  DateTime now() {
    final running = mode == SimClockMode.real
        ? _wall().difference(_wallAtReset)
        : Duration.zero;
    return start.add(running + _manualOffset);
  }

  /// Moves simulated time forward by [by]. Works in both modes.
  void advance(Duration by) {
    if (by.isNegative) {
      throw ArgumentError.value(by, 'by', 'must not be negative');
    }
    _manualOffset += by;
  }

  /// Puts simulated time back to [start].
  void reset() {
    _manualOffset = Duration.zero;
    _wallAtReset = _wall();
  }
}
