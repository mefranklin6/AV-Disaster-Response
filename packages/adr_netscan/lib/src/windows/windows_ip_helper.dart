import 'dart:async';
import 'dart:isolate';

import 'package:adr_core/adr_core.dart';

import '../errors.dart';
import '../ping/pinger.dart';
import '../resolve/local_network.dart';
import '../resolve/mac_resolver.dart';
import '../util/isolate_pool.dart';
import 'iphlpapi.dart';

/// Whether the Windows IP Helper API can be loaded in this process.
bool ipHelperAvailable() {
  try {
    IpHelperApi.open();
    return true;
  } on Object {
    return false;
  }
}

// Per-isolate state of a worker: each worker isolate has its own copy.
IpHelperApi? _api;
int? _icmpHandle;

IpHelperApi _loadApi() => _api ??= IpHelperApi.open();

/// The worker handler. Requests are records:
/// `('ping', IPAddr, timeoutMs)` returns the round trip in ms or -1;
/// `('arp', IPAddr)` returns the MAC text or `null`.
Object? _handle(Object? request) {
  final api = _loadApi();
  switch (request) {
    case ('ping', int address, int timeoutMs):
      final handle = _icmpHandle ??= api.icmpOpen();
      if (handle == null) throw StateError('icmp-unavailable');
      return api.icmpEcho(handle, address, timeoutMs) ?? -1;
    case ('arp', int address):
      return api.sendArp(address);
  }
  throw ArgumentError('Unknown request');
}

void _cleanup() {
  final handle = _icmpHandle;
  if (handle != null) {
    _api?.icmpClose(handle);
    _icmpHandle = null;
  }
}

/// A [Pinger] that calls the Windows ICMP API (`IcmpSendEcho` in
/// `iphlpapi.dll`) through dart:ffi.
///
/// Each echo request blocks a worker isolate for up to its timeout, so the
/// pinger keeps a pool of up to [workers] isolates; the calling isolate
/// never blocks. Sending more pings at once than there are workers queues
/// them. No administrator rights are needed.
final class WindowsIcmpPinger implements Pinger {
  /// Creates a pinger with up to [workers] worker isolates.
  WindowsIcmpPinger({this.workers = 32})
    : _pool = IsolatePool(
        _handle,
        size: workers,
        cleanup: _cleanup,
        debugName: 'adr_netscan ICMP',
      );

  /// The largest number of pings in flight at once.
  final int workers;

  final IsolatePool _pool;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    final address = requireIpv4(ip);
    final timeoutMs = timeout.inMilliseconds.clamp(1, 60000);
    try {
      final rtt = await _pool
          .run(('ping', toIpAddr(address), timeoutMs))
          // Safety net in case a worker stalls; IcmpSendEcho has its own
          // timeout and normally returns first.
          .timeout(timeout + const Duration(seconds: 5));
      if (rtt is int && rtt >= 0) {
        return PingResult(
          ip: address,
          reachable: true,
          roundTrip: Duration(milliseconds: rtt),
        );
      }
      return PingResult.unreachable(address);
    } on TimeoutException {
      return PingResult.unreachable(address);
    } on IsolatePoolException {
      throw NetscanException('The Windows ping service could not be used.');
    }
  }

  @override
  Future<void> close() => _pool.close();
}

/// A [MacResolver] that calls the Windows `SendARP` function.
///
/// `SendARP` answers from the ARP cache, or sends an ARP request and waits
/// (about a second or more for a silent host), so it runs in a pool of
/// worker isolates. Only hosts on a directly attached subnet can answer.
final class WindowsArpResolver implements MacResolver {
  /// Creates a resolver with up to [workers] worker isolates.
  WindowsArpResolver({this.workers = 8})
    : _pool = IsolatePool(
        _handle,
        size: workers,
        cleanup: _cleanup,
        debugName: 'adr_netscan ARP',
      );

  /// The largest number of lookups in flight at once.
  final int workers;

  final IsolatePool _pool;

  @override
  Future<String?> resolve(String ip) async {
    final address = Ipv4.normalize(ip);
    if (address == null) return null;
    try {
      final mac = await _pool
          .run(('arp', toIpAddr(address)))
          .timeout(const Duration(seconds: 10));
      return MacAddress.normalize(mac is String ? mac : null);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> close() => _pool.close();
}

/// A [LocalNetworkInfo] that reads the Windows IPv4 address and route
/// tables (`GetIpAddrTable` and `GetIpForwardTable`).
final class WindowsLocalNetworkInfo implements LocalNetworkInfo {
  /// Creates the reader.
  const WindowsLocalNetworkInfo();

  @override
  Future<LocalNetwork> read() async {
    try {
      final (addresses, gateways) = await Isolate.run(_readTables);
      return LocalNetwork(
        interfaces: [
          for (final (address, mask) in addresses)
            if (isUsableLocalAddress(address))
              LocalInterface(
                address: address,
                subnet: _subnetFor(address, mask),
              ),
        ],
        defaultGateways: gateways,
      );
    } on Object {
      return LocalNetwork();
    }
  }

  static (List<(String, String)>, List<String>) _readTables() {
    final api = IpHelperApi.open();
    return (api.addressTable(), api.defaultGateways());
  }
}

/// The subnet of [address] with dotted-quad [mask], or `null` when the
/// mask is not a contiguous prefix.
Ipv4Cidr? _subnetFor(String address, String mask) {
  final value = Ipv4.parse(mask);
  if (value == null) return null;
  var prefix = 0;
  while (prefix < 32 && (value >> (31 - prefix)) & 1 == 1) {
    prefix++;
  }
  final contiguous = prefix == 0
      ? value == 0
      : value == (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
  if (!contiguous) return null;
  return Ipv4Cidr.tryParse('$address/$prefix');
}
