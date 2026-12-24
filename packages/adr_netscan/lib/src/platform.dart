import 'dart:io';

import 'ping/pinger.dart';
import 'ping/process_pinger.dart';
import 'resolve/local_network.dart';
import 'resolve/mac_resolver.dart';
import 'windows/windows_ip_helper.dart';

/// Returns the best [Pinger] for this platform.
///
/// On Windows this is [WindowsIcmpPinger] with up to [workers] pings in
/// flight, or [ProcessPinger] when the ICMP API cannot be loaded. Other
/// platforms are not supported in v1 and get an [UnsupportedError].
Pinger createSystemPinger({int workers = 32}) {
  if (!Platform.isWindows) {
    throw UnsupportedError('Network scanning supports Windows only.');
  }
  return ipHelperAvailable()
      ? WindowsIcmpPinger(workers: workers)
      : ProcessPinger();
}

/// Returns the best [MacResolver] for this platform: [WindowsArpResolver]
/// on Windows, otherwise [NoMacResolver].
MacResolver createSystemMacResolver({int workers = 8}) =>
    Platform.isWindows && ipHelperAvailable()
    ? WindowsArpResolver(workers: workers)
    : const NoMacResolver();

/// Returns the best [LocalNetworkInfo] for this platform:
/// [WindowsLocalNetworkInfo] on Windows, otherwise
/// [DartIoLocalNetworkInfo], which knows addresses but not subnets.
LocalNetworkInfo createSystemLocalNetworkInfo() =>
    Platform.isWindows && ipHelperAvailable()
    ? const WindowsLocalNetworkInfo()
    : const DartIoLocalNetworkInfo();
