import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// Counts of live changes since the previous [ChangeSummary], for batched
/// screen reader announcements (WCAG 4.1.3) and the tray tooltip.
@immutable
final class ChangeSummary {
  /// Creates a summary.
  const ChangeSummary({
    required this.at,
    this.wentOffline = 0,
    this.cameOnline = 0,
    this.incidentsOpened = 0,
    this.incidentsSuggested = 0,
  });

  /// When the summary was sent.
  final DateTime at;

  /// Devices that changed to Offline.
  final int wentOffline;

  /// Devices that changed to Online from another known state.
  final int cameOnline;

  /// Incidents the commander opened or declared.
  final int incidentsOpened;

  /// Possible incidents detection offered for review.
  final int incidentsSuggested;

  /// Whether nothing changed.
  bool get isEmpty =>
      wentOffline == 0 &&
      cameOnline == 0 &&
      incidentsOpened == 0 &&
      incidentsSuggested == 0;

  /// One short factual sentence per kind of change, such as
  /// `3 devices went offline.`
  List<String> get sentences => [
    if (wentOffline > 0) '${_count(wentOffline, 'device')} went offline.',
    if (cameOnline > 0) '${_count(cameOnline, 'device')} came back online.',
    if (incidentsSuggested > 0)
      '${_count(incidentsSuggested, 'possible incident')} to review.',
    if (incidentsOpened > 0) '${_count(incidentsOpened, 'incident')} opened.',
  ];

  /// [sentences] joined into one announcement.
  String get text => sentences.join(' ');

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  @override
  String toString() => 'ChangeSummary($text)';
}

/// Collects change counts from the services and sends them as one
/// [ChangeSummary] at most every [interval] (10 seconds by default).
///
/// The first change after a quiet spell is sent once the interval since the
/// previous summary has passed (straight away when there was none). The
/// feed keeps running while the screen is paused; the UI's announcer drops
/// what it receives while paused.
final class ChangeFeed {
  /// Creates a feed.
  ChangeFeed({this.interval = const Duration(seconds: 10), Clock? clock})
    : _clock = clock ?? const Clock();

  /// The shortest time between two summaries.
  final Duration interval;
  final Clock _clock;

  final StreamController<ChangeSummary> _out =
      StreamController<ChangeSummary>.broadcast();
  int _offline = 0;
  int _online = 0;
  int _opened = 0;
  int _suggested = 0;
  DateTime? _lastSent;
  Timer? _timer;

  /// The summaries.
  Stream<ChangeSummary> get summaries => _out.stream;

  /// Adds device state changes.
  void addDeviceChanges({int wentOffline = 0, int cameOnline = 0}) {
    _offline += wentOffline;
    _online += cameOnline;
    _arm();
  }

  /// Counts an incident the commander opened or declared.
  void addIncidentOpened() {
    _opened++;
    _arm();
  }

  /// Counts a possible incident detection offered.
  void addIncidentSuggested() {
    _suggested++;
    _arm();
  }

  void _arm() {
    if (_timer != null || _out.isClosed) return;
    if (_offline + _online + _opened + _suggested == 0) return;
    final last = _lastSent;
    final now = _clock.now();
    final wait = last == null
        ? Duration.zero
        : last.add(interval).difference(now);
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _send);
  }

  void _send() {
    _timer = null;
    final summary = ChangeSummary(
      at: _clock.now(),
      wentOffline: _offline,
      cameOnline: _online,
      incidentsOpened: _opened,
      incidentsSuggested: _suggested,
    );
    _offline = _online = _opened = _suggested = 0;
    if (summary.isEmpty || _out.isClosed) return;
    _lastSent = summary.at;
    _out.add(summary);
  }

  /// Stops the feed.
  Future<void> dispose() {
    _timer?.cancel();
    return _out.close();
  }
}
