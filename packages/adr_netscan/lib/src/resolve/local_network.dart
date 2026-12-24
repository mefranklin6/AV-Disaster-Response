import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// One IPv4 address of this PC and the subnet it is on.
@immutable
final class LocalInterface {
  /// Creates an interface record.
  const LocalInterface({required this.address, required this.subnet});

  /// The PC's address, dotted-quad.
  final String address;

  /// The directly attached subnet, or `null` when the platform does not
  /// report the mask.
  final Ipv4Cidr? subnet;

  @override
  bool operator ==(Object other) =>
      other is LocalInterface &&
      other.address == address &&
      other.subnet == subnet;

  @override
  int get hashCode => Object.hash(address, subnet);

  @override
  String toString() => 'LocalInterface($address, $subnet)';
}

/// What this PC's own network connection looks like at one moment.
@immutable
final class LocalNetwork {
  /// Creates a record.
  LocalNetwork({
    List<LocalInterface> interfaces = const [],
    List<String> defaultGateways = const [],
  }) : interfaces = List.unmodifiable(interfaces),
       defaultGateways = List.unmodifiable(defaultGateways);

  /// Connected IPv4 interfaces, excluding loopback and link-local
  /// (`169.254.0.0/16`) addresses.
  final List<LocalInterface> interfaces;

  /// Next hops of the IPv4 default routes, preferred first. Empty when the
  /// platform does not report them.
  final List<String> defaultGateways;

  /// Whether the PC has at least one usable IPv4 address.
  bool get isConnected => interfaces.isNotEmpty;

  /// Whether [ip] is on a directly attached subnet, so its MAC address can
  /// be read with ARP.
  bool isOnLink(String ip) =>
      interfaces.any((i) => i.subnet != null && i.subnet!.contains(ip));

  @override
  String toString() =>
      'LocalNetwork(${interfaces.length} interfaces, '
      'gateways: ${defaultGateways.join(', ')})';
}

/// Reads this PC's [LocalNetwork].
abstract interface class LocalNetworkInfo {
  /// The current local network. Never throws; on failure it returns what it
  /// could read, possibly an empty [LocalNetwork].
  Future<LocalNetwork> read();
}

/// A fixed [LocalNetworkInfo], for tests and for platforms without a
/// native implementation.
final class StaticLocalNetworkInfo implements LocalNetworkInfo {
  /// Always returns [network].
  const StaticLocalNetworkInfo(this.network);

  /// The network returned by [read].
  final LocalNetwork network;

  @override
  Future<LocalNetwork> read() async => network;
}

/// A portable [LocalNetworkInfo] using [NetworkInterface.list]. It knows
/// addresses but not masks or gateways, so [LocalNetwork.isOnLink] is
/// always false and [LocalNetwork.defaultGateways] is empty.
final class DartIoLocalNetworkInfo implements LocalNetworkInfo {
  /// Creates the reader.
  const DartIoLocalNetworkInfo();

  @override
  Future<LocalNetwork> read() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      return LocalNetwork(
        interfaces: [
          for (final nic in interfaces)
            for (final address in nic.addresses)
              if (isUsableLocalAddress(address.address))
                LocalInterface(address: address.address, subnet: null),
        ],
      );
    } on Object {
      return LocalNetwork();
    }
  }
}

/// Whether [ip] is a usable local IPv4 address: valid, not unspecified,
/// loopback or link-local.
bool isUsableLocalAddress(String ip) {
  final value = Ipv4.parse(ip);
  if (value == null || value == 0) return false;
  final first = value >> 24;
  if (first == 127) return false;
  if (value >> 16 == 0xA9FE) return false; // 169.254.0.0/16
  return true;
}
