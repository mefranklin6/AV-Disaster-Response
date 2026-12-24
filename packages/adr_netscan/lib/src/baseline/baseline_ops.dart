/// Pure functions that build, compare, update and annotate network
/// baselines. Nothing here touches the network.
library;

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// Creates version 1 of a baseline from a sweep's [results].
///
/// Each address becomes one entry (if an address appears twice, the later
/// sighting wins and missing fields are filled from the other). Entries are
/// sorted by address. [now] becomes `createdAt`, in UTC.
NetworkBaseline createBaseline({
  required String id,
  String? label,
  required List<ScanResult> results,
  required List<SubnetSpec> subnets,
  required DateTime now,
}) {
  final byIp = <String, ScanResult>{};
  for (final result in results) {
    final ip = Ipv4.normalize(result.ip);
    if (ip == null) continue;
    final previous = byIp[ip];
    byIp[ip] = previous == null ? result : _combine(previous, result, ip);
  }
  final entries = [
    for (final MapEntry(key: ip, value: scan) in byIp.entries)
      BaselineEntry(
        ip: ip,
        mac: MacAddress.normalize(scan.mac),
        hostname: scan.hostname,
        ouiVendor: scan.ouiVendor,
        firstSeen: scan.seenAt.toUtc(),
        lastSeen: scan.seenAt.toUtc(),
      ),
  ];
  return NetworkBaseline(
    id: id,
    label: label,
    createdAt: now.toUtc(),
    subnets: subnets,
    entries: _sorted(entries),
  );
}

ScanResult _combine(ScanResult a, ScanResult b, String ip) {
  final (older, newer) = b.seenAt.isBefore(a.seenAt) ? (b, a) : (a, b);
  return ScanResult(
    ip: ip,
    mac: newer.mac ?? older.mac,
    hostname: newer.hostname ?? older.hostname,
    ouiVendor: newer.ouiVendor ?? older.ouiVendor,
    seenAt: newer.seenAt,
    roundTrip: newer.roundTrip ?? older.roundTrip,
  );
}

/// One baseline host whose MAC address or hostname differs in a new scan.
@immutable
final class BaselineChange {
  /// Creates a change record.
  const BaselineChange({
    required this.entry,
    required this.scan,
    required this.before,
    required this.after,
  });

  /// The baseline entry.
  final BaselineEntry entry;

  /// The new sighting.
  final ScanResult scan;

  /// The value in the baseline.
  final String before;

  /// The value in the new scan.
  final String after;

  @override
  bool operator ==(Object other) =>
      other is BaselineChange &&
      other.entry == entry &&
      other.scan == scan &&
      other.before == before &&
      other.after == after;

  @override
  int get hashCode => Object.hash(entry, scan, before, after);

  @override
  String toString() => 'BaselineChange(${entry.ip}: $before -> $after)';
}

/// How a new scan compares with a baseline.
@immutable
final class BaselineDiff {
  /// Creates a diff.
  BaselineDiff({
    List<ScanResult> newHosts = const [],
    List<BaselineEntry> missingHosts = const [],
    List<BaselineChange> changedMac = const [],
    List<BaselineChange> changedHostname = const [],
    List<BaselineEntry> unchanged = const [],
    List<BaselineEntry> retiredSeen = const [],
  }) : newHosts = List.unmodifiable(newHosts),
       missingHosts = List.unmodifiable(missingHosts),
       changedMac = List.unmodifiable(changedMac),
       changedHostname = List.unmodifiable(changedHostname),
       unchanged = List.unmodifiable(unchanged),
       retiredSeen = List.unmodifiable(retiredSeen);

  /// Hosts that answered but are not in the baseline. They join it only
  /// when the user accepts them (see [acceptNewHosts]).
  final List<ScanResult> newHosts;

  /// Tracked (not retired) baseline hosts, inside the swept subnets, that
  /// did not answer.
  final List<BaselineEntry> missingHosts;

  /// Tracked hosts that answered with a different MAC address. A MAC
  /// address appearing where the baseline had none is not a change.
  final List<BaselineChange> changedMac;

  /// Tracked hosts that answered with a different hostname (compared
  /// case-insensitively). A hostname appearing where the baseline had none
  /// is not a change.
  final List<BaselineChange> changedHostname;

  /// Tracked hosts that answered with no MAC or hostname change.
  final List<BaselineEntry> unchanged;

  /// Retired hosts that answered. They stay retired until the user
  /// un-retires them.
  final List<BaselineEntry> retiredSeen;

  /// Whether the scan matches the baseline exactly.
  bool get isClean =>
      newHosts.isEmpty &&
      missingHosts.isEmpty &&
      changedMac.isEmpty &&
      changedHostname.isEmpty;

  @override
  String toString() =>
      'BaselineDiff(${newHosts.length} new, ${missingHosts.length} missing, '
      '${changedMac.length} MAC changed, '
      '${changedHostname.length} hostname changed, '
      '${unchanged.length} unchanged)';
}

/// Compares [scan] with [baseline].
///
/// Only baseline hosts inside [sweptSubnets] can be missing, so a scan of
/// one building's subnet does not report the rest of campus as missing.
/// Pass the subnets the scan really covered (`SweepOutcome.sweptSubnets`);
/// an empty list means nothing was swept, so no host is missing.
///
/// Without [sweptSubnets] the scope is the baseline's own subnets, or every
/// host when the baseline lists none. Subnets with an invalid CIDR cover no
/// host.
BaselineDiff diffBaseline(
  NetworkBaseline baseline,
  List<ScanResult> scan, {
  List<SubnetSpec>? sweptSubnets,
}) {
  final seen = _scanByIp(scan);
  final scope = sweptSubnets ?? baseline.subnets;
  final networks = [for (final subnet in scope) ?subnet.network];
  // A baseline without subnets is compared everywhere. A scope of only
  // invalid CIDRs, or an explicitly empty swept list, covers none.
  final everyHost = sweptSubnets == null && scope.isEmpty;
  bool inScope(String ip) => everyHost || networks.any((n) => n.contains(ip));

  final known = <String>{};
  final missing = <BaselineEntry>[];
  final changedMac = <BaselineChange>[];
  final changedHostname = <BaselineChange>[];
  final unchanged = <BaselineEntry>[];
  final retiredSeen = <BaselineEntry>[];

  for (final entry in baseline.entries) {
    final ip = Ipv4.normalize(entry.ip) ?? entry.ip;
    known.add(ip);
    final hit = seen[ip];
    if (entry.retired) {
      if (hit != null) retiredSeen.add(entry);
      continue;
    }
    if (hit == null) {
      if (inScope(ip)) missing.add(entry);
      continue;
    }
    var changed = false;
    final oldMac = MacAddress.normalize(entry.mac);
    final newMac = MacAddress.normalize(hit.mac);
    if (oldMac != null && newMac != null && oldMac != newMac) {
      changedMac.add(
        BaselineChange(entry: entry, scan: hit, before: oldMac, after: newMac),
      );
      changed = true;
    }
    final oldName = _hostKey(entry.hostname);
    final newName = _hostKey(hit.hostname);
    if (oldName != null && newName != null && oldName != newName) {
      changedHostname.add(
        BaselineChange(
          entry: entry,
          scan: hit,
          before: entry.hostname!,
          after: hit.hostname!,
        ),
      );
      changed = true;
    }
    if (!changed) unchanged.add(entry);
  }

  return BaselineDiff(
    newHosts: [
      for (final MapEntry(key: ip, value: result) in seen.entries)
        if (!known.contains(ip)) result,
    ]..sort((a, b) => _ipCompare(a.ip, b.ip)),
    missingHosts: missing,
    changedMac: changedMac,
    changedHostname: changedHostname,
    unchanged: unchanged,
    retiredSeen: retiredSeen,
  );
}

/// Records [scan] in [baseline] and returns the next version.
///
/// For every baseline host that answered: `lastSeen` moves forward, and a
/// MAC address, hostname or vendor the baseline lacked is filled in. A
/// value that *differs* from the baseline is adopted only for addresses in
/// [acceptChangesFor]; otherwise the baseline keeps its value, so the
/// change keeps showing in [diffBaseline] until the user decides.
///
/// New hosts are added only for addresses in [acceptNew] (see also
/// [acceptNewHosts]). Retirement and coverage are kept. The version goes
/// up by one and `createdAt` becomes [now].
NetworkBaseline mergeScanIntoBaseline(
  NetworkBaseline baseline,
  List<ScanResult> scan, {
  required DateTime now,
  Set<String> acceptNew = const {},
  Set<String> acceptChangesFor = const {},
}) {
  final seen = _scanByIp(scan);
  final acceptedNew = _normalizeAll(acceptNew);
  final acceptedChanges = _normalizeAll(acceptChangesFor);
  final known = <String>{};
  final entries = <BaselineEntry>[];
  for (final entry in baseline.entries) {
    final ip = Ipv4.normalize(entry.ip) ?? entry.ip;
    known.add(ip);
    final hit = seen[ip];
    entries.add(
      hit == null
          ? entry
          : _update(entry, hit, adoptChanges: acceptedChanges.contains(ip)),
    );
  }
  for (final MapEntry(key: ip, value: result) in seen.entries) {
    if (!known.contains(ip) && acceptedNew.contains(ip)) {
      entries.add(_entryFromScan(ip, result));
    }
  }
  return baseline.copyWith(
    entries: _sorted(entries),
    createdAt: now.toUtc(),
    version: baseline.version + 1,
  );
}

/// Adds [hosts] (usually some of [BaselineDiff.newHosts] the user
/// accepted) to [baseline] and returns the next version. Addresses already
/// in the baseline are skipped.
NetworkBaseline acceptNewHosts(
  NetworkBaseline baseline,
  List<ScanResult> hosts, {
  required DateTime now,
}) => mergeScanIntoBaseline(
  baseline,
  hosts,
  now: now,
  acceptNew: {for (final host in hosts) host.ip},
);

/// Retires the hosts at [ips] at time [now] and returns the next version.
/// Retired hosts are not monitored or reported missing.
NetworkBaseline retireHosts(
  NetworkBaseline baseline,
  Iterable<String> ips, {
  required DateTime now,
}) {
  final wanted = _normalizeAll(ips);
  return baseline.copyWith(
    entries: [
      for (final entry in baseline.entries)
        wanted.contains(Ipv4.normalize(entry.ip) ?? entry.ip) && !entry.retired
            ? entry.retire(now.toUtc())
            : entry,
    ],
    createdAt: now.toUtc(),
    version: baseline.version + 1,
  );
}

/// Tracks the hosts at [ips] again and returns the next version.
NetworkBaseline unretireHosts(
  NetworkBaseline baseline,
  Iterable<String> ips, {
  required DateTime now,
}) {
  final wanted = _normalizeAll(ips);
  return baseline.copyWith(
    entries: [
      for (final entry in baseline.entries)
        wanted.contains(Ipv4.normalize(entry.ip) ?? entry.ip) && entry.retired
            ? entry.unretire()
            : entry,
    ],
    createdAt: now.toUtc(),
    version: baseline.version + 1,
  );
}

/// Kinds whose identities do not count as coverage by default.
///
/// A ping identity is this package's own. NetDisco reports the addresses of
/// every node on the network but not whether an AV device is working, so a
/// host NetDisco knows is still worth pinging.
const Set<SourceKind> defaultNonCoveringKinds = {
  SourceKind.ping,
  SourceKind.netdisco,
};

/// Marks which baseline hosts other sources already report, from those
/// sources' [identities], and returns a copy with each entry's
/// `coveredBySourceIds` recomputed. The version is unchanged: coverage is
/// derived state.
///
/// Matching is by MAC address first. An identity whose MAC differs from the
/// entry's is a different device even at the same address (the address
/// was reused), so an address match counts only when one side has no MAC.
/// Identities of [ignoreKinds] never count.
NetworkBaseline markCoverage(
  NetworkBaseline baseline,
  List<DeviceIdentity> identities, {
  Set<SourceKind> ignoreKinds = defaultNonCoveringKinds,
}) {
  final byMac = <String, Set<String>>{};
  final byIp = <String, List<DeviceIdentity>>{};
  for (final identity in identities) {
    if (ignoreKinds.contains(identity.kind)) continue;
    if (identity.macKey case final mac?) {
      (byMac[mac] ??= {}).add(identity.sourceId);
    }
    if (identity.ipKey case final ip?) {
      (byIp[ip] ??= []).add(identity);
    }
  }
  return baseline.copyWith(
    entries: [
      for (final entry in baseline.entries)
        entry.copyWith(coveredBySourceIds: _coverers(entry, byMac, byIp)),
    ],
  );
}

Set<String> _coverers(
  BaselineEntry entry,
  Map<String, Set<String>> byMac,
  Map<String, List<DeviceIdentity>> byIp,
) {
  final mac = MacAddress.normalize(entry.mac);
  final result = <String>{...?byMac[mac]};
  final ip = Ipv4.normalize(entry.ip);
  for (final identity in byIp[ip] ?? const <DeviceIdentity>[]) {
    final otherMac = identity.macKey;
    if (mac == null || otherMac == null || otherMac == mac) {
      result.add(identity.sourceId);
    }
  }
  return result;
}

/// The baseline hosts a ping source should watch: not retired and not
/// covered by another source.
List<BaselineEntry> monitoredEntries(NetworkBaseline baseline) => [
  for (final entry in baseline.entries)
    if (!entry.retired && !entry.isCovered) entry,
];

BaselineEntry _update(
  BaselineEntry entry,
  ScanResult hit, {
  required bool adoptChanges,
}) {
  final newMac = MacAddress.normalize(hit.mac);
  final oldMac = MacAddress.normalize(entry.mac);
  final macChanged = oldMac != null && newMac != null && oldMac != newMac;
  final takeMac = newMac != null && (oldMac == null || adoptChanges);
  final takeHost =
      hit.hostname != null && (entry.hostname == null || adoptChanges);
  // The vendor follows the MAC it was looked up from: an adopted new MAC
  // takes the scan's vendor, even none, so the old maker's name is not
  // left on different hardware.
  final replaceVendor = macChanged && adoptChanges;
  final takeVendor =
      hit.ouiVendor != null && (entry.ouiVendor == null || replaceVendor);
  final seen = hit.seenAt.toUtc();
  return entry.copyWith(
    mac: takeMac ? newMac : null,
    hostname: takeHost ? hit.hostname : null,
    ouiVendor: takeVendor ? hit.ouiVendor : null,
    clearOuiVendor: replaceVendor && hit.ouiVendor == null,
    lastSeen: seen.isAfter(entry.lastSeen) ? seen : null,
  );
}

BaselineEntry _entryFromScan(String ip, ScanResult scan) => BaselineEntry(
  ip: ip,
  mac: MacAddress.normalize(scan.mac),
  hostname: scan.hostname,
  ouiVendor: scan.ouiVendor,
  firstSeen: scan.seenAt.toUtc(),
  lastSeen: scan.seenAt.toUtc(),
);

Map<String, ScanResult> _scanByIp(List<ScanResult> scan) {
  final result = <String, ScanResult>{};
  for (final hit in scan) {
    final ip = Ipv4.normalize(hit.ip);
    if (ip == null) continue;
    final previous = result[ip];
    result[ip] = previous == null ? hit : _combine(previous, hit, ip);
  }
  return result;
}

Set<String> _normalizeAll(Iterable<String> ips) => {
  for (final ip in ips) Ipv4.normalize(ip) ?? ip,
};

String? _hostKey(String? hostname) {
  if (hostname == null) return null;
  var name = hostname.trim().toLowerCase();
  while (name.endsWith('.')) {
    name = name.substring(0, name.length - 1);
  }
  return name.isEmpty ? null : name;
}

int _ipCompare(String a, String b) =>
    (Ipv4.parse(a) ?? 0).compareTo(Ipv4.parse(b) ?? 0);

List<BaselineEntry> _sorted(List<BaselineEntry> entries) =>
    entries..sort((a, b) => _ipCompare(a.ip, b.ip));
