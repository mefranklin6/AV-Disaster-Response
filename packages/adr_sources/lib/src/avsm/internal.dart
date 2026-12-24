// Helpers shared by the AV-System-Metrics adapter's files. Not exported.

import 'dart:async';
import 'dart:collection';

/// [d] in words for details and health messages: `45 seconds`,
/// `3 minutes`, `2 hours`.
String durationText(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  if (s < 120) return s == 1 ? '1 second' : '$s seconds';
  final m = s ~/ 60;
  if (m < 120) return '$m minutes';
  final h = m ~/ 60;
  if (h < 48) return '$h hours';
  return '${h ~/ 24} days';
}

/// Runs at most [maxConcurrent] tasks at once; later ones wait in arrival
/// order.
final class RequestLimiter {
  /// Creates a limiter for [maxConcurrent] tasks.
  RequestLimiter(this.maxConcurrent)
    : assert(maxConcurrent > 0, 'maxConcurrent must be positive');

  /// Tasks allowed to run at once.
  final int maxConcurrent;

  int _active = 0;
  int _peak = 0;
  final Queue<Completer<void>> _waiting = Queue();

  /// Tasks running now.
  int get active => _active;

  /// The most tasks that ever ran at once.
  int get peak => _peak;

  /// Runs [task] once a slot is free.
  Future<T> run<T>(Future<T> Function() task) async {
    if (_active >= maxConcurrent) {
      final turn = Completer<void>();
      _waiting.add(turn);
      // The finishing task hands its slot over without releasing it.
      await turn.future;
    } else {
      _active++;
    }
    if (_active > _peak) _peak = _active;
    try {
      return await task();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _active--;
      }
    }
  }
}
