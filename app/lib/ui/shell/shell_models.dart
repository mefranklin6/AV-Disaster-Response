import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/status_chip.dart';

/// How current the data on screen is, as shown by the freshness chip.
enum FreshnessState {
  /// No source has returned data since the app started: the first polls
  /// are still running.
  connecting,

  /// Sources are polled on schedule and the last poll finished.
  live,

  /// The last poll failed; the screen shows the last known data.
  reconnecting,

  /// The commander paused updates; the screen is frozen.
  paused,

  /// No data source is set up yet.
  notConfigured,
}

/// The word, icon and tone for every [FreshnessState].
StatusSpec freshnessSpec(FreshnessState state) => switch (state) {
  FreshnessState.connecting => const StatusSpec(
    'Connecting…',
    Icons.hourglass_top,
    Tone.info,
  ),
  FreshnessState.live => const StatusSpec('Live', Icons.sensors, Tone.good),
  FreshnessState.reconnecting => const StatusSpec(
    'Reconnecting…',
    Icons.sync_problem,
    Tone.attention,
  ),
  FreshnessState.paused => const StatusSpec(
    'Paused',
    Icons.pause_circle_outline,
    Tone.attention,
  ),
  FreshnessState.notConfigured => const StatusSpec(
    'Not configured',
    Icons.settings_outlined,
    Tone.neutral,
  ),
};

/// What the status bar shows about the open incident.
@immutable
class OpenIncidentSummary {
  /// Creates a summary.
  const OpenIncidentSummary({
    required this.state,
    required this.since,
    required this.roomsAffected,
  });

  /// Suspected, active or recovering.
  final IncidentState state;

  /// When the incident entered [state].
  final DateTime since;

  /// The number of rooms with affected devices.
  final int roomsAffected;

  @override
  bool operator ==(Object other) =>
      other is OpenIncidentSummary &&
      other.state == state &&
      other.since == since &&
      other.roomsAffected == roomsAffected;

  @override
  int get hashCode => Object.hash(state, since, roomsAffected);
}

/// What the shell needs from the app state: data freshness, pausing, and
/// the open incident. The app's state layer implements it; tests use
/// [SimpleShellStatus].
abstract interface class ShellStatusModel implements Listenable {
  /// How current the data is.
  FreshnessState get freshness;

  /// When the data on screen was last updated, or null before the first
  /// poll.
  DateTime? get lastUpdated;

  /// Whether updates are paused. When true, [freshness] is
  /// [FreshnessState.paused].
  bool get paused;

  /// The open (suspected, active or recovering) incident, or null.
  OpenIncidentSummary? get openIncident;

  /// Freezes the data on screen (WCAG 2.2.2).
  void pause();

  /// Resumes updates.
  void resume();
}

/// A [ShellStatusModel] whose values are set directly. Used until the app's
/// state layer is wired in, and by tests.
class SimpleShellStatus extends ChangeNotifier implements ShellStatusModel {
  /// Creates the model.
  SimpleShellStatus({
    this._freshness = FreshnessState.notConfigured,
    this._lastUpdated,
    this._openIncident,
  });

  FreshnessState _freshness;
  DateTime? _lastUpdated;
  OpenIncidentSummary? _openIncident;
  bool _paused = false;

  @override
  FreshnessState get freshness => _paused ? FreshnessState.paused : _freshness;
  set freshness(FreshnessState value) {
    _freshness = value;
    notifyListeners();
  }

  @override
  DateTime? get lastUpdated => _lastUpdated;
  set lastUpdated(DateTime? value) {
    _lastUpdated = value;
    notifyListeners();
  }

  @override
  OpenIncidentSummary? get openIncident => _openIncident;
  set openIncident(OpenIncidentSummary? value) {
    _openIncident = value;
    notifyListeners();
  }

  @override
  bool get paused => _paused;

  @override
  void pause() {
    if (_paused) return;
    _paused = true;
    notifyListeners();
  }

  @override
  void resume() {
    if (!_paused) return;
    _paused = false;
    notifyListeners();
  }
}
