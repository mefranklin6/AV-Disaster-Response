// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

/// Receives the text of one announcement.
typedef AnnouncementSink = void Function(String message);

/// Batches live-data changes into polite screen reader announcements, at
/// most one every [interval] (WCAG 4.1.3, 2.2.2).
///
/// Screens and state classes call [announce] with one short fact, such as
/// "3 devices in SCI went offline." Messages that arrive close together are
/// spoken as one summary. Nothing is queued or spoken while the commander
/// has paused updates ([paused]) or turned announcements off ([enabled]);
/// waiting messages are dropped when either happens, because they would
/// describe data the screen no longer shows.
///
/// For the result of something the commander just did, such as "Copied to
/// clipboard", use [announceNow] instead: it is not live data, so it is
/// spoken at once, even when change announcements are off.
class Announcer {
  /// Creates an announcer that hands its summaries to [sink].
  Announcer({
    required this._sink,
    this.interval = const Duration(seconds: 10),
    this.gather = const Duration(seconds: 1),
    this.maxMessages = 4,
    this._enabled = true,
    this._paused = false,
  }) : assert(maxMessages >= 2);

  final AnnouncementSink _sink;

  /// The shortest time between two announcements.
  final Duration interval;

  /// How long to wait after the first message, so a burst is spoken as one.
  final Duration gather;

  /// The most messages spoken in one announcement. Beyond that the summary
  /// ends with "And N more changes."
  final int maxMessages;

  final List<String> _pending = [];
  Timer? _timer;
  DateTime? _lastSent;
  bool _disposed = false;

  bool _enabled;
  bool _paused;

  /// Whether change announcements are turned on (a user preference).
  bool get enabled => _enabled;
  set enabled(bool value) {
    _enabled = value;
    if (!value) _drop();
  }

  /// Whether live updates are paused. While paused nothing is announced.
  bool get paused => _paused;
  set paused(bool value) {
    _paused = value;
    if (value) _drop();
  }

  /// Messages waiting for the next announcement. For tests.
  @visibleForTesting
  List<String> get pending => List.unmodifiable(_pending);

  bool get _accepting => _enabled && !_paused && !_disposed;

  /// Queues [message] for the next batched announcement.
  void announce(String message) {
    final text = message.trim();
    if (text.isEmpty || !_accepting) return;
    if (!_pending.contains(text)) _pending.add(text);
    if (_timer != null) return;
    final now = clock.now();
    var due = now.add(gather);
    final last = _lastSent;
    if (last != null && last.add(interval).isAfter(due)) {
      due = last.add(interval);
    }
    _timer = Timer(due.difference(now), _flush);
  }

  void _flush() {
    _timer = null;
    if (_pending.isEmpty || !_accepting) {
      _pending.clear();
      return;
    }
    final text = summarize(_pending, maxMessages: maxMessages);
    _pending.clear();
    _lastSent = clock.now();
    _sink(text);
  }

  void _drop() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
  }

  /// Stops the timer and drops waiting messages.
  void dispose() {
    _disposed = true;
    _drop();
  }

  /// Joins [messages] into one announcement of at most [maxMessages]
  /// sentences.
  static String summarize(List<String> messages, {int maxMessages = 4}) {
    String sentence(String m) =>
        m.endsWith('.') || m.endsWith('!') || m.endsWith('?') ? m : '$m.';
    if (messages.length <= maxMessages) {
      return messages.map(sentence).join(' ');
    }
    final shown = messages.take(maxMessages - 1).map(sentence);
    final more = messages.length - (maxMessages - 1);
    return '${shown.join(' ')} And $more more changes.';
  }

  /// Speaks [message] at once, politely, in the view of [context]. Use it to
  /// confirm the result of the commander's own action.
  static void announceNow(BuildContext context, String message) {
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(
      view,
      message,
      Directionality.maybeOf(context) ?? TextDirection.ltr,
      assertiveness: Assertiveness.polite,
    );
  }

  /// The announcer of the nearest [AnnouncerHost], or null when there is
  /// none.
  static Announcer? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AnnouncerScope>()?.announcer;

  /// Whether live data may be spoken in [context]: the "Announce changes"
  /// setting of the nearest [AnnouncerHost], or true when there is none.
  ///
  /// Widgets that mark live data as a live region (the freshness status,
  /// the incident banner) use this, so turning announcements off silences
  /// them too. Registers a dependency, so they rebuild when it changes.
  static bool liveUpdatesOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AnnouncerScope>()?.enabled ??
      true;
}

/// Owns an [Announcer] that speaks through [SemanticsService] in this view,
/// and makes it available to descendants through [Announcer.maybeOf].
class AnnouncerHost extends StatefulWidget {
  /// Creates the host.
  const AnnouncerHost({
    super.key,
    required this.enabled,
    required this.paused,
    required this.child,
    this.sink,
    this.interval = const Duration(seconds: 10),
  });

  /// Whether change announcements are on (the "Announce changes" setting).
  final bool enabled;

  /// Whether live updates are paused.
  final bool paused;

  /// Replaces the [SemanticsService] output. For tests.
  final AnnouncementSink? sink;

  /// The shortest time between two announcements.
  final Duration interval;

  /// The subtree that may announce.
  final Widget child;

  @override
  State<AnnouncerHost> createState() => _AnnouncerHostState();
}

class _AnnouncerHostState extends State<AnnouncerHost> {
  late final Announcer _announcer = Announcer(
    sink: widget.sink ?? _speak,
    interval: widget.interval,
    enabled: widget.enabled,
    paused: widget.paused,
  );

  void _speak(String message) {
    if (!mounted) return;
    Announcer.announceNow(context, message);
  }

  @override
  void didUpdateWidget(AnnouncerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Apply only what changed. The shell sets [Announcer.paused] directly
    // from the pause state; re-applying the host's unchanged `paused: false`
    // on every app rebuild (a theme or text size change) would unpause it.
    if (widget.enabled != oldWidget.enabled) {
      _announcer.enabled = widget.enabled;
    }
    if (widget.paused != oldWidget.paused) {
      _announcer.paused = widget.paused;
    }
  }

  @override
  void dispose() {
    _announcer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AnnouncerScope(
    announcer: _announcer,
    enabled: widget.enabled,
    child: widget.child,
  );
}

class _AnnouncerScope extends InheritedWidget {
  const _AnnouncerScope({
    required this.announcer,
    required this.enabled,
    required super.child,
  });

  final Announcer announcer;

  final bool enabled;

  @override
  bool updateShouldNotify(_AnnouncerScope oldWidget) =>
      oldWidget.announcer != announcer || oldWidget.enabled != enabled;
}
