import 'dart:async';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:clock/clock.dart';

/// A [Pinger] whose answers the test controls, recording concurrency.
class FakePinger implements Pinger {
  FakePinger({
    Set<String> reachable = const {},
    this.delay = Duration.zero,
    this.clock,
  }) : reachable = {...reachable};

  /// Addresses that answer.
  Set<String> reachable;

  /// How long each ping takes, in real time.
  Duration delay;

  /// When set, the time of each ping is recorded from it.
  Clock? clock;

  /// When set, every ping throws it.
  Object? error;

  int inFlight = 0;
  int maxInFlight = 0;
  final List<String> pinged = [];
  final List<DateTime> pingTimes = [];
  bool closed = false;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    if (error case final e?) throw e;
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    pinged.add(ip);
    if (clock case final c?) pingTimes.add(c.now());
    try {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      } else {
        await Future<void>.value();
      }
      return reachable.contains(ip)
          ? PingResult(
              ip: ip,
              reachable: true,
              roundTrip: const Duration(milliseconds: 3),
            )
          : PingResult.unreachable(ip);
    } finally {
      inFlight--;
    }
  }

  @override
  Future<void> close() async => closed = true;
}

/// A controllable clock and matching [Sleeper]: sleeping moves the clock
/// forward to the end of the sleep, never backwards.
class FakeTime {
  FakeTime([DateTime? start]) : now = start ?? DateTime.utc(2026, 9, 14, 8);

  DateTime now;
  final List<Duration> sleeps = [];

  Clock get clock => Clock(() => now);

  Future<void> sleep(Duration duration) async {
    sleeps.add(duration);
    final target = now.add(duration);
    // Yield first, as a real timer would, so callers that reserve slots
    // together all see the same "now".
    await Future<void>.value();
    if (target.isAfter(now)) now = target;
  }

  void advance(Duration duration) => now = now.add(duration);
}

class FakeMacResolver implements MacResolver {
  FakeMacResolver(this.macs);
  final Map<String, String> macs;
  final List<String> asked = [];

  @override
  Future<String?> resolve(String ip) async {
    asked.add(ip);
    return macs[ip];
  }

  @override
  Future<void> close() async {}
}

class FakeReverseDns implements ReverseDnsResolver {
  FakeReverseDns(this.names);
  final Map<String, String> names;

  @override
  Future<String?> lookup(String ip) async => names[ip];
}

/// A small registry in the IEEE format, with fictional organizations.
const String sampleMaL =
    'Registry,Assignment,Organization Name,Organization Address\r\n'
    'MA-L,00005A,Example Networks Inc.,100 Example Way Springfield ZZ US 00000\r\n'
    'MA-L,0005A6,"Sample AV Systems, Ltd.","1 Sample Street, Exampletown ZZ"\r\n'
    'MA-L,70B3D5,IEEE Registration Authority,1 Registry Road Exampletown ZZ 00000\r\n'
    'MA-L,001122,Private,\r\n'
    'CID,0A1B2C,Some Company ID Holder,Nowhere\r\n'
    'MA-L,XYZ123,Bad Row Corp,Nowhere\r\n';

const String sampleMaM =
    'Registry,Assignment,Organization Name,Organization Address\r\n'
    'MA-M,70B3D5A,Example Sensors Ltd,1 Sample Street Exampletown ZZ 00000\r\n';

const String sampleMaS =
    'Registry,Assignment,Organization Name,Organization Address\r\n'
    'MA-S,70B3D5A12,"Tiny Projector Co., The",9 Example Road\r\n';
