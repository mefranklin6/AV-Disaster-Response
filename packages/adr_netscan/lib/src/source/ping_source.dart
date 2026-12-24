import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:meta/meta.dart';

import '../baseline/baseline_ops.dart';
import '../errors.dart';
import '../ping/pinger.dart';
import '../resolve/local_network.dart';
import '../sweep/pacing.dart';

/// Returns the baseline a ping source monitors, or `null` when none is
/// saved yet.
typedef BaselineProvider = FutureOr<NetworkBaseline?> Function();

/// Returns the baseline with [baselineId], or the default baseline when it
/// is `null`; used by [pingSourceFactory].
typedef BaselineLookup = FutureOr<NetworkBaseline?> Function(
  String? baselineId,
);

/// Settings of a ping source, read from `SourceConfig.options`.
///
/// None of the option keys look like secrets (see `Redaction.isSecretKey`),
/// and the source has no secret.
@immutable
final class PingSourceSettings {
  /// Creates settings.
  const PingSourceSettings({
    this.concurrency = 32,
    this.packetsPerSecond = 50,
    this.timeout = Pinger.defaultTimeout,
    this.missThreshold = 2,
    this.gatewayIp,
    this.allSilentMinimumHosts = 3,
  });

  /// Reads settings from source options; missing or invalid values take
  /// defaults.
  ///
  /// Keys: [concurrencyOption], [packetsPerSecondOption],
  /// [timeoutMsOption], [missThresholdOption], [gatewayIpOption] and
  /// [allSilentMinimumHostsOption]. Numbers may be given as text; values
  /// that are not finite numbers take the default.
  factory PingSourceSettings.fromOptions(Map<String, Object?> options) {
    num? number(String key) {
      final value = options[key];
      final parsed = switch (value) {
        num() => value,
        String() => num.tryParse(value.trim()),
        _ => null,
      };
      return parsed != null && parsed.isFinite ? parsed : null;
    }

    int intOr(String key, int fallback, int min, int max) =>
        number(key)?.round().clamp(min, max) ?? fallback;

    final pps = number(packetsPerSecondOption);
    final gateway = options[gatewayIpOption];
    const defaults = PingSourceSettings();
    return PingSourceSettings(
      concurrency: intOr(concurrencyOption, defaults.concurrency, 1, 256),
      // Zero means no limit; a negative value is a mistake, not "no limit".
      packetsPerSecond: pps != null && pps >= 0
          ? pps.toDouble()
          : defaults.packetsPerSecond,
      timeout: Duration(
        milliseconds: intOr(
          timeoutMsOption,
          defaults.timeout.inMilliseconds,
          50,
          10000,
        ),
      ),
      missThreshold: intOr(missThresholdOption, defaults.missThreshold, 1, 20),
      gatewayIp: gateway is String ? Ipv4.normalize(gateway) : null,
      allSilentMinimumHosts: intOr(
        allSilentMinimumHostsOption,
        defaults.allSilentMinimumHosts,
        1,
        100000,
      ),
    );
  }

  /// Option key for [concurrency].
  static const String concurrencyOption = 'concurrency';

  /// Option key for [packetsPerSecond].
  static const String packetsPerSecondOption = 'packetsPerSecond';

  /// Option key for [timeout], in milliseconds.
  static const String timeoutMsOption = 'timeoutMs';

  /// Option key for [missThreshold].
  static const String missThresholdOption = 'missThreshold';

  /// Option key for [gatewayIp].
  static const String gatewayIpOption = 'gatewayIp';

  /// Option key for [allSilentMinimumHosts].
  static const String allSilentMinimumHostsOption = 'allSilentMinimumHosts';

  /// Option key naming the baseline to monitor (see [pingSourceFactory]).
  static const String baselineIdOption = 'baselineId';

  /// The most pings in flight at once.
  final int concurrency;

  /// The most echo requests per second. Zero or less means no limit.
  final double packetsPerSecond;

  /// How long to wait for each reply.
  final Duration timeout;

  /// A host is reported Offline only after this many polls in a row without
  /// a reply, to absorb packet loss.
  final int missThreshold;

  /// An address pinged before each poll to confirm this PC's own network
  /// works, usually the default gateway. When `null`, the PC's default
  /// gateway is used if the platform reports one.
  final String? gatewayIp;

  /// With no gateway to check, a poll in which none of at least this many
  /// hosts answer is treated as this PC's network being down.
  final int allSilentMinimumHosts;

  @override
  bool operator ==(Object other) =>
      other is PingSourceSettings &&
      other.concurrency == concurrency &&
      other.packetsPerSecond == packetsPerSecond &&
      other.timeout == timeout &&
      other.missThreshold == missThreshold &&
      other.gatewayIp == gatewayIp &&
      other.allSilentMinimumHosts == allSilentMinimumHosts;

  @override
  int get hashCode => Object.hash(
    concurrency,
    packetsPerSecond,
    timeout,
    missThreshold,
    gatewayIp,
    allSilentMinimumHosts,
  );
}

/// Creates a [PingSource] that monitors the baseline [baseline] returns.
///
/// [localNetwork] lets the source check this PC's own connection and find
/// its default gateway; without it only [PingSourceSettings.gatewayIp] and
/// the all-silent rule are used. When [closePinger] is true, closing the
/// source closes [pinger].
PingSource createPingSource({
  required String id,
  required BaselineProvider baseline,
  required Pinger pinger,
  PingSourceSettings settings = const PingSourceSettings(),
  LocalNetworkInfo? localNetwork,
  Clock? clock,
  Sleeper sleep = realSleep,
  bool closePinger = true,
}) => PingSource._(
  id: id,
  baseline: baseline,
  pinger: pinger,
  settings: settings,
  localNetwork: localNetwork,
  clock: clock ?? const Clock(),
  sleep: sleep,
  closePinger: closePinger,
);

/// Returns a [DeviceSourceFactory] for ping sources, for the app's source
/// registry. The baseline is chosen by the
/// [PingSourceSettings.baselineIdOption] option; [pinger] is called once
/// per source and the source closes what it returns. The factory throws
/// [ArgumentError] for a config of another kind.
DeviceSourceFactory pingSourceFactory({
  required BaselineLookup baselines,
  required Pinger Function() pinger,
  LocalNetworkInfo? localNetwork,
}) => (config, _) {
  if (config.kind != SourceKind.ping) {
    throw ArgumentError.value(config.kind.name, 'config.kind', 'not ping');
  }
  final baselineId = config.options[PingSourceSettings.baselineIdOption];
  return createPingSource(
    id: config.id,
    baseline: () => baselines(baselineId is String ? baselineId : null),
    pinger: pinger(),
    settings: PingSourceSettings.fromOptions(config.options),
    localNetwork: localNetwork,
  );
};

/// A [DeviceSource] of kind [SourceKind.ping] that pings the hosts of a
/// network baseline.
///
/// It monitors entries that are neither retired nor covered by another
/// source (see `markCoverage`). Each entry becomes an identity whose
/// `nativeId` is its address. A host is reported Offline only after
/// [PingSourceSettings.missThreshold] polls in a row without a reply;
/// before that it keeps its previous state, or Unknown.
///
/// When this PC's own network seems down (no usable address, the gateway
/// does not answer, or, with no gateway to check, no host answers) the
/// poll reports every host as Unknown, never Offline, with health
/// [SourceStatus.degraded], and misses are not counted.
final class PingSource implements DeviceSource {
  PingSource._({
    required this.id,
    required this._baseline,
    required this._pinger,
    required this.settings,
    required this._localNetwork,
    required this._clock,
    required this._sleep,
    required this._closePinger,
  });

  @override
  final String id;

  /// The settings in use.
  final PingSourceSettings settings;

  final BaselineProvider _baseline;
  final Pinger _pinger;
  final LocalNetworkInfo? _localNetwork;
  final Clock _clock;
  final Sleeper _sleep;
  final bool _closePinger;

  final Map<String, _HostState> _states = {};
  DateTime? _lastSuccess;
  Future<SourceSnapshot>? _inFlight;
  bool _closed = false;

  @override
  SourceKind get kind => SourceKind.ping;

  @override
  Future<SourceHealth> testConnection() async {
    final attemptedAt = _clock.now().toUtc();
    SourceHealth health(SourceStatus status, String message) => SourceHealth(
      sourceId: id,
      status: status,
      lastAttempt: attemptedAt,
      lastSuccess: _lastSuccess,
      message: message,
    );
    try {
      final baseline = await _baseline();
      if (baseline == null) {
        return health(SourceStatus.misconfigured, _noBaselineMessage);
      }
      final self = await _pinger.ping('127.0.0.1', timeout: settings.timeout);
      if (!self.reachable) {
        return health(
          SourceStatus.degraded,
          'This PC did not answer a ping to itself (127.0.0.1).',
        );
      }
      final local = await _localNetwork?.read();
      if (local != null && !local.isConnected) {
        return health(
          SourceStatus.degraded,
          'Ping works, but this PC has no active IPv4 network connection.',
        );
      }
      final monitored = monitoredEntries(baseline).length;
      final covered = baseline.entries
          .where((e) => !e.retired && e.isCovered)
          .length;
      final retired = baseline.entries.where((e) => e.retired).length;
      return health(
        SourceStatus.ok,
        'Ping works. ${_hosts(monitored)} monitored; $covered covered by '
        'other sources; $retired retired.',
      );
    } on NetscanException catch (error) {
      return health(SourceStatus.unreachable, error.message);
    } on Object {
      return health(
        SourceStatus.unreachable,
        'Ping could not be tested on this PC.',
      );
    }
  }

  @override
  Future<SourceSnapshot> poll() {
    if (_closed) {
      return Future.error(StateError('The ping source is closed.'));
    }
    return _inFlight ??= _poll().whenComplete(() => _inFlight = null);
  }

  Future<SourceSnapshot> _poll() async {
    final NetworkBaseline? baseline;
    try {
      baseline = await _baseline();
    } on Object {
      throw SourceConfigException(
        'The network baseline could not be read.',
        sourceId: id,
      );
    }
    if (baseline == null) {
      throw SourceConfigException(_noBaselineMessage, sourceId: id);
    }

    final targets = <String, BaselineEntry>{};
    for (final entry in monitoredEntries(baseline)) {
      final ip = Ipv4.normalize(entry.ip);
      if (ip != null) targets.putIfAbsent(ip, () => entry);
    }
    _states.removeWhere((ip, _) => !targets.containsKey(ip));
    final identities = [
      for (final MapEntry(key: ip, value: entry) in targets.entries)
        DeviceIdentity(
          sourceId: id,
          kind: SourceKind.ping,
          nativeId: ip,
          name: entry.hostname,
          mac: MacAddress.normalize(entry.mac),
          ip: ip,
          hostname: entry.hostname,
          manufacturer: entry.ouiVendor,
        ),
    ];

    if (targets.isEmpty) {
      return _snapshot(
        identities,
        const [],
        SourceStatus.ok,
        'No hosts to ping: every baseline host is retired or covered by '
        'another source.',
      );
    }

    try {
      final local = await _localNetwork?.read();
      if (local != null && !local.isConnected) {
        return _networkDown(
          identities,
          'This PC has no active IPv4 network connection.',
          pinged: false,
        );
      }
      final gateway = settings.gatewayIp ?? local?.defaultGateways.firstOrNull;
      final limiter = RateLimiter.perSecond(
        settings.packetsPerSecond,
        clock: _clock,
        sleep: _sleep,
      );
      if (gateway != null && !await _gatewayAnswers(gateway, limiter)) {
        return _networkDown(
          identities,
          'The gateway $gateway did not answer a ping from this PC.',
          pinged: false,
        );
      }

      final replies = <String, PingResult>{};
      await runBounded(targets.keys, settings.concurrency, (ip) async {
        await limiter.acquire();
        replies[ip] = await _pinger.ping(ip, timeout: settings.timeout);
      });

      final answered = replies.values.where((r) => r.reachable).length;
      if (gateway == null &&
          answered == 0 &&
          targets.length >= settings.allSilentMinimumHosts) {
        return _networkDown(
          identities,
          'None of the ${_hosts(targets.length)} answered, and there is no '
          'gateway to confirm this PC\'s connection.',
          pinged: true,
        );
      }

      final now = _clock.now().toUtc();
      final observations = [
        for (final ip in targets.keys) _observe(ip, replies[ip], now),
      ];
      return _snapshot(
        identities,
        observations,
        SourceStatus.ok,
        '$answered of ${_hosts(targets.length)} answered a ping.',
      );
    } on NetscanException catch (error) {
      throw SourceUnreachableException(error.message, sourceId: id);
    } on Object {
      // Any other pinger failure: report the source, never the raw error.
      throw SourceUnreachableException(
        'Ping could not be used on this PC.',
        sourceId: id,
      );
    }
  }

  Future<bool> _gatewayAnswers(String gateway, RateLimiter limiter) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      await limiter.acquire();
      final reply = await _pinger.ping(gateway, timeout: settings.timeout);
      if (reply.reachable) return true;
    }
    return false;
  }

  Observation _observe(String ip, PingResult? reply, DateTime now) {
    final state = _states.putIfAbsent(ip, _HostState.new);
    if (reply != null && reply.reachable) {
      state
        ..misses = 0
        ..last = ObservedState.online;
      final rtt = reply.roundTrip;
      return Observation(
        sourceId: id,
        nativeId: ip,
        state: ObservedState.online,
        observedAt: now,
        detail: rtt == null
            ? 'Replied to ping.'
            : 'Replied in ${rtt.inMilliseconds} ms.',
      );
    }
    state.misses++;
    if (state.misses >= settings.missThreshold) {
      state.last = ObservedState.offline;
      return Observation(
        sourceId: id,
        nativeId: ip,
        state: ObservedState.offline,
        observedAt: now,
        detail: state.misses == 1
            ? 'No reply to ping.'
            : 'No reply to ${state.misses} pings in a row.',
      );
    }
    return Observation(
      sourceId: id,
      nativeId: ip,
      state: state.last ?? ObservedState.unknown,
      observedAt: now,
      detail:
          'No reply to ${state.misses} of the ${settings.missThreshold} '
          'pings in a row needed to report Offline.',
    );
  }

  /// Every host Unknown, health Degraded. [pinged] says whether the hosts
  /// were pinged this poll, so the detail stays true.
  SourceSnapshot _networkDown(
    List<DeviceIdentity> identities,
    String reason, {
    required bool pinged,
  }) {
    final now = _clock.now().toUtc();
    final detail = pinged
        ? 'No reply, but no monitored host answered and this PC\'s own '
              'connection could not be confirmed, so this poll does not '
              'count.'
        : 'Not pinged: this PC\'s own network connection could not be '
              'confirmed.';
    return _snapshot(
      identities,
      [
        for (final identity in identities)
          Observation(
            sourceId: id,
            nativeId: identity.nativeId,
            state: ObservedState.unknown,
            observedAt: now,
            detail: detail,
          ),
      ],
      SourceStatus.degraded,
      '$reason Ping status is Unknown for ${_hosts(identities.length)}.',
    );
  }

  SourceSnapshot _snapshot(
    List<DeviceIdentity> identities,
    List<Observation> observations,
    SourceStatus status,
    String message,
  ) {
    final now = _clock.now().toUtc();
    if (status == SourceStatus.ok) _lastSuccess = now;
    return SourceSnapshot(
      sourceId: id,
      fetchedAt: now,
      identities: identities,
      observations: observations,
      health: SourceHealth(
        sourceId: id,
        status: status,
        lastAttempt: now,
        lastSuccess: _lastSuccess,
        message: message,
      ),
    );
  }

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_closePinger) await _pinger.close();
  }

  static const String _noBaselineMessage =
      'No network baseline is saved for this source. Run a sweep and save '
      'a baseline first.';

  static String _hosts(int count) =>
      count == 1 ? '1 monitored host' : '$count monitored hosts';

  @override
  String toString() => 'PingSource($id)';
}

final class _HostState {
  int misses = 0;
  ObservedState? last;
}
