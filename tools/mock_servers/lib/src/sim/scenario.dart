import '../campus/fake_campus.dart';
import '../campus/models.dart';
import 'device_selector.dart';

/// Whether a device answers.
enum DeviceState {
  /// Reachable and reporting.
  online,

  /// Not reachable.
  offline,
}

/// How a mock source behaves.
enum SourceStatus {
  /// Answers normally.
  up,

  /// Answers every request with HTTP 503.
  unavailable,

  /// Holds every request open, then gives up with HTTP 504, as a hung
  /// server behind a proxy would.
  timeout,
}

/// One change a scenario makes, [offset] after the scenario starts.
sealed class SimChange {
  const SimChange(this.offset);

  /// Time from the scenario start.
  final Duration offset;
}

/// A device changes state.
final class DeviceChange extends SimChange {
  /// Creates a device change.
  const DeviceChange(super.offset, this.deviceId, this.state);

  /// The device.
  final String deviceId;

  /// Its new state.
  final DeviceState state;
}

/// A mock source changes behaviour.
final class SourceChange extends SimChange {
  /// Creates a source change.
  const SourceChange(super.offset, this.source, this.status);

  /// The source.
  final CampusSource source;

  /// Its new behaviour.
  final SourceStatus status;
}

/// One timed step of a [Scenario].
abstract base class ScenarioStep {
  /// Creates a step that starts [at] after the scenario starts.
  const ScenarioStep(this.at);

  /// When the step starts, from the scenario start.
  final Duration at;

  /// Every change this step makes up to and including [until], in time
  /// order. Called with the campus the scenario runs on.
  Iterable<SimChange> changesUntil(FakeCampus campus, Duration until);

  /// One-line human description.
  String describe();
}

/// Sets every selected device to [state] at [at].
final class SetDevices extends ScenarioStep {
  /// Creates the step.
  const SetDevices(super.at, this.select, this.state);

  /// Shorthand for taking devices offline.
  const SetDevices.offline(Duration at, DeviceSelector select)
    : this(at, select, DeviceState.offline);

  /// Shorthand for bringing devices back.
  const SetDevices.online(Duration at, DeviceSelector select)
    : this(at, select, DeviceState.online);

  /// Which devices.
  final DeviceSelector select;

  /// New state.
  final DeviceState state;

  @override
  Iterable<SimChange> changesUntil(FakeCampus campus, Duration until) sync* {
    if (at > until) return;
    for (final d in select.select(campus)) {
      yield DeviceChange(at, d.id, state);
    }
  }

  @override
  String describe() => '${_fmt(at)}: ${select.describe()} -> ${state.name}';
}

/// Sets [source] to [status] at [at].
final class SetSource extends ScenarioStep {
  /// Creates the step.
  const SetSource(super.at, this.source, this.status);

  /// Which source.
  final CampusSource source;

  /// New behaviour.
  final SourceStatus status;

  @override
  Iterable<SimChange> changesUntil(FakeCampus campus, Duration until) sync* {
    if (at <= until) yield SourceChange(at, source, status);
  }

  @override
  String describe() => '${_fmt(at)}: ${source.name} source -> ${status.name}';
}

/// Toggles the selected devices every [period] for [duration], then leaves
/// them online. Devices start out of phase: even-numbered ones drop first.
final class Flap extends ScenarioStep {
  /// Creates the step.
  const Flap(
    super.at,
    this.select, {
    required this.period,
    required this.duration,
  });

  /// Which devices.
  final DeviceSelector select;

  /// Time between toggles.
  final Duration period;

  /// How long the flapping lasts.
  final Duration duration;

  @override
  Iterable<SimChange> changesUntil(FakeCampus campus, Duration until) sync* {
    if (at > until) return;
    final devices = select.select(campus);
    for (var k = 0; ; k++) {
      final offset = at + period * k;
      if (offset > until) return;
      if (period * k >= duration) {
        for (final d in devices) {
          yield DeviceChange(offset, d.id, DeviceState.online);
        }
        return;
      }
      for (var j = 0; j < devices.length; j++) {
        final state = (k + j).isEven ? DeviceState.offline : DeviceState.online;
        yield DeviceChange(offset, devices[j].id, state);
      }
    }
  }

  @override
  String describe() =>
      '${_fmt(at)}: ${select.describe()} toggle every ${period.inSeconds} s '
      'for ${duration.inMinutes} min';
}

/// Brings the selected devices back online one by one over [over], starting
/// at [at]. Each device's return time comes from a stable hash.
/// [stayDownFraction] of them never come back on their own (they need a
/// hands-on visit).
final class GradualRecovery extends ScenarioStep {
  /// Creates the step.
  const GradualRecovery(
    super.at,
    this.select, {
    required this.over,
    this.stayDownFraction = 0,
  });

  /// Which devices.
  final DeviceSelector select;

  /// Window over which devices return.
  final Duration over;

  /// Share of devices, 0 to 1, that stay down.
  final double stayDownFraction;

  /// When [device] returns, from the scenario start, or null if it stays
  /// down.
  Duration? returnTimeOf(FakeCampus campus, Device device) {
    final h = stableHash(campus.seed, 'recover:${device.id}');
    if ((h % 1000) / 1000 < stayDownFraction) return null;
    final share = ((h >> 10) % 1001) / 1000;
    return at + over * share;
  }

  @override
  Iterable<SimChange> changesUntil(FakeCampus campus, Duration until) sync* {
    if (at > until) return;
    final returns = <(Duration, String)>[
      for (final d in select.select(campus))
        if (returnTimeOf(campus, d) case final t? when t <= until) (t, d.id),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (t, id) in returns) {
      yield DeviceChange(t, id, DeviceState.online);
    }
  }

  @override
  String describe() =>
      '${_fmt(at)}: ${select.describe()} return over ${over.inMinutes} min'
      '${stayDownFraction > 0 ? ' (${(stayDownFraction * 100).round()}% stay down)' : ''}';
}

/// A named, scripted sequence of [steps], timed from when the scenario
/// starts.
final class Scenario {
  /// Creates a scenario.
  const Scenario({
    required this.name,
    required this.description,
    required this.steps,
  });

  /// Short kebab-case name, for example `building-power`.
  final String name;

  /// One-sentence description.
  final String description;

  /// Timed steps.
  final List<ScenarioStep> steps;

  /// JSON form for the control API.
  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'steps': [for (final s in steps) s.describe()],
  };
}

String _fmt(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return s == 0 ? '+${m}m' : '+${m}m${s}s';
}
