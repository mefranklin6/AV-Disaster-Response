import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_sources/adr_sources.dart';

import '../secrets/secret_store.dart';

/// Looks up a saved network baseline by ID, or the first one when the ID
/// is `null`. The ping source monitors that baseline.
typedef BaselineFinder = NetworkBaseline? Function(String? baselineId);

/// Builds [DeviceSource]s and [ScheduleSource]s from [SourceConfig]s with
/// the adapter factories of adr_sources and adr_netscan, passing the
/// [SecretResolver] so adapters read their secrets just before use.
///
/// Each source gets a resolver that answers only its own entry,
/// `SecretKeys.source(config.id)`. Any other `secretRef` (the database
/// key, another source's entry, another program's entry) reads as
/// missing, so a configuration can never make an adapter send the
/// database key or another server's password.
///
/// A factory that throws gives an [UnavailableSource] that reports the
/// source as misconfigured, so one bad source cannot stop the others.
///
/// Tests and demos replace any factory through [deviceFactories] and
/// [scheduleFactories].
final class SourceRegistry {
  /// Creates a registry.
  ///
  /// [allowInsecureLoopback] lets the HTTP adapters use plain `http` to
  /// `127.0.0.1` and other loopback hosts, and nowhere else; only demo mode
  /// sets it, for the mock servers. [baselines] feeds the ping source.
  /// [pinger] defaults to the best pinger for this platform.
  SourceRegistry({
    required this._secrets,
    BaselineFinder? baselines,
    Pinger Function()? pinger,
    LocalNetworkInfo? localNetwork,
    this.allowInsecureLoopback = false,
    Map<SourceKind, DeviceSourceFactory> deviceFactories = const {},
    Map<SourceKind, ScheduleSourceFactory> scheduleFactories = const {},
  }) {
    final loopback = allowInsecureLoopback;
    _device = {
      SourceKind.gve: (c, s) =>
          createGveSource(c, s, allowInsecureLoopback: loopback),
      SourceKind.avsm: (c, s) =>
          createAvsmSource(c, s, allowInsecureLoopback: loopback),
      SourceKind.netdisco: (c, s) =>
          createNetdiscoSource(c, s, allowInsecureLoopback: loopback),
      SourceKind.ping: pingSourceFactory(
        baselines: (id) => baselines?.call(id),
        pinger: pinger ?? createSystemPinger,
        localNetwork: localNetwork,
      ),
      ...deviceFactories,
    };
    _schedule = {
      SourceKind.astra: (c, s) =>
          createAstraSource(c, s, allowInsecureLoopback: loopback),
      SourceKind.scheduleFile: createScheduleFileSource,
      ...scheduleFactories,
    };
  }

  final SecretResolver _secrets;
  late final Map<SourceKind, DeviceSourceFactory> _device;
  late final Map<SourceKind, ScheduleSourceFactory> _schedule;

  /// Whether plain `http` to loopback is allowed (demo mode only).
  final bool allowInsecureLoopback;

  /// Whether this build can read devices from [kind].
  bool supportsDevices(SourceKind kind) => _device.containsKey(kind);

  /// Whether this build can read schedules from [kind].
  bool supportsSchedule(SourceKind kind) => _schedule.containsKey(kind);

  /// A new device source for [config], or `null` when its kind reports no
  /// devices or is not supported. The caller owns the source and must
  /// close it.
  ///
  /// [secrets] replaces the registry's resolver, for testing a source
  /// before its secret is saved.
  DeviceSource? createDeviceSource(
    SourceConfig config, {
    SecretResolver? secrets,
  }) {
    final create = _device[config.kind];
    if (create == null) return null;
    try {
      return create(config, scopedSecrets(config, secrets ?? _secrets));
    } on Object {
      return UnavailableSource(config);
    }
  }

  /// A new schedule source for [config], or `null` when its kind reports no
  /// schedule or is not supported. The caller owns the source.
  ScheduleSource? createScheduleSource(
    SourceConfig config, {
    SecretResolver? secrets,
  }) {
    final create = _schedule[config.kind];
    if (create == null) return null;
    try {
      return create(config, scopedSecrets(config, secrets ?? _secrets));
    } on Object {
      return UnavailableSource(config);
    }
  }

  /// A resolver over [inner] that answers only `SecretKeys.source(id)` of
  /// [config]'s source; every other reference reads as missing.
  static SecretResolver scopedSecrets(
    SourceConfig config,
    SecretResolver inner,
  ) => _ScopedResolver(SecretKeys.source(config.id), inner);

  /// Checks one source without keeping it: builds it, runs
  /// `testConnection` (which never throws) and closes it. [secrets]
  /// replaces the registry's resolver.
  ///
  /// Only for a check the user starts (the setup screens' Test buttons);
  /// never call it on a timer. A test sends the password at once, past
  /// the back-off a polling source keeps after a rejected password (GVE
  /// waits 15 minutes), so repeating it could lock a directory account.
  /// Monitoring uses `DeviceSource.poll`, which honours that back-off.
  Future<SourceHealth> testConnection(
    SourceConfig config, {
    SecretResolver? secrets,
  }) async {
    final device = createDeviceSource(config, secrets: secrets);
    if (device != null) {
      try {
        return await device.testConnection();
      } finally {
        await device.close();
      }
    }
    final schedule = createScheduleSource(config, secrets: secrets);
    if (schedule != null) {
      try {
        return await schedule.testConnection();
      } finally {
        await schedule.close();
      }
    }
    return SourceHealth(
      sourceId: config.id,
      status: SourceStatus.misconfigured,
      message: 'This version cannot read ${config.kind.label} sources.',
    );
  }
}

/// Answers only [_ref]; every other reference reads as missing.
final class _ScopedResolver implements SecretResolver {
  const _ScopedResolver(this._ref, this._inner);

  final String _ref;
  final SecretResolver _inner;

  @override
  Future<String?> read(String secretRef) =>
      secretRef == _ref ? _inner.read(secretRef) : Future.value();

  @override
  String toString() => '_ScopedResolver($_ref)';
}

/// A source whose adapter could not be built. Polls and tests report it as
/// misconfigured (its devices read Unknown); it never connects anywhere.
final class UnavailableSource implements DeviceSource, ScheduleSource {
  /// Creates the placeholder for [config].
  UnavailableSource(SourceConfig config) : id = config.id, kind = config.kind;

  @override
  final String id;

  @override
  final SourceKind kind;

  SourceConfigException get _error => SourceConfigException(
    'This source could not be set up. Check its settings.',
    sourceId: id,
  );

  @override
  Future<SourceHealth> testConnection() async =>
      _error.toHealth(id, attemptedAt: DateTime.now());

  @override
  Future<SourceSnapshot> poll() async => throw _error;

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) async => throw _error;

  @override
  Future<void> close() async {}

  @override
  String toString() => 'UnavailableSource($id)';
}
