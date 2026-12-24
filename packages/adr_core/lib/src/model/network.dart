import 'package:meta/meta.dart';

import 'codec.dart';
import 'net_address.dart';
import 'validation.dart';

/// A subnet the user has chosen to sweep.
@immutable
final class SubnetSpec {
  /// Creates a subnet spec.
  const SubnetSpec({required this.cidr, required this.label, this.buildingId});

  /// Decodes a spec written by [toJson].
  factory SubnetSpec.fromJson(Object? json) {
    final map = asJsonMap(json, 'subnet');
    return SubnetSpec(
      cidr: readString(map, 'cidr'),
      label: readString(map, 'label'),
      buildingId: readOptString(map, 'buildingId'),
    );
  }

  /// The network in CIDR notation, such as `10.20.30.0/24`.
  final String cidr;

  /// Name shown to the user, such as "Science AV VLAN".
  final String label;

  /// The building this subnet serves, when it serves one.
  final String? buildingId;

  /// [cidr] parsed, or `null` when it is invalid.
  Ipv4Cidr? get network => Ipv4Cidr.tryParse(cidr);

  /// Checks the CIDR is valid and not larger than a /16.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    final parsed = network;
    issues.check(parsed != null, 'cidr', 'Not a valid IPv4 CIDR.');
    if (parsed != null) {
      issues.check(
        parsed.prefixLength >= 16,
        'cidr',
        'Subnets larger than /16 are not swept.',
      );
    }
    return issues;
  }

  /// Encodes this spec as JSON.
  JsonMap toJson() => {'cidr': cidr, 'label': label, 'buildingId': ?buildingId};

  @override
  bool operator ==(Object other) =>
      other is SubnetSpec &&
      other.cidr == cidr &&
      other.label == label &&
      other.buildingId == buildingId;

  @override
  int get hashCode => Object.hash(cidr, label, buildingId);

  @override
  String toString() => 'SubnetSpec($cidr, $label)';
}

/// One host that answered during a sweep.
@immutable
final class ScanResult {
  /// Creates a scan result.
  const ScanResult({
    required this.ip,
    this.mac,
    this.hostname,
    this.ouiVendor,
    required this.seenAt,
    this.roundTrip,
  });

  /// Decodes a result written by [toJson].
  factory ScanResult.fromJson(Object? json) {
    final map = asJsonMap(json, 'scanResult');
    final rttMicros = readOptInt(map, 'roundTripMicros');
    final rttMs = readOptInt(map, 'roundTripMs');
    return ScanResult(
      ip: readString(map, 'ip'),
      mac: readOptString(map, 'mac'),
      hostname: readOptString(map, 'hostname'),
      ouiVendor: readOptString(map, 'ouiVendor'),
      seenAt: readDate(map, 'seenAt'),
      roundTrip: rttMicros != null
          ? Duration(microseconds: rttMicros)
          : rttMs == null
          ? null
          : Duration(milliseconds: rttMs),
    );
  }

  /// IPv4 address, in canonical dotted-quad form.
  final String ip;

  /// Normalized MAC address, from local ARP or NetDisco.
  final String? mac;

  /// Reverse-DNS hostname.
  final String? hostname;

  /// Vendor from the IEEE OUI list.
  final String? ouiVendor;

  /// When the host answered.
  final DateTime seenAt;

  /// Ping round-trip time.
  final Duration? roundTrip;

  /// Encodes this result as JSON. The round trip is stored in whole
  /// microseconds (`roundTripMicros`) so it decodes to an equal value;
  /// `roundTripMs` is also accepted when reading.
  JsonMap toJson() => {
    'ip': ip,
    'mac': ?mac,
    'hostname': ?hostname,
    'ouiVendor': ?ouiVendor,
    'seenAt': encodeDate(seenAt),
    'roundTripMicros': ?roundTrip?.inMicroseconds,
  };

  @override
  bool operator ==(Object other) =>
      other is ScanResult &&
      other.ip == ip &&
      other.mac == mac &&
      other.hostname == hostname &&
      other.ouiVendor == ouiVendor &&
      sameMoment(other.seenAt, seenAt) &&
      other.roundTrip == roundTrip;

  @override
  int get hashCode =>
      Object.hash(ip, mac, hostname, ouiVendor, momentHash(seenAt), roundTrip);

  @override
  String toString() => 'ScanResult($ip)';
}

/// One host in a saved network baseline.
@immutable
final class BaselineEntry {
  /// Creates an entry.
  BaselineEntry({
    required this.ip,
    this.mac,
    this.hostname,
    this.ouiVendor,
    required this.firstSeen,
    required this.lastSeen,
    this.retired = false,
    this.retiredAt,
    Set<String> coveredBySourceIds = const {},
  }) : coveredBySourceIds = Set.unmodifiable(coveredBySourceIds);

  /// Starts an entry from a host's first sighting.
  factory BaselineEntry.fromScan(ScanResult scan) => BaselineEntry(
    ip: scan.ip,
    mac: scan.mac,
    hostname: scan.hostname,
    ouiVendor: scan.ouiVendor,
    firstSeen: scan.seenAt,
    lastSeen: scan.seenAt,
  );

  /// Decodes an entry written by [toJson].
  factory BaselineEntry.fromJson(Object? json) {
    final map = asJsonMap(json, 'baselineEntry');
    return BaselineEntry(
      ip: readString(map, 'ip'),
      mac: readOptString(map, 'mac'),
      hostname: readOptString(map, 'hostname'),
      ouiVendor: readOptString(map, 'ouiVendor'),
      firstSeen: readDate(map, 'firstSeen'),
      lastSeen: readDate(map, 'lastSeen'),
      retired: readBoolOr(map, 'retired', false),
      retiredAt: readOptDate(map, 'retiredAt'),
      coveredBySourceIds: readStringList(map, 'coveredBySourceIds').toSet(),
    );
  }

  /// IPv4 address.
  final String ip;

  /// Normalized MAC address.
  final String? mac;

  /// Reverse-DNS hostname.
  final String? hostname;

  /// Vendor from the IEEE OUI list.
  final String? ouiVendor;

  /// First sweep that found the host.
  final DateTime firstSeen;

  /// Latest sweep that found the host.
  final DateTime lastSeen;

  /// Whether the user retired the host; retired hosts are not tracked or
  /// alerted on. Carry this flag forward when a baseline is re-saved, so a
  /// retirement survives new sweeps.
  final bool retired;

  /// When the user retired the host, for the baseline screen and audit.
  final DateTime? retiredAt;

  /// Sources that already report this host (such as GVE), so it is labelled
  /// "Covered by ..." and not counted twice.
  final Set<String> coveredBySourceIds;

  /// Whether another source already reports this host.
  bool get isCovered => coveredBySourceIds.isNotEmpty;

  /// Returns a copy with the given fields replaced. The `clear` flags set
  /// the matching optional field to `null`.
  BaselineEntry copyWith({
    String? mac,
    bool clearMac = false,
    String? hostname,
    bool clearHostname = false,
    String? ouiVendor,
    bool clearOuiVendor = false,
    DateTime? lastSeen,
    bool? retired,
    DateTime? retiredAt,
    bool clearRetiredAt = false,
    Set<String>? coveredBySourceIds,
  }) => BaselineEntry(
    ip: ip,
    mac: clearMac ? null : mac ?? this.mac,
    hostname: clearHostname ? null : hostname ?? this.hostname,
    ouiVendor: clearOuiVendor ? null : ouiVendor ?? this.ouiVendor,
    firstSeen: firstSeen,
    lastSeen: lastSeen ?? this.lastSeen,
    retired: retired ?? this.retired,
    retiredAt: clearRetiredAt ? null : retiredAt ?? this.retiredAt,
    coveredBySourceIds: coveredBySourceIds ?? this.coveredBySourceIds,
  );

  /// Returns a copy marked retired at [at].
  BaselineEntry retire(DateTime at) => copyWith(retired: true, retiredAt: at);

  /// Returns a copy that is tracked again.
  BaselineEntry unretire() => copyWith(retired: false, clearRetiredAt: true);

  /// Encodes this entry as JSON.
  JsonMap toJson() => {
    'ip': ip,
    'mac': ?mac,
    'hostname': ?hostname,
    'ouiVendor': ?ouiVendor,
    'firstSeen': encodeDate(firstSeen),
    'lastSeen': encodeDate(lastSeen),
    'retired': retired,
    if (retiredAt != null) 'retiredAt': encodeDate(retiredAt!),
    'coveredBySourceIds': coveredBySourceIds.toList()..sort(),
  };

  @override
  bool operator ==(Object other) =>
      other is BaselineEntry &&
      other.ip == ip &&
      other.mac == mac &&
      other.hostname == hostname &&
      other.ouiVendor == ouiVendor &&
      sameMoment(other.firstSeen, firstSeen) &&
      sameMoment(other.lastSeen, lastSeen) &&
      other.retired == retired &&
      sameMoment(other.retiredAt, retiredAt) &&
      deepEquality.equals(other.coveredBySourceIds, coveredBySourceIds);

  @override
  int get hashCode => Object.hash(
    ip,
    mac,
    hostname,
    ouiVendor,
    momentHash(firstSeen),
    momentHash(lastSeen),
    retired,
    momentHash(retiredAt),
    deepEquality.hash(coveredBySourceIds),
  );

  @override
  String toString() => 'BaselineEntry($ip)';
}

/// A saved set of hosts that normally answer on the swept subnets, compared
/// against later sweeps to find what is missing.
@immutable
final class NetworkBaseline {
  /// Creates a baseline.
  NetworkBaseline({
    required this.id,
    this.label,
    required this.createdAt,
    List<SubnetSpec> subnets = const [],
    List<BaselineEntry> entries = const [],
    this.version = 1,
  }) : subnets = List.unmodifiable(subnets),
       entries = List.unmodifiable(entries);

  /// Decodes a baseline written by [toJson].
  factory NetworkBaseline.fromJson(Object? json) {
    final map = asJsonMap(json, 'baseline');
    return NetworkBaseline(
      id: readString(map, 'id'),
      label: readOptString(map, 'label'),
      createdAt: readDate(map, 'createdAt'),
      subnets: readList(map, 'subnets', SubnetSpec.fromJson),
      entries: readList(map, 'entries', BaselineEntry.fromJson),
      version: readIntOr(map, 'version', 1),
    );
  }

  /// Stable identifier, shared by every version of this baseline.
  final String id;

  /// Optional name, such as "Fall term".
  final String? label;

  /// When this version was saved.
  final DateTime createdAt;

  /// The subnets that were swept.
  final List<SubnetSpec> subnets;

  /// The hosts found.
  final List<BaselineEntry> entries;

  /// Increases by one each time the baseline is re-saved; the store keeps
  /// earlier versions for comparison.
  final int version;

  /// The entry for [ip], or `null`. Both sides are compared in canonical
  /// IPv4 form (see [Ipv4.normalize]).
  BaselineEntry? entryFor(String ip) {
    final wanted = Ipv4.normalize(ip) ?? ip;
    for (final entry in entries) {
      if ((Ipv4.normalize(entry.ip) ?? entry.ip) == wanted) return entry;
    }
    return null;
  }

  /// Returns a copy with the given fields replaced.
  NetworkBaseline copyWith({
    String? label,
    DateTime? createdAt,
    List<SubnetSpec>? subnets,
    List<BaselineEntry>? entries,
    int? version,
  }) => NetworkBaseline(
    id: id,
    label: label ?? this.label,
    createdAt: createdAt ?? this.createdAt,
    subnets: subnets ?? this.subnets,
    entries: entries ?? this.entries,
    version: version ?? this.version,
  );

  /// Encodes this baseline as JSON.
  JsonMap toJson() => {
    'id': id,
    'label': ?label,
    'createdAt': encodeDate(createdAt),
    'subnets': [for (final subnet in subnets) subnet.toJson()],
    'entries': [for (final entry in entries) entry.toJson()],
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      other is NetworkBaseline &&
      other.id == id &&
      other.label == label &&
      sameMoment(other.createdAt, createdAt) &&
      deepEquality.equals(other.subnets, subnets) &&
      deepEquality.equals(other.entries, entries) &&
      other.version == version;

  @override
  int get hashCode => Object.hash(
    id,
    label,
    momentHash(createdAt),
    deepEquality.hash(subnets),
    deepEquality.hash(entries),
    version,
  );

  @override
  String toString() =>
      'NetworkBaseline($id v$version, ${entries.length} entries)';
}
