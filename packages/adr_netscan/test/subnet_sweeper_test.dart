import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

SubnetSpec subnet(String cidr) => SubnetSpec(cidr: cidr, label: cidr);

const fast = SweepOptions(packetsPerSecond: 0);

void main() {
  group('SweepPlan', () {
    test('skips network and broadcast addresses', () {
      final plan = SweepPlan.of([subnet('10.20.30.0/29')]);
      expect(plan.hosts, [
        '10.20.30.1',
        '10.20.30.2',
        '10.20.30.3',
        '10.20.30.4',
        '10.20.30.5',
        '10.20.30.6',
      ]);
    });

    test('probes overlapping subnets once', () {
      final plan = SweepPlan.of([
        subnet('10.20.30.0/24'),
        subnet('10.20.30.0/25'),
      ]);
      expect(plan.total, 254);
    });

    test('refuses more than a /20 unless confirmed', () {
      expect(SweepPlan.of([subnet('10.20.0.0/20')]).total, 4094);
      expect(
        () => SweepPlan.of([subnet('10.20.0.0/19')]),
        throwsA(
          isA<SweepRefusedException>().having(
            (e) => e.needsConfirmation,
            'needsConfirmation',
            isTrue,
          ),
        ),
      );
      expect(
        () => SweepPlan.of([
          subnet('10.20.0.0/21'),
          subnet('10.21.0.0/21'),
          subnet('10.22.0.0/21'),
        ]),
        throwsA(isA<SweepRefusedException>()),
        reason: 'three /21s add up to more than a /20',
      );
      final confirmed = SweepPlan.of([
        subnet('10.20.0.0/19'),
      ], allowLargeSubnets: true);
      expect(confirmed.total, 8190);
      expect(confirmed.needsConfirmation, isTrue);
      expect(SweepPlan.unchecked([subnet('10.20.0.0/19')]).total, 8190);
    });

    test('never sweeps more than a /16 or invalid subnets', () {
      expect(
        () => SweepPlan.of([subnet('10.0.0.0/15')], allowLargeSubnets: true),
        throwsA(
          isA<SweepRefusedException>().having(
            (e) => e.needsConfirmation,
            'needsConfirmation',
            isFalse,
          ),
        ),
      );
      expect(
        () => SweepPlan.of([subnet('10.20.300.0/24')]),
        throwsA(isA<SweepRefusedException>()),
      );
      expect(() => SweepPlan.of([]), throwsA(isA<SweepRefusedException>()));
    });
  });

  group('SubnetSweeper', () {
    test('finds hosts that answer, in address order', () async {
      final pinger = FakePinger(reachable: {'10.20.30.9', '10.20.30.2'});
      final job = SubnetSweeper(pinger: pinger)
          .start([subnet('10.20.30.0/28')], options: fast);
      final outcome = await job.result;
      expect(outcome.results.map((r) => r.ip), ['10.20.30.2', '10.20.30.9']);
      expect(outcome.results.first.roundTrip, const Duration(milliseconds: 3));
      expect(outcome.cancelled, isFalse);
      expect(outcome.probed, 14);
      expect(pinger.pinged.toSet(), hasLength(14));
    });

    test('records the subnets it swept', () async {
      final a = subnet('10.20.30.0/29');
      final b = subnet('10.20.31.0/29');
      final outcome = await SubnetSweeper(pinger: FakePinger())
          .start([a, b], options: fast)
          .result;
      expect(outcome.subnets, [a, b]);
      expect(outcome.sweptSubnets, [a, b]);
    });

    test('a cancelled sweep counts only the subnets it finished', () async {
      final first = subnet('10.20.30.0/29');
      final second = subnet('10.20.31.0/24');
      final job = SubnetSweeper(
        pinger: FakePinger(delay: const Duration(milliseconds: 1)),
      ).start([first, second], options: fast.copyWith(concurrency: 1));
      job.progress.listen((p) {
        // The six hosts of the first subnet, then a few of the second.
        if (p.phase == SweepPhase.pinging && p.done == 10) job.cancel();
      });
      final outcome = await job.result;
      expect(outcome.cancelled, isTrue);
      expect(outcome.subnets, [first, second]);
      expect(outcome.sweptSubnets, [first]);
    });

    test('a sweep cancelled before any subnet finished swept none', () async {
      final job =
          SubnetSweeper(
            pinger: FakePinger(delay: const Duration(milliseconds: 1)),
          ).start([
            subnet('10.20.30.0/24'),
          ], options: fast.copyWith(concurrency: 1));
      job.progress.listen((p) {
        if (p.phase == SweepPhase.pinging && p.done == 3) job.cancel();
      });
      final outcome = await job.result;
      expect(outcome.cancelled, isTrue);
      expect(outcome.sweptSubnets, isEmpty);
    });

    test('never exceeds the concurrency limit', () async {
      final pinger = FakePinger(delay: const Duration(milliseconds: 2));
      final outcome = await SubnetSweeper(pinger: pinger).start([
        subnet('10.20.30.0/26'),
      ], options: fast.copyWith(concurrency: 5)).result;
      expect(outcome.probed, 62);
      expect(pinger.maxInFlight, 5);
    });

    test('respects the packet rate (fake clock)', () async {
      final time = FakeTime();
      final pinger = FakePinger(clock: time.clock);
      final sweeper = SubnetSweeper(
        pinger: pinger,
        clock: time.clock,
        sleep: time.sleep,
      );
      final start = time.now;
      await sweeper.start(
        [subnet('10.20.30.0/27')],
        options: const SweepOptions(packetsPerSecond: 10, concurrency: 8),
      ).result;
      // 30 packets at 10 per second: the last leaves 2.9 s after the first.
      expect(time.now.difference(start), const Duration(milliseconds: 2900));
      expect(pinger.pingTimes, hasLength(30));
      final sorted = [...pinger.pingTimes]..sort();
      for (var i = 1; i < sorted.length; i++) {
        expect(
          sorted[i].difference(sorted[i - 1]),
          greaterThanOrEqualTo(const Duration(milliseconds: 100)),
          reason: 'packet $i left too soon after packet ${i - 1}',
        );
      }
    });

    test('respects the packet rate (real clock, loosely)', () async {
      final watch = Stopwatch()..start();
      await SubnetSweeper(pinger: FakePinger()).start([
        subnet('10.20.30.0/27'),
      ], options: const SweepOptions(packetsPerSecond: 200)).result;
      // 30 packets at 200 per second need at least 145 ms.
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(120));
    });

    test('retries a silent host only up to the attempt count', () async {
      final pinger = FakePinger(reachable: {'10.20.30.1'});
      await SubnetSweeper(pinger: pinger)
          .start([subnet('10.20.30.0/30')], options: fast.copyWith(attempts: 3))
          .result;
      // .1 answers at once; .2 is tried three times.
      expect(pinger.pinged.where((ip) => ip == '10.20.30.1'), hasLength(1));
      expect(pinger.pinged.where((ip) => ip == '10.20.30.2'), hasLength(3));
    });

    test('reports progress and finishes', () async {
      final pinger = FakePinger(reachable: {'10.20.30.3'});
      final job = SubnetSweeper(pinger: pinger)
          .start([subnet('10.20.30.0/29')], options: fast);
      final events = <SweepProgress>[];
      final sub = job.progress.listen(events.add);
      await job.result;
      await sub.asFuture<void>();
      final pinging = events.where((e) => e.phase == SweepPhase.pinging);
      expect(pinging.map((e) => e.done), [1, 2, 3, 4, 5, 6]);
      expect(pinging.every((e) => e.total == 6), isTrue);
      expect(events.last.phase, SweepPhase.finished);
      expect(events.last.found, 1);
      expect(events.last.fraction, 1);
      expect(events.any((e) => e.phase == SweepPhase.enriching), isTrue);
      expect(job.latest, events.last);
    });

    test('cancellation stops new pings and returns partial results', () async {
      final pinger = FakePinger(
        reachable: {'10.20.30.1', '10.20.30.200'},
        delay: const Duration(milliseconds: 2),
      );
      final mac = FakeMacResolver({});
      final job =
          SubnetSweeper(
            pinger: pinger,
            macResolver: mac,
            localNetwork: StaticLocalNetworkInfo(
              LocalNetwork(
                interfaces: [
                  LocalInterface(
                    address: '10.20.30.250',
                    subnet: Ipv4Cidr.tryParse('10.20.30.0/24'),
                  ),
                ],
              ),
            ),
          ).start([
            subnet('10.20.30.0/24'),
          ], options: fast.copyWith(concurrency: 2));
      late int doneAtCancel;
      job.progress.listen((p) {
        if (p.phase == SweepPhase.pinging && p.done == 10) {
          doneAtCancel = p.done;
          job.cancel();
        }
      });
      final outcome = await job.result;
      expect(outcome.cancelled, isTrue);
      expect(job.isCancelled, isTrue);
      expect(outcome.probed, lessThan(254));
      expect(pinger.pinged.length, lessThanOrEqualTo(doneAtCancel + 4));
      expect(outcome.results.map((r) => r.ip), ['10.20.30.1']);
      expect(job.latest.phase, SweepPhase.cancelled);
      expect(mac.asked, isEmpty, reason: 'enrichment is skipped');
    });

    test('enriches with MAC (same subnet only), hostname and vendor', () async {
      final pinger = FakePinger(reachable: {'10.20.30.2', '10.20.40.1'});
      final mac = FakeMacResolver({
        '10.20.30.2': '00-00-5a-12-34-56',
        '10.20.40.1': '00:05:A6:00:00:01',
      });
      final time = FakeTime();
      final sweeper = SubnetSweeper(
        pinger: pinger,
        macResolver: mac,
        reverseDns: FakeReverseDns({
          '10.20.30.2': 'sci-101-proj1.campus.example.edu',
        }),
        oui: OuiDatabase.fromCsv([sampleMaL]),
        localNetwork: StaticLocalNetworkInfo(
          LocalNetwork(
            interfaces: [
              LocalInterface(
                address: '10.20.30.5',
                subnet: Ipv4Cidr.tryParse('10.20.30.0/24'),
              ),
            ],
          ),
        ),
        clock: time.clock,
        sleep: time.sleep,
      );
      final outcome = await sweeper.start([
        subnet('10.20.30.0/29'),
        subnet('10.20.40.0/30'),
      ], options: fast).result;
      final byIp = {for (final r in outcome.results) r.ip: r};
      expect(byIp['10.20.30.2']!.mac, '00:00:5A:12:34:56');
      expect(byIp['10.20.30.2']!.ouiVendor, 'Example Networks Inc.');
      expect(byIp['10.20.30.2']!.hostname, 'sci-101-proj1.campus.example.edu');
      expect(byIp['10.20.30.2']!.seenAt, time.now);
      expect(byIp['10.20.30.2']!.seenAt.isUtc, isTrue);
      // Routed host: no ARP attempt, so no MAC or vendor.
      expect(byIp['10.20.40.1']!.mac, isNull);
      expect(byIp['10.20.40.1']!.ouiVendor, isNull);
      expect(mac.asked, ['10.20.30.2']);
    });

    test('a failing lookup loses that detail, not the sweep', () async {
      final pinger = FakePinger(reachable: {'10.20.30.2'});
      final outcome = await SubnetSweeper(
        pinger: pinger,
        macResolver: _ThrowingMacResolver(),
        reverseDns: _ThrowingReverseDns(),
        localNetwork: StaticLocalNetworkInfo(
          LocalNetwork(
            interfaces: [
              LocalInterface(
                address: '10.20.30.5',
                subnet: Ipv4Cidr.tryParse('10.20.30.0/24'),
              ),
            ],
          ),
        ),
      ).start([subnet('10.20.30.0/29')], options: fast).result;
      final result = outcome.results.single;
      expect(result.ip, '10.20.30.2');
      expect(result.mac, isNull);
      expect(result.hostname, isNull);
      expect(outcome.cancelled, isFalse);
    });

    group('remote MAC lookup', () {
      LocalNetworkInfo onLink() => StaticLocalNetworkInfo(
        LocalNetwork(
          interfaces: [
            LocalInterface(
              address: '10.20.30.5',
              subnet: Ipv4Cidr.tryParse('10.20.30.0/24'),
            ),
          ],
        ),
      );

      SubnetSweeper sweeper(Set<String> up, {Map<String, String>? arp}) =>
          SubnetSweeper(
            pinger: FakePinger(reachable: up),
            macResolver: FakeMacResolver(arp ?? {}),
            oui: OuiDatabase.fromCsv([sampleMaL]),
            localNetwork: onLink(),
          );

      test('asks only for hosts ARP did not resolve, and says so', () async {
        final remote = _FakeRemoteMacs({
          '10.20.40.1': '00-05-a6-00-00-01',
          '10.20.30.3': '00:00:5A:00:00:03',
        });
        final outcome =
            await sweeper(
                  {'10.20.30.2', '10.20.30.3', '10.20.40.1', '10.20.40.2'},
                  arp: {'10.20.30.2': '00:00:5A:12:34:56'},
                )
                .start(
                  [subnet('10.20.30.0/29'), subnet('10.20.40.0/30')],
                  options: fast,
                  remoteMacs: remote,
                )
                .result;
        final byIp = {for (final r in outcome.results) r.ip: r};
        // One batched lookup, for the three hosts ARP did not resolve.
        expect(remote.asked, [
          ['10.20.30.3', '10.20.40.1', '10.20.40.2'],
        ]);
        expect(byIp['10.20.30.2']!.mac, '00:00:5A:12:34:56');
        expect(byIp['10.20.40.1']!.mac, '00:05:A6:00:00:01');
        expect(byIp['10.20.40.1']!.ouiVendor, 'Sample AV Systems, Ltd.');
        expect(byIp['10.20.30.3']!.mac, '00:00:5A:00:00:03');
        expect(byIp['10.20.40.2']!.mac, isNull);
        final report = outcome.remoteMacs!;
        expect(report.state, RemoteMacState.complete);
        expect(report.source, 'Fake inventory');
        expect(report.needed, 3);
        expect(report.asked, 3);
        expect(report.found, {'10.20.30.3', '10.20.40.1'});
        expect(report.unknown, 1);
        expect(outcome.macFromRemote('10.20.40.1'), isTrue);
        expect(outcome.macFromRemote('10.20.30.2'), isFalse);
      });

      test('splits into batches and stops at the host limit', () async {
        final remote = _FakeRemoteMacs({}, batchSize: 2);
        final outcome =
            await sweeper({for (var n = 1; n <= 6; n++) '10.20.40.$n'})
                .start(
                  [subnet('10.20.40.0/29')],
                  options: fast.copyWith(maxRemoteMacLookups: 5),
                  remoteMacs: remote,
                )
                .result;
        expect(remote.asked, [
          ['10.20.40.1', '10.20.40.2'],
          ['10.20.40.3', '10.20.40.4'],
          ['10.20.40.5'],
        ]);
        expect(outcome.remoteMacs!.state, RemoteMacState.limited);
        expect(outcome.remoteMacs!.needed, 6);
        expect(outcome.remoteMacs!.asked, 5);
      });

      test('a failed lookup keeps earlier answers and the sweep', () async {
        final remote = _FakeRemoteMacs({
          '10.20.40.1': '00:05:A6:00:00:01',
        }, batchSize: 1)..failFrom = 1;
        final outcome = await sweeper({'10.20.40.1', '10.20.40.2'})
            .start([subnet('10.20.40.0/29')], options: fast, remoteMacs: remote)
            .result;
        expect(outcome.cancelled, isFalse);
        expect(outcome.results, hasLength(2));
        final report = outcome.remoteMacs!;
        expect(report.state, RemoteMacState.failed);
        expect(report.error, 'The inventory is down.');
        expect(report.found, {'10.20.40.1'});
        expect(report.unknown, 1);
      });

      test('an unexpected error gets a plain message', () async {
        final remote = _FakeRemoteMacs({})..failWith = StateError('boom');
        final outcome = await sweeper({'10.20.40.1'})
            .start([subnet('10.20.40.0/29')], options: fast, remoteMacs: remote)
            .result;
        expect(outcome.remoteMacs!.state, RemoteMacState.failed);
        expect(outcome.remoteMacs!.error, 'Fake inventory could not be read.');
      });

      test('without a lookup, routed hosts are reported unknown', () async {
        final outcome = await sweeper({'10.20.40.1'})
            .start([subnet('10.20.40.0/29')], options: fast)
            .result;
        expect(outcome.remoteMacs!.state, RemoteMacState.notConfigured);
        expect(outcome.remoteMacs!.source, isNull);
        expect(outcome.remoteMacs!.unknown, 1);
      });

      test('nothing is asked when ARP found every MAC', () async {
        final remote = _FakeRemoteMacs({});
        final outcome =
            await sweeper(
                  {'10.20.30.2'},
                  arp: {'10.20.30.2': '00:00:5A:12:34:56'},
                )
                .start(
                  [subnet('10.20.30.0/29')],
                  options: fast,
                  remoteMacs: remote,
                )
                .result;
        expect(remote.asked, isEmpty);
        expect(outcome.remoteMacs!.state, RemoteMacState.notNeeded);
      });

      test('nothing is asked when MAC lookups are off', () async {
        final remote = _FakeRemoteMacs({});
        final outcome = await sweeper({'10.20.40.1'})
            .start(
              [subnet('10.20.40.0/29')],
              options: fast.copyWith(resolveMacAddresses: false),
              remoteMacs: remote,
            )
            .result;
        expect(remote.asked, isEmpty);
        expect(outcome.remoteMacs, isNull);
      });

      test('a cancel during the lookup stops it', () async {
        final gate = Completer<void>();
        final remote = _FakeRemoteMacs({}, batchSize: 1)..gate = gate;
        final job = sweeper({
          '10.20.40.1',
          '10.20.40.2',
        }).start([subnet('10.20.40.0/29')], options: fast, remoteMacs: remote);
        while (remote.asked.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        job.cancel();
        final outcome = await job.result;
        gate.complete();
        expect(remote.asked, hasLength(1));
        expect(outcome.cancelled, isTrue);
        expect(outcome.remoteMacs!.state, RemoteMacState.cancelled);
        expect(outcome.sweptSubnets, hasLength(1));
      });

      test('a sweep cancelled while pinging asks nothing', () async {
        final remote = _FakeRemoteMacs({});
        final pinger = FakePinger(
          reachable: {'10.20.40.1'},
          delay: const Duration(milliseconds: 5),
        );
        final job = SubnetSweeper(pinger: pinger).start(
          [subnet('10.20.40.0/24')],
          options: const SweepOptions(packetsPerSecond: 0, concurrency: 1),
          remoteMacs: remote,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        job.cancel();
        final outcome = await job.result;
        expect(remote.asked, isEmpty);
        expect(outcome.remoteMacs, isNull);
      });
    });

    test('refuses a NaN packet rate before sending anything', () {
      final pinger = FakePinger();
      expect(
        () => SubnetSweeper(pinger: pinger).start([
          subnet('10.20.30.0/30'),
        ], options: const SweepOptions(packetsPerSecond: double.nan)),
        throwsArgumentError,
      );
      expect(pinger.pinged, isEmpty);
    });

    test('a pinger failure fails the sweep', () async {
      final pinger = FakePinger()
        ..error = NetscanException(
          'The Windows ping service could not be used.',
        );
      final job = SubnetSweeper(pinger: pinger)
          .start([subnet('10.20.30.0/30')], options: fast);
      final progressDone = job.progress.drain<void>().catchError((_) {});
      await expectLater(job.result, throwsA(isA<NetscanException>()));
      await progressDone;
    });

    test('refuses large sweeps synchronously', () {
      expect(
        () =>
            SubnetSweeper(pinger: FakePinger()).start([subnet('10.20.0.0/18')]),
        throwsA(isA<SweepRefusedException>()),
      );
    });
  });
}

class _ThrowingMacResolver implements MacResolver {
  @override
  Future<String?> resolve(String ip) async => throw StateError('arp failed');

  @override
  Future<void> close() async {}
}

class _ThrowingReverseDns implements ReverseDnsResolver {
  @override
  Future<String?> lookup(String ip) async => throw StateError('dns failed');
}

/// A remote MAC lookup that answers from [macs] and records each batch.
class _FakeRemoteMacs implements RemoteMacLookup {
  _FakeRemoteMacs(this.macs, {this.batchSize = 64});

  final Map<String, String> macs;

  @override
  final int batchSize;

  @override
  String get name => 'Fake inventory';

  final List<List<String>> asked = [];

  /// Batches from this index on fail with a [NetscanException].
  int? failFrom;

  /// When set, every lookup throws it.
  Object? failWith;

  /// When set, lookups wait for it.
  Completer<void>? gate;

  @override
  Future<Map<String, String>> lookup(List<String> ips) async {
    asked.add([...ips]);
    if (gate case final g?) await g.future;
    if (failWith case final e?) throw e;
    if (failFrom case final n? when asked.length > n) {
      throw NetscanException('The inventory is down.');
    }
    return {for (final ip in ips) ip: ?macs[ip]};
  }
}
