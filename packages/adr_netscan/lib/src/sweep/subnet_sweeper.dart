import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:meta/meta.dart';

import '../errors.dart';
import '../oui/oui_database.dart';
import '../ping/pinger.dart';
import '../resolve/local_network.dart';
import '../resolve/mac_resolver.dart';
import '../resolve/remote_mac_lookup.dart';
import '../resolve/reverse_dns.dart';
import 'pacing.dart';

/// How a sweep runs.
@immutable
final class SweepOptions {
  /// Creates options.
  const SweepOptions({
    this.concurrency = 32,
    this.packetsPerSecond = 50,
    this.timeout = Pinger.defaultTimeout,
    this.attempts = 1,
    this.allowLargeSubnets = false,
    this.resolveMacAddresses = true,
    this.resolveHostnames = true,
    this.maxRemoteMacLookups = defaultMaxRemoteMacLookups,
  });

  /// The default for [maxRemoteMacLookups].
  static const int defaultMaxRemoteMacLookups = 512;

  /// Subnets with a shorter prefix than this (more than 4,094 hosts), or
  /// sweeps with more hosts than such a subnet, need
  /// [allowLargeSubnets].
  static const int confirmAbovePrefixLength = 20;

  /// The most hosts swept without [allowLargeSubnets]: the hosts in a /20.
  static const int confirmAboveHosts = 4094;

  /// Subnets with a shorter prefix than this are never swept, matching
  /// `SubnetSpec.validate`.
  static const int minimumPrefixLength = 16;

  /// The most pings in flight at once.
  final int concurrency;

  /// The most echo requests sent per second by this PC, across all hosts.
  /// Zero or less means no limit.
  final double packetsPerSecond;

  /// How long to wait for each reply.
  final Duration timeout;

  /// Echo requests per host before it counts as silent. Retries are sent
  /// only after a miss.
  final int attempts;

  /// The user confirmed a sweep larger than a /20.
  final bool allowLargeSubnets;

  /// Whether to look up MAC addresses: from ARP for hosts on the PC's own
  /// subnet, then from the sweep's [RemoteMacLookup], if any, for the
  /// hosts ARP could not resolve.
  final bool resolveMacAddresses;

  /// The most hosts asked about through the [RemoteMacLookup] in one
  /// sweep, so a large sweep cannot flood it. Zero or less asks none.
  final int maxRemoteMacLookups;

  /// Whether to look up reverse-DNS hostnames.
  final bool resolveHostnames;

  /// Returns a copy with the given fields replaced.
  SweepOptions copyWith({
    int? concurrency,
    double? packetsPerSecond,
    Duration? timeout,
    int? attempts,
    bool? allowLargeSubnets,
    bool? resolveMacAddresses,
    bool? resolveHostnames,
    int? maxRemoteMacLookups,
  }) => SweepOptions(
    concurrency: concurrency ?? this.concurrency,
    packetsPerSecond: packetsPerSecond ?? this.packetsPerSecond,
    timeout: timeout ?? this.timeout,
    attempts: attempts ?? this.attempts,
    allowLargeSubnets: allowLargeSubnets ?? this.allowLargeSubnets,
    resolveMacAddresses: resolveMacAddresses ?? this.resolveMacAddresses,
    resolveHostnames: resolveHostnames ?? this.resolveHostnames,
    maxRemoteMacLookups: maxRemoteMacLookups ?? this.maxRemoteMacLookups,
  );
}

/// The addresses a sweep would probe, worked out before anything is sent.
@immutable
final class SweepPlan {
  SweepPlan._(this.subnets, this._hosts, this.needsConfirmation);

  /// Plans a sweep of [subnets]: every usable host address (network and
  /// broadcast addresses skipped), each once even when subnets overlap.
  ///
  /// Throws [SweepRefusedException] when a CIDR is invalid, a subnet is
  /// larger than a /16, or the sweep is larger than a /20 and
  /// [allowLargeSubnets] is false (then
  /// `SweepRefusedException.needsConfirmation` is true).
  factory SweepPlan.of(
    List<SubnetSpec> subnets, {
    bool allowLargeSubnets = false,
  }) {
    final plan = SweepPlan.unchecked(subnets);
    if (plan.needsConfirmation && !allowLargeSubnets) {
      throw SweepRefusedException(
        'This sweep covers ${plan.total} addresses, more than a /20 '
        '(${SweepOptions.confirmAboveHosts}). Confirm the larger sweep to '
        'continue.',
        needsConfirmation: true,
      );
    }
    return plan;
  }

  /// Plans a sweep without the large-sweep check, so the UI can show the
  /// size and ask for confirmation. Still throws [SweepRefusedException]
  /// for invalid or larger-than-/16 subnets.
  factory SweepPlan.unchecked(List<SubnetSpec> subnets) {
    if (subnets.isEmpty) {
      throw SweepRefusedException('Add at least one subnet to sweep.');
    }
    final seen = <int>{};
    final hosts = <int>[];
    var large = false;
    for (final subnet in subnets) {
      final network = subnet.network;
      if (network == null) {
        throw SweepRefusedException(
          '"${subnet.cidr}" is not a valid IPv4 subnet.',
        );
      }
      if (network.prefixLength < SweepOptions.minimumPrefixLength) {
        throw SweepRefusedException(
          '$network is larger than a /16, which is never swept.',
        );
      }
      if (network.prefixLength < SweepOptions.confirmAbovePrefixLength) {
        large = true;
      }
      for (final host in network.hosts) {
        final value = Ipv4.parse(host)!;
        if (seen.add(value)) hosts.add(value);
      }
    }
    large = large || hosts.length > SweepOptions.confirmAboveHosts;
    return SweepPlan._(List.unmodifiable(subnets), hosts, large);
  }

  /// The subnets planned.
  final List<SubnetSpec> subnets;

  final List<int> _hosts;

  /// Whether the sweep is larger than a /20 and needs the user's
  /// confirmation.
  final bool needsConfirmation;

  /// The number of addresses to probe.
  int get total => _hosts.length;

  /// The addresses to probe, in subnet order, as dotted-quad text.
  Iterable<String> get hosts => _hosts.map(Ipv4.format);
}

/// What a sweep is doing.
enum SweepPhase {
  /// Sending echo requests.
  pinging,

  /// Looking up MAC addresses, hostnames and vendors of hosts that
  /// answered.
  enriching,

  /// Done.
  finished,

  /// Stopped by the user; results are partial.
  cancelled,
}

/// Progress of a running sweep.
@immutable
final class SweepProgress {
  /// Creates a progress record.
  const SweepProgress({
    required this.phase,
    required this.done,
    required this.total,
    required this.found,
  });

  /// The current phase.
  final SweepPhase phase;

  /// Addresses probed so far.
  final int done;

  /// Addresses to probe.
  final int total;

  /// Hosts that answered so far.
  final int found;

  /// [done] as a fraction of [total], from 0 to 1.
  double get fraction => total == 0 ? 1 : done / total;

  @override
  bool operator ==(Object other) =>
      other is SweepProgress &&
      other.phase == phase &&
      other.done == done &&
      other.total == total &&
      other.found == found;

  @override
  int get hashCode => Object.hash(phase, done, total, found);

  @override
  String toString() =>
      'SweepProgress(${phase.name}, $done of $total, $found found)';
}

/// The result of a sweep.
@immutable
final class SweepOutcome {
  /// Creates an outcome.
  SweepOutcome({
    required List<ScanResult> results,
    required this.cancelled,
    required this.probed,
    required this.total,
    required this.startedAt,
    required this.finishedAt,
    List<SubnetSpec> subnets = const [],
    List<SubnetSpec>? sweptSubnets,
    this.remoteMacs,
  }) : results = List.unmodifiable(results),
       subnets = List.unmodifiable(subnets),
       sweptSubnets = List.unmodifiable(
         sweptSubnets ?? (cancelled ? const <SubnetSpec>[] : subnets),
       );

  /// Hosts that answered, in address order.
  final List<ScanResult> results;

  /// Whether the user stopped the sweep. Stopped while pinging ([probed]
  /// less than [total]), the results are partial and hosts found have no
  /// MAC address, hostname or vendor. Stopped while looking those up,
  /// every address was probed and only some hosts have them.
  final bool cancelled;

  /// Addresses probed.
  final int probed;

  /// Addresses planned.
  final int total;

  /// When the sweep started (UTC).
  final DateTime startedAt;

  /// When the sweep ended (UTC).
  final DateTime finishedAt;

  /// The subnets the sweep was asked to cover.
  final List<SubnetSpec> subnets;

  /// The subnets whose every address was probed: all of [subnets] for a
  /// finished sweep, and only the completed ones when it was cancelled
  /// while pinging. Compare a baseline only within these
  /// (`diffBaseline(..., sweptSubnets: sweptSubnets)`), so hosts the sweep
  /// never pinged are not reported missing.
  final List<SubnetSpec> sweptSubnets;

  /// How the MAC lookup through the sweep's [RemoteMacLookup] went, or null
  /// when MAC addresses were not looked up (the sweep was cancelled while
  /// pinging, or `SweepOptions.resolveMacAddresses` was off).
  final RemoteMacReport? remoteMacs;

  /// Whether the MAC address of [ip] came from the [RemoteMacLookup]
  /// rather than from this PC's ARP table.
  bool macFromRemote(String ip) => remoteMacs?.found.contains(ip) ?? false;

  @override
  String toString() =>
      'SweepOutcome(${results.length} found, $probed of $total probed'
      '${cancelled ? ', cancelled' : ''})';
}

/// A running sweep.
final class SweepJob {
  SweepJob._(this.plan, this._token);

  /// What is being swept.
  final SweepPlan plan;

  final CancelToken _token;
  final StreamController<SweepProgress> _progress =
      StreamController.broadcast();
  late SweepProgress _latest = SweepProgress(
    phase: SweepPhase.pinging,
    done: 0,
    total: plan.total,
    found: 0,
  );
  final Completer<SweepOutcome> _result = Completer();

  /// Progress updates, one per address probed and one per phase change.
  /// The stream closes when the sweep ends. Listen straight after
  /// `SubnetSweeper.start` to see every event.
  Stream<SweepProgress> get progress => _progress.stream;

  /// The most recent progress.
  SweepProgress get latest => _latest;

  /// Completes with the outcome, or with the error that stopped the sweep
  /// (such as a `NetscanException` when ICMP is unavailable).
  Future<SweepOutcome> get result => _result.future;

  /// Whether [cancel] has been called.
  bool get isCancelled => _token.isCancelled;

  /// Stops the sweep: no new echo requests are sent, and enrichment is
  /// skipped. Requests already in flight finish. [result] then completes
  /// with the hosts found so far.
  void cancel() => _token.cancel();

  void _emit(SweepProgress progress) {
    _latest = progress;
    if (!_progress.isClosed) _progress.add(progress);
  }
}

/// Sweeps subnets for hosts that answer ICMP echo, then looks up their MAC
/// address, reverse-DNS hostname and OUI vendor.
///
/// MAC addresses come from ARP for hosts on the PC's own subnet. Hosts ARP
/// cannot resolve, such as hosts on routed subnets, are then asked about
/// through the [RemoteMacLookup] given to [start], in batches, one batch
/// at a time.
///
/// Sweeps need sign-off from the network and security team: an intrusion
/// detection system may flag them. The defaults are gentle: 32 pings in
/// flight and 50 echo requests per second.
final class SubnetSweeper {
  /// Creates a sweeper. Without [macResolver] or [localNetwork], MAC
  /// addresses are not looked up; without [reverseDns], hostnames are not;
  /// without [oui], vendors are not.
  SubnetSweeper({
    required this._pinger,
    this._macResolver,
    this._reverseDns,
    this._oui,
    this._localNetwork,
    Clock? clock,
    this._sleep = realSleep,
  }) : _clock = clock ?? const Clock();

  final Pinger _pinger;
  final MacResolver? _macResolver;
  final ReverseDnsResolver? _reverseDns;
  final OuiDatabase? _oui;
  final LocalNetworkInfo? _localNetwork;
  final Clock _clock;
  final Sleeper _sleep;

  /// Starts sweeping [subnets].
  ///
  /// Throws [SweepRefusedException] synchronously, before anything is
  /// sent, when the plan is refused (see [SweepPlan.of]), and
  /// [ArgumentError] for invalid [options].
  ///
  /// [remoteMacs], when given, is asked for the MAC addresses ARP did not
  /// find (see [SweepOutcome.remoteMacs]). A failed lookup never fails the
  /// sweep.
  SweepJob start(
    List<SubnetSpec> subnets, {
    SweepOptions options = const SweepOptions(),
    RemoteMacLookup? remoteMacs,
  }) {
    if (options.concurrency < 1) {
      throw ArgumentError.value(options.concurrency, 'concurrency');
    }
    if (options.attempts < 1) {
      throw ArgumentError.value(options.attempts, 'attempts');
    }
    if (options.packetsPerSecond.isNaN) {
      throw ArgumentError.value(options.packetsPerSecond, 'packetsPerSecond');
    }
    final plan = SweepPlan.of(
      subnets,
      allowLargeSubnets: options.allowLargeSubnets,
    );
    final job = SweepJob._(plan, CancelToken());
    // Run from a later event, so a caller that listens to job.progress
    // straight after start() sees every update.
    Timer.run(() {
      _run(job, options, remoteMacs).then(
        (outcome) {
          job._result.complete(outcome);
          job._progress.close();
        },
        onError: (Object error, StackTrace stack) {
          job._result.completeError(error, stack);
          job._progress.close();
        },
      );
    });
    return job;
  }

  Future<SweepOutcome> _run(
    SweepJob job,
    SweepOptions options,
    RemoteMacLookup? remoteMacs,
  ) async {
    final startedAt = _clock.now().toUtc();
    final token = job._token;
    final total = job.plan.total;
    final limiter = RateLimiter.perSecond(
      options.packetsPerSecond,
      clock: _clock,
      sleep: _sleep,
    );
    final found = <String, (PingResult, DateTime)>{};
    final probed = <String>{};
    var done = 0;

    await runBounded(job.plan.hosts, options.concurrency, (ip) async {
      PingResult? reply;
      for (var attempt = 0; attempt < options.attempts; attempt++) {
        await Future.any([limiter.acquire(), token.whenCancelled]);
        if (token.isCancelled) return;
        final result = await _pinger.ping(ip, timeout: options.timeout);
        if (result.reachable) {
          reply = result;
          break;
        }
      }
      done++;
      probed.add(ip);
      if (reply != null) found[ip] = (reply, _clock.now().toUtc());
      job._emit(
        SweepProgress(
          phase: SweepPhase.pinging,
          done: done,
          total: total,
          found: found.length,
        ),
      );
    }, cancel: token);

    final ordered = found.keys.toList()
      ..sort((a, b) => Ipv4.parse(a)!.compareTo(Ipv4.parse(b)!));

    if (token.isCancelled) {
      job._emit(
        SweepProgress(
          phase: SweepPhase.cancelled,
          done: done,
          total: total,
          found: found.length,
        ),
      );
      return SweepOutcome(
        results: [
          for (final ip in ordered)
            ScanResult(
              ip: ip,
              seenAt: found[ip]!.$2,
              roundTrip: found[ip]!.$1.roundTrip,
            ),
        ],
        cancelled: true,
        probed: done,
        total: total,
        startedAt: startedAt,
        finishedAt: _clock.now().toUtc(),
        subnets: job.plan.subnets,
        sweptSubnets: _fullyProbed(job.plan, probed),
      );
    }

    job._emit(
      SweepProgress(
        phase: SweepPhase.enriching,
        done: done,
        total: total,
        found: found.length,
      ),
    );
    final local = options.resolveMacAddresses && _macResolver != null
        ? await _orNull(() async => _localNetwork?.read())
        : null;
    final enriched = <String, ScanResult>{};
    await runBounded(ordered, options.concurrency, (ip) async {
      final (reply, seenAt) = found[ip]!;
      // A lookup that fails only loses that detail, never the sweep.
      final macFuture = local != null && local.isOnLink(ip)
          ? _orNull(() => _macResolver!.resolve(ip))
          : Future<String?>.value();
      final hostFuture = options.resolveHostnames && _reverseDns != null
          ? _orNull(() => _reverseDns.lookup(ip))
          : Future<String?>.value();
      final mac = MacAddress.normalize(await macFuture);
      final hostname = await hostFuture;
      enriched[ip] = ScanResult(
        ip: ip,
        mac: mac,
        hostname: hostname,
        ouiVendor: _oui?.lookup(mac),
        seenAt: seenAt,
        roundTrip: reply.roundTrip,
      );
    }, cancel: token);

    final report = options.resolveMacAddresses && !token.isCancelled
        ? await _remoteMacs(ordered, enriched, remoteMacs, options, token)
        : null;

    final cancelled = token.isCancelled;
    job._emit(
      SweepProgress(
        phase: cancelled ? SweepPhase.cancelled : SweepPhase.finished,
        done: done,
        total: total,
        found: found.length,
      ),
    );
    return SweepOutcome(
      results: [
        for (final ip in ordered)
          enriched[ip] ??
              ScanResult(
                ip: ip,
                seenAt: found[ip]!.$2,
                roundTrip: found[ip]!.$1.roundTrip,
              ),
      ],
      cancelled: cancelled,
      probed: done,
      total: total,
      startedAt: startedAt,
      finishedAt: _clock.now().toUtc(),
      subnets: job.plan.subnets,
      // Every address was probed; a cancel during enrichment only loses
      // details, so every subnet still counts as swept.
      sweptSubnets: job.plan.subnets,
      remoteMacs: report,
    );
  }

  /// Asks [lookup] for the MAC addresses of the hosts in [enriched] that
  /// have none, a batch at a time, and fills them in with their vendors.
  Future<RemoteMacReport> _remoteMacs(
    List<String> ordered,
    Map<String, ScanResult> enriched,
    RemoteMacLookup? lookup,
    SweepOptions options,
    CancelToken token,
  ) async {
    final missing = [
      for (final ip in ordered)
        if (enriched[ip] case final r? when r.mac == null) ip,
    ];
    if (missing.isEmpty) {
      return RemoteMacReport(
        state: RemoteMacState.notNeeded,
        source: lookup?.name,
      );
    }
    if (lookup == null) {
      return RemoteMacReport(
        state: RemoteMacState.notConfigured,
        needed: missing.length,
      );
    }
    final limit = options.maxRemoteMacLookups < 0
        ? 0
        : options.maxRemoteMacLookups;
    final toAsk = missing.take(limit).toList();
    final batchSize = lookup.batchSize < 1 ? 1 : lookup.batchSize;
    final found = <String>{};
    var asked = 0;
    RemoteMacReport report(RemoteMacState state, [String? error]) =>
        RemoteMacReport(
          state: state,
          source: lookup.name,
          needed: missing.length,
          asked: asked,
          found: found,
          error: error,
        );
    for (var i = 0; i < toAsk.length; i += batchSize) {
      if (token.isCancelled) return report(RemoteMacState.cancelled);
      final batch = toAsk.sublist(
        i,
        i + batchSize > toAsk.length ? toAsk.length : i + batchSize,
      );
      asked += batch.length;
      final Map<String, String> macs;
      try {
        final pending = lookup.lookup(batch)..ignore();
        await Future.any([pending, token.whenCancelled]);
        if (token.isCancelled) return report(RemoteMacState.cancelled);
        macs = await pending;
      } on Object catch (error) {
        return report(
          RemoteMacState.failed,
          error is NetscanException
              ? error.message
              : '${lookup.name} could not be read.',
        );
      }
      for (final ip in batch) {
        final mac = MacAddress.normalize(macs[ip]);
        final r = enriched[ip];
        if (mac == null || r == null) continue;
        enriched[ip] = ScanResult(
          ip: r.ip,
          mac: mac,
          hostname: r.hostname,
          ouiVendor: _oui?.lookup(mac),
          seenAt: r.seenAt,
          roundTrip: r.roundTrip,
        );
        found.add(ip);
      }
    }
    return report(
      toAsk.length < missing.length
          ? RemoteMacState.limited
          : RemoteMacState.complete,
    );
  }
}

/// The subnets of [plan] whose every host address is in [probed].
List<SubnetSpec> _fullyProbed(SweepPlan plan, Set<String> probed) {
  if (probed.length == plan.total) return plan.subnets;
  return [
    for (final subnet in plan.subnets)
      if (subnet.network?.hosts.every(probed.contains) ?? false) subnet,
  ];
}

/// Runs [lookup], turning any error into `null`.
Future<T?> _orNull<T>(Future<T?> Function() lookup) async {
  try {
    return await lookup();
  } on Object {
    return null;
  }
}
