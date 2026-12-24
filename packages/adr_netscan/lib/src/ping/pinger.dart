import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// Sends one ICMP echo request and reports whether a reply came back.
///
/// Implementations are platform-specific (see `WindowsIcmpPinger` and
/// `ProcessPinger`) and never block the calling isolate.
abstract interface class Pinger {
  /// The timeout used when a caller does not give one.
  static const Duration defaultTimeout = Duration(milliseconds: 1000);

  /// Pings [ip] (dotted-quad IPv4) once and waits at most [timeout].
  ///
  /// Never throws for an unreachable or silent host; that is a
  /// [PingResult] with `reachable == false`. Throws [ArgumentError] when
  /// [ip] is not a valid IPv4 address, and a `NetscanException` when
  /// pinging is not possible on this PC at all.
  Future<PingResult> ping(String ip, {Duration timeout = defaultTimeout});

  /// Releases worker isolates and handles. The pinger is unusable
  /// afterwards.
  Future<void> close();
}

/// The outcome of one ping.
@immutable
final class PingResult {
  /// Creates a result.
  const PingResult({required this.ip, required this.reachable, this.roundTrip});

  /// A result for a host that did not answer.
  const PingResult.unreachable(this.ip) : reachable = false, roundTrip = null;

  /// The address pinged, in canonical dotted-quad form.
  final String ip;

  /// Whether an echo reply came back from [ip] within the timeout.
  final bool reachable;

  /// Round-trip time of the reply, when [reachable] and the platform
  /// reports it.
  final Duration? roundTrip;

  @override
  bool operator ==(Object other) =>
      other is PingResult &&
      other.ip == ip &&
      other.reachable == reachable &&
      other.roundTrip == roundTrip;

  @override
  int get hashCode => Object.hash(ip, reachable, roundTrip);

  @override
  String toString() => reachable
      ? 'PingResult($ip, reachable, ${roundTrip?.inMilliseconds} ms)'
      : 'PingResult($ip, no reply)';
}

/// Returns the canonical form of [ip], or throws [ArgumentError].
String requireIpv4(String ip) {
  final normalized = Ipv4.normalize(ip);
  if (normalized == null) {
    throw ArgumentError.value(ip, 'ip', 'Not a valid IPv4 address');
  }
  return normalized;
}
