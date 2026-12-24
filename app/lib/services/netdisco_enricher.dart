import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart'
    show NetscanException, RemoteMacLookup;
import 'package:adr_sources/adr_sources.dart';
import 'package:clock/clock.dart';

import 'monitor_service.dart';

/// A source that can resolve addresses to identities on request, such as
/// NetDisco. Test doubles implement this; [NetdiscoSource] is used
/// directly.
abstract interface class AddressLookup {
  /// Identities for [ips] and [macs]; see `NetdiscoSource.lookup`.
  Future<List<DeviceIdentity>> lookup({
    Iterable<String> ips = const [],
    Iterable<String> macs = const [],
  });
}

/// The lookup function of a NetDisco source.
typedef AddressLookupFunction = Future<List<DeviceIdentity>> Function({
  Iterable<String> ips,
  Iterable<String> macs,
});

/// The lookup of [source], or null when it cannot look addresses up.
AddressLookupFunction? addressLookupOf(DeviceSource source) => switch (source) {
  NetdiscoSource() => source.lookup,
  AddressLookup() => (source as AddressLookup).lookup,
  _ => null,
};

/// The first enabled NetDisco source of [monitor] that can look addresses
/// up and whose sign-in has not failed ([health], default the monitor's
/// latest), with its source ID; or null when there is none.
({String id, AddressLookupFunction lookup})? netdiscoLookupIn(
  MonitorService monitor, {
  Map<String, SourceHealth>? health,
}) {
  final known = health ?? monitor.latest?.health ?? const {};
  for (final MapEntry(key: id, value: source) in monitor.sources.entries) {
    if (source.kind != SourceKind.netdisco) continue;
    if (known[id]?.status == SourceStatus.authFailed) continue;
    final lookup = addressLookupOf(source);
    if (lookup != null) return (id: id, lookup: lookup);
  }
  return null;
}

/// NetDisco as a sweep's [RemoteMacLookup]: the MAC addresses of hosts this
/// computer's ARP table cannot see, such as hosts on routed subnets, from
/// NetDisco's ARP data. It uses the same read-only node search as
/// [NetdiscoEnricher], [NetdiscoOptions.maxLookupItems] addresses at a
/// time.
final class NetdiscoMacLookup implements RemoteMacLookup {
  /// Creates the lookup over [lookup], shown to the commander as [name].
  NetdiscoMacLookup(this._lookup, {this.name = 'NetDisco'});

  /// The lookup over [monitor]'s NetDisco source (see [netdiscoLookupIn]),
  /// named by its label in [config]; or null when NetDisco is not set up,
  /// is turned off or refused the sign-in.
  static NetdiscoMacLookup? of(MonitorService monitor, AppConfig config) {
    final found = netdiscoLookupIn(monitor);
    if (found == null) return null;
    return NetdiscoMacLookup(
      found.lookup,
      name: config.sourceById(found.id)?.label ?? 'NetDisco',
    );
  }

  final AddressLookupFunction _lookup;

  @override
  final String name;

  @override
  int get batchSize => NetdiscoOptions.maxLookupItems;

  @override
  Future<Map<String, String>> lookup(List<String> ips) async {
    final List<DeviceIdentity> found;
    try {
      found = await _lookup(ips: ips);
    } on SourceAuthException {
      throw NetscanException('$name refused the sign-in.');
    } on Object {
      // The source's own message can name hosts or paths; the screen only
      // needs to know the lookup failed.
      throw NetscanException('$name could not be reached.');
    }
    final asked = ips.toSet();
    final macs = <String, String>{};
    for (final identity in found) {
      final ip = identity.ipKey;
      final mac = identity.macKey;
      if (ip == null || mac == null || !asked.contains(ip)) continue;
      macs.putIfAbsent(ip, () => mac);
    }
    return macs;
  }
}

/// Fills in MAC addresses and switch ports from NetDisco for devices that
/// other sources report by IP only.
///
/// After each monitor update it looks for devices with an IP address and no
/// MAC, whose IPs it has not asked about within [retryAfter], and asks the
/// NetDisco source about them, up to `NetdiscoOptions.maxLookupItems` at a
/// time and one request at a time.
///
/// Each identity NetDisco returns is linked to the device that asked, with
/// a cross-reference (`xref.<sourceId>` = that identity's native ID; see
/// `CrossReference`), and handed to [MonitorService.addEnrichment]. The
/// merger then joins them by that explicit link, which an IP alone never
/// does.
final class NetdiscoEnricher {
  /// Creates an enricher over [monitor]. Call [start].
  NetdiscoEnricher({
    required this._monitor,
    Clock? clock,
    this.retryAfter = const Duration(hours: 6),
    this.retryAfterFailure = const Duration(minutes: 15),
  }) : _clock = clock ?? const Clock();

  final MonitorService _monitor;
  final Clock _clock;

  /// How long an IP is not asked about again after a lookup.
  final Duration retryAfter;

  /// How long an IP waits after a lookup that failed (NetDisco down or
  /// refusing), so a short outage does not delay enrichment for hours.
  final Duration retryAfterFailure;

  final Map<String, DateTime> _asked = {};
  StreamSubscription<MonitorSnapshot>? _sub;
  bool _busy = false;
  int _lookups = 0;

  /// Lookups made so far (for the status board and tests).
  int get lookups => _lookups;

  /// Starts watching monitor updates.
  void start() {
    _sub ??= _monitor.snapshots.listen((s) => unawaited(_maybeLookUp(s)));
  }

  Future<void> _maybeLookUp(MonitorSnapshot snapshot) async {
    if (_busy || snapshot.monitoringPaused) return;
    final found = netdiscoLookupIn(_monitor, health: snapshot.health);
    if (found == null) return;
    final (id: netdiscoId, :lookup) = found;

    final now = _clock.now();
    // IP -> the identity that reported it (first by key, for stability).
    final askers = <String, DeviceIdentity>{};
    for (final device in snapshot.devices) {
      if (device.retired || device.macs.isNotEmpty) continue;
      final ids = [
        for (final i in device.identities)
          if (i.sourceId != netdiscoId && i.ipKey != null) i,
      ]..sort((a, b) => a.key.compareTo(b.key));
      for (final identity in ids) {
        final ip = identity.ipKey!;
        final last = _asked[ip];
        if (last != null && now.difference(last) < retryAfter) continue;
        askers.putIfAbsent(ip, () => identity);
      }
    }
    if (askers.isEmpty) return;

    _busy = true;
    try {
      final ips = askers.keys.take(NetdiscoOptions.maxLookupItems).toList();
      for (final ip in ips) {
        _asked[ip] = now;
      }
      _lookups++;
      final found = await lookup(ips: ips);
      final linked = <DeviceIdentity>[];
      for (final identity in found) {
        final asker = askers[identity.ipKey];
        if (asker == null) continue;
        linked.add(
          identity.copyWith(
            extra: {
              ...identity.extra,
              CrossReference.keyFor(asker.sourceId): asker.nativeId,
            },
          ),
        );
      }
      if (linked.isNotEmpty) _monitor.addEnrichment(netdiscoId, linked);
    } on Object {
      // The source's own polls report its health. Ask again after
      // [retryAfterFailure] rather than [retryAfter].
      final retryAt = now.subtract(retryAfter).add(retryAfterFailure);
      for (final ip in askers.keys.take(NetdiscoOptions.maxLookupItems)) {
        _asked[ip] = retryAt;
      }
    } finally {
      _busy = false;
    }
  }

  /// Stops watching.
  Future<void> dispose() async => unawaited(_sub?.cancel());
}
