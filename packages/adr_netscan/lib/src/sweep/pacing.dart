import 'dart:async';

import 'package:clock/clock.dart';

/// Waits for a duration; injectable so tests can use a fake clock.
typedef Sleeper = Future<void> Function(Duration duration);

/// The default [Sleeper], backed by a real timer.
Future<void> realSleep(Duration duration) =>
    duration <= Duration.zero ? Future.value() : Future.delayed(duration);

/// Spaces events at least [interval] apart, across every caller.
///
/// Each [acquire] reserves the next free slot synchronously, then waits for
/// it, so concurrent callers get distinct slots in call order.
final class RateLimiter {
  /// Creates a limiter allowing [perSecond] events per second. A value of
  /// zero or less, or infinity, means no limit. Throws [ArgumentError] for
  /// NaN.
  RateLimiter.perSecond(
    double perSecond, {
    Clock? clock,
    this._sleep = realSleep,
  }) : interval = _intervalFor(perSecond),
       _clock = clock ?? const Clock();

  static Duration _intervalFor(double perSecond) {
    if (perSecond.isNaN) {
      throw ArgumentError.value(perSecond, 'perSecond', 'Must be a number');
    }
    if (perSecond <= 0 || perSecond.isInfinite) return Duration.zero;
    return Duration(microseconds: (1000000 / perSecond).round());
  }

  /// The least time between two events.
  final Duration interval;

  final Clock _clock;
  final Sleeper _sleep;
  DateTime? _next;

  /// Waits until the next slot is due.
  Future<void> acquire() {
    if (interval == Duration.zero) return Future.value();
    final now = _clock.now();
    final next = _next;
    final slot = next == null || next.isBefore(now) ? now : next;
    _next = slot.add(interval);
    final wait = slot.difference(now);
    return wait > Duration.zero ? _sleep(wait) : Future.value();
  }
}

/// Signals that a long-running operation should stop.
final class CancelToken {
  bool _cancelled = false;
  final Completer<void> _completer = Completer();

  /// Whether [cancel] has been called.
  bool get isCancelled => _cancelled;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;

  /// Asks the operation to stop. Calling it again has no effect.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _completer.complete();
  }
}

/// Runs [task] for each of [items] with at most [concurrency] running at
/// once. Stops starting new tasks once [cancel] is cancelled; tasks already
/// running finish. Errors from [task] propagate after running tasks end.
Future<void> runBounded<T>(
  Iterable<T> items,
  int concurrency,
  Future<void> Function(T item) task, {
  CancelToken? cancel,
}) async {
  if (concurrency < 1) {
    throw RangeError.range(concurrency, 1, null, 'concurrency');
  }
  final iterator = items.iterator;
  Object? firstError;
  StackTrace? firstStack;

  Future<void> lane() async {
    while (firstError == null && !(cancel?.isCancelled ?? false)) {
      if (!iterator.moveNext()) return;
      try {
        await task(iterator.current);
      } on Object catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
  }

  await Future.wait([for (var i = 0; i < concurrency; i++) lane()]);
  if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
}
