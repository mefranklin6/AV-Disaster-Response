# adr_netscan

Finds and watches the AV devices on your subnets that no other source reports. It sweeps subnets with ping, records what answered as a **network baseline**, and then pings that baseline as the `ping` data source. Windows only in v1.

> Subnet sweeps can trip an intrusion detection system. Get sign-off from your network and security team before you sweep.

## Sweep

`SubnetSweeper` performs the following:

1. Plans the sweep with `SweepPlan.of`: every host address in each `SubnetSpec`, without network and broadcast addresses, each once. It refuses subnets larger than a /16, and anything larger than a /20 unless `SweepOptions.allowLargeSubnets` is set after the user confirms.
2. Pings each address with at most 32 pings in flight and at most 50 echo requests per second (both in `SweepOptions`).
3. Looks up each host that answered:
   - MAC address with ARP, for hosts on this PC's own subnet. For the others, from the `RemoteMacLookup` passed to `start` (the app uses NetDisco), for at most 512 hosts a sweep (`maxRemoteMacLookups`).
   - Hostname with reverse DNS.
   - Vendor from the MAC address with `OuiDatabase`.
4. Returns `ScanResult`s in address order.

`start` returns a `SweepJob` with a `progress` stream (done, total, found), a `result` future and `cancel()`. A cancelled sweep returns the hosts found so far, without lookups.

## Baselines

Pure functions over adr_core's `NetworkBaseline`:

| Function | What it does |
| --- | --- |
| `createBaseline` | Version 1 from a sweep. |
| `diffBaseline` | New, missing, changed-MAC, changed-hostname and unchanged hosts. Retired hosts are never missing. |
| `mergeScanIntoBaseline` | Moves `lastSeen` forward and fills gaps. Adds new hosts and adopts changed values only for the addresses the user accepted. |
| `acceptNewHosts`, `retireHosts`, `unretireHosts` | The user's decisions, each a new version. |
| `markCoverage` | Labels hosts another source already reports ("Covered by GVE"). Matches by MAC first, then by address when the MACs don't disagree. |

## Ping source

`createPingSource` returns a `DeviceSource` of kind `ping`. It pings the baseline hosts that are neither retired nor covered. For packet loss and local outages it does the following:

- A host is Offline only after 2 polls in a row without a reply (`missThreshold`). Until then it keeps its previous state, or Unknown.
- Before each poll it pings the default gateway. If the gateway is silent, or the PC has no network connection, every host is Unknown, never Offline, and the source reports Degraded.
- With no gateway to check, a poll where none of 3 or more hosts answers is treated the same way (`allSilentMinimumHosts`).
- If the gateway doesn't answer ping on your network, set `gatewayIp` to an address that does, such as a core switch.

Settings come from `SourceConfig.options`: `concurrency`, `packetsPerSecond`, `timeoutMs`, `missThreshold`, `gatewayIp`, `allSilentMinimumHosts` and `baselineId`. The source needs no secret.

## Vendor list

The IEEE MAC registry isn't bundled, because its redistribution terms are unconfirmed. `OuiDownloader` fetches it over HTTPS when the user asks. It checks the header, enforces a size limit and replaces the old file atomically. `OuiDatabase.loadFiles` reads MA-L (`oui.csv`) plus optional MA-M, MA-S and IAB files and matches the longest prefix. To download from the command line, see `tools/oui/README.md`.

## Platform code

Windows calls stay behind small interfaces, so macOS and Linux can add their own:

| Interface | Windows | Fallback |
| --- | --- | --- |
| `Pinger` | `WindowsIcmpPinger`: `IcmpSendEcho` through dart:ffi, in worker isolates | `ProcessPinger`: `ping -n 1 -w <ms>`, a reply only when the output has `TTL=` |
| `MacResolver` | `WindowsArpResolver`: `SendARP` | `NoMacResolver` |
| `LocalNetworkInfo` | `WindowsLocalNetworkInfo`: address and route tables | `DartIoLocalNetworkInfo` (no masks or gateways) |
| `ReverseDnsResolver` | `SystemReverseDns` (all platforms) | |

`createSystemPinger`, `createSystemMacResolver` and `createSystemLocalNetworkInfo` pick the right one. Native calls block, so they run in worker isolates and never on the UI isolate. No administrator rights are needed.

## Test

From this folder:

```sh
dart analyze
dart test
```

The tests use a fake pinger, a fake clock and a loopback HTTP server. `test/windows_native_test.dart` runs on Windows only. It pings 127.0.0.1 and a reserved documentation address through the real ICMP API, and reads the local address table. The ping source is tested against fakes only. It hasn't been run against a live campus subnet.
