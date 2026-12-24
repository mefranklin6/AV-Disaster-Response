/// Network baseline scanning for AV-Disaster-Response: rate-limited ICMP
/// sweeps, reverse DNS, MAC lookup, IEEE OUI vendor lookup, network
/// baselines and the ping [DeviceSource]. Windows in v1.
///
/// It provides the following:
/// 1. [Pinger], with [WindowsIcmpPinger] (ICMP API through dart:ffi, in
///    worker isolates) and [ProcessPinger] (the `ping` command) as a
///    fallback. [createSystemPinger] picks one.
/// 2. [MacResolver] ([WindowsArpResolver]), [ReverseDnsResolver] and
///    [LocalNetworkInfo] for this PC's own subnets and gateway, and
///    [RemoteMacLookup] for MAC addresses of routed hosts (NetDisco).
/// 3. [OuiDatabase] and [OuiDownloader] for MAC vendor names.
/// 4. [SubnetSweeper], which sweeps [SubnetSpec]s into [ScanResult]s.
/// 5. Baseline functions: [createBaseline], [diffBaseline],
///    [mergeScanIntoBaseline], [markCoverage] and friends.
/// 6. [PingSource] ([createPingSource]), which monitors a baseline.
library;

import 'package:adr_core/adr_core.dart';

import 'src/baseline/baseline_ops.dart';
import 'src/oui/oui_database.dart';
import 'src/oui/oui_downloader.dart';
import 'src/ping/pinger.dart';
import 'src/ping/process_pinger.dart';
import 'src/platform.dart';
import 'src/resolve/local_network.dart';
import 'src/resolve/mac_resolver.dart';
import 'src/resolve/remote_mac_lookup.dart';
import 'src/resolve/reverse_dns.dart';
import 'src/source/ping_source.dart';
import 'src/sweep/subnet_sweeper.dart';
import 'src/windows/windows_ip_helper.dart';

export 'src/baseline/baseline_ops.dart';
export 'src/errors.dart';
export 'src/oui/oui_database.dart';
export 'src/oui/oui_downloader.dart';
export 'src/ping/pinger.dart' show Pinger, PingResult;
export 'src/ping/process_pinger.dart';
export 'src/platform.dart';
export 'src/resolve/local_network.dart';
export 'src/resolve/mac_resolver.dart';
export 'src/resolve/remote_mac_lookup.dart';
export 'src/resolve/reverse_dns.dart';
export 'src/source/ping_source.dart';
export 'src/sweep/pacing.dart'
    show CancelToken, RateLimiter, Sleeper, realSleep;
export 'src/sweep/subnet_sweeper.dart';
export 'src/windows/windows_ip_helper.dart'
    show WindowsArpResolver, WindowsIcmpPinger, WindowsLocalNetworkInfo;
