import 'package:meta/meta.dart';

/// Finds the MAC addresses of hosts that this PC's ARP table cannot see,
/// such as hosts on routed subnets, from a system that already knows them
/// (NetDisco in the app). Implementations only read.
abstract interface class RemoteMacLookup {
  /// The system's name for the screen, such as `NetDisco`.
  String get name;

  /// The most addresses one [lookup] call accepts. At least 1.
  int get batchSize;

  /// MAC addresses by IPv4 address, for those of [ips] the system knows.
  /// Addresses it does not know are left out. Throws when the system
  /// cannot be read.
  Future<Map<String, String>> lookup(List<String> ips);
}

/// How the MAC lookup through a [RemoteMacLookup] went for one sweep.
enum RemoteMacState {
  /// Every host that answered got its MAC address from ARP, so nothing
  /// was asked.
  notNeeded,

  /// No [RemoteMacLookup] was given, so hosts that ARP could not resolve
  /// (such as hosts on routed subnets) have no MAC address.
  notConfigured,

  /// Every host without a MAC address was asked about.
  complete,

  /// The host limit was reached; the rest were not asked about.
  limited,

  /// A lookup failed. Hosts asked about before it keep their answers;
  /// the rest have no MAC address.
  failed,

  /// The sweep was cancelled during the lookup.
  cancelled,
}

/// The MAC lookup through a [RemoteMacLookup] for one sweep: what was asked
/// and which MAC addresses came from it.
@immutable
final class RemoteMacReport {
  /// Creates a report.
  RemoteMacReport({
    required this.state,
    this.source,
    this.needed = 0,
    this.asked = 0,
    Set<String> found = const {},
    this.error,
  }) : found = Set.unmodifiable(found);

  /// How it went.
  final RemoteMacState state;

  /// The name of the system asked (`RemoteMacLookup.name`), or null when
  /// none was set up.
  final String? source;

  /// Hosts that answered but had no MAC address from ARP.
  final int needed;

  /// Hosts asked about.
  final int asked;

  /// The IP addresses whose MAC address came from [source].
  final Set<String> found;

  /// Why the lookup failed, in plain language, when [state] is
  /// [RemoteMacState.failed].
  final String? error;

  /// Hosts still without a MAC address after the lookup.
  int get unknown => needed - found.length;

  @override
  String toString() =>
      'RemoteMacReport(${state.name}, ${found.length} of $needed found)';
}
