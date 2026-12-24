import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';

/// Looks up the hostname of an IPv4 address (a PTR record).
abstract interface class ReverseDnsResolver {
  /// The hostname for [ip], without a trailing dot, or `null` when there is
  /// none or the lookup fails or times out. Never throws.
  Future<String?> lookup(String ip);
}

/// A [ReverseDnsResolver] using the operating system's resolver through
/// [InternetAddress.reverse].
final class SystemReverseDns implements ReverseDnsResolver {
  /// Creates a resolver that gives up after [timeout].
  const SystemReverseDns({this.timeout = const Duration(seconds: 2)});

  /// How long to wait for one lookup.
  final Duration timeout;

  @override
  Future<String?> lookup(String ip) async {
    final address = Ipv4.normalize(ip);
    if (address == null) return null;
    try {
      // The OS lookup keeps running after a timeout, on dart:io's thread
      // pool; its result is simply ignored.
      final result = await InternetAddress(
        address,
        type: InternetAddressType.IPv4,
      ).reverse().timeout(timeout);
      return cleanHostname(result.host, address);
    } on Object {
      return null;
    }
  }

  /// Trims [host] and its trailing dot. Returns `null` when it is empty or
  /// just repeats [ip], which some resolvers return when there is no PTR
  /// record.
  static String? cleanHostname(String host, String ip) {
    var name = host.trim();
    while (name.endsWith('.')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.isEmpty || name == ip || Ipv4.isValid(name)) return null;
    return name;
  }
}
