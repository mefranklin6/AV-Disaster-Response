/// Parsers for the NetDisco JSON rows the adapter reads.
///
/// Each parser copies only the columns the adapter uses, so unknown fields
/// (one NetDisco release leaked the SNMP community in device objects) are
/// never kept, logged or persisted. Rows that lack a usable key field parse
/// to `null` and are skipped.
library;

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// Parses a NetDisco timestamp such as `2026-12-23 09:50:02.445566`.
///
/// NetDisco prints Postgres `timestamp` values without a zone. They are read
/// as local time, or as UTC when [utc] is set. A value that carries its own
/// zone keeps it. Returns null for anything unreadable.
DateTime? parseNetdiscoTime(Object? value, {bool utc = false}) {
  if (value is! String || value.trim().isEmpty) return null;
  final parsed = DateTime.tryParse(value.trim());
  if (parsed == null) return null;
  if (parsed.isUtc || !utc) return parsed;
  return DateTime.utc(
    parsed.year,
    parsed.month,
    parsed.day,
    parsed.hour,
    parsed.minute,
    parsed.second,
    parsed.millisecond,
    parsed.microsecond,
  );
}

/// Reads NetDisco's booleans, which may arrive as `true`, `1` or `"1"`.
bool? parseNetdiscoBool(Object? value) => switch (value) {
  final bool b => b,
  final num n => n != 0,
  final String s => switch (s.trim().toLowerCase()) {
    'true' || 't' || '1' || 'yes' => true,
    'false' || 'f' || '0' || 'no' || '' => false,
    _ => null,
  },
  _ => null,
};

String? _text(Object? value) => switch (value) {
  final String s when s.trim().isNotEmpty => s.trim(),
  final num n => '$n',
  _ => null,
};

/// The newer of [a] and [b], treating null as oldest.
DateTime? newest(DateTime? a, DateTime? b) {
  if (a == null) return b;
  if (b == null) return a;
  return b.isAfter(a) ? b : a;
}

/// One `node_ip` row: NetDisco's ARP record pairing a MAC with an IP.
@immutable
final class NetdiscoNodeIp {
  /// Creates a row.
  const NetdiscoNodeIp({
    required this.mac,
    required this.ip,
    this.dns,
    this.active = false,
    this.timeLast,
  });

  /// Normalized MAC address.
  final String mac;

  /// Canonical IPv4 address.
  final String ip;

  /// Reverse DNS name, when NetDisco has one.
  final String? dns;

  /// Whether the pairing was in the router's ARP table at the last poll.
  final bool active;

  /// When NetDisco last saw the pairing.
  final DateTime? timeLast;

  /// Parses a row, or returns null when it has no valid MAC or IPv4
  /// address (IPv6 rows are skipped: v1 handles IPv4 only).
  static NetdiscoNodeIp? tryParse(Object? json, {bool utc = false}) {
    if (json is! Map) return null;
    final mac = MacAddress.normalize(_text(json['mac']));
    final ip = Ipv4.normalize(_text(json['ip']));
    if (mac == null || ip == null) return null;
    return NetdiscoNodeIp(
      mac: mac,
      ip: ip,
      dns: _text(json['dns']),
      active: parseNetdiscoBool(json['active']) ?? false,
      timeLast: parseNetdiscoTime(json['time_last'], utc: utc),
    );
  }

  /// Orders rows best first: active, then newest, then by IP.
  static int compareBestFirst(NetdiscoNodeIp a, NetdiscoNodeIp b) {
    if (a.active != b.active) return a.active ? -1 : 1;
    final t = _compareNewestFirst(a.timeLast, b.timeLast);
    if (t != 0) return t;
    final i = Ipv4.parse(a.ip)!.compareTo(Ipv4.parse(b.ip)!);
    return i != 0 ? i : a.mac.compareTo(b.mac);
  }
}

/// One `node` row: a switch port on which NetDisco saw a MAC.
@immutable
final class NetdiscoSighting {
  /// Creates a sighting.
  const NetdiscoSighting({
    required this.mac,
    required this.switchIp,
    required this.port,
    this.vlan,
    this.active = false,
    this.timeLast,
    this.switchName,
    this.ips,
  });

  /// Normalized MAC address.
  final String mac;

  /// The switch's canonical IP address (NetDisco's `switch` column).
  final String switchIp;

  /// Port name, such as `GigabitEthernet1/0/14`.
  final String port;

  /// VLAN number as text.
  final String? vlan;

  /// Whether the MAC was in the forwarding table at the last poll.
  final bool active;

  /// When NetDisco last saw the MAC on this port.
  final DateTime? timeLast;

  /// The switch's name or DNS name, when the row carries a `device` object.
  final String? switchName;

  /// The MAC's ARP rows, when the request asked for `include=ips`; null
  /// when the response had no `ips` key (NetDisco before 2.109002).
  final List<NetdiscoNodeIp>? ips;

  /// `switchIp|port`, for grouping.
  String get portKey => '$switchIp|$port';

  /// Parses a row, or returns null when it lacks a MAC, switch or port.
  static NetdiscoSighting? tryParse(Object? json, {bool utc = false}) {
    if (json is! Map) return null;
    final mac = MacAddress.normalize(_text(json['mac']));
    final switchIp = _text(json['switch']);
    final port = _text(json['port']);
    if (mac == null || switchIp == null || port == null) return null;
    final device = json['device'];
    final rawIps = json['ips'];
    return NetdiscoSighting(
      mac: mac,
      switchIp: Ipv4.normalize(switchIp) ?? switchIp,
      port: port,
      vlan: _text(json['vlan']),
      active: parseNetdiscoBool(json['active']) ?? false,
      timeLast: parseNetdiscoTime(json['time_last'], utc: utc),
      switchName: device is Map
          ? _text(device['name']) ?? _text(device['dns'])
          : null,
      ips: rawIps is List
          ? [for (final row in rawIps) ?NetdiscoNodeIp.tryParse(row, utc: utc)]
          : null,
    );
  }
}

/// One network device (switch or router) row from a device search or
/// object.
@immutable
final class NetdiscoDevice {
  /// Creates a device.
  const NetdiscoDevice({
    required this.ip,
    this.dns,
    this.name,
    this.location,
    this.model,
    this.vendor,
    this.osVersion,
  });

  /// Canonical IP address, NetDisco's key for the device.
  final String ip;

  /// DNS name.
  final String? dns;

  /// SNMP system name.
  final String? name;

  /// SNMP location text.
  final String? location;

  /// Model.
  final String? model;

  /// Vendor.
  final String? vendor;

  /// Operating system version.
  final String? osVersion;

  /// The best label: name, then DNS name, then IP.
  String get label => name ?? dns ?? ip;

  /// Parses a row, or returns null when it has no IPv4 address.
  static NetdiscoDevice? tryParse(Object? json) {
    if (json is! Map) return null;
    final ip = Ipv4.normalize(_text(json['ip']));
    if (ip == null) return null;
    return NetdiscoDevice(
      ip: ip,
      dns: _text(json['dns']),
      name: _text(json['name']),
      location: _text(json['location']),
      model: _text(json['model']),
      vendor: _text(json['vendor']),
      osVersion: _text(json['os_ver']),
    );
  }
}

/// One switch port row from `GET /api/v1/object/device/{ip}/port/{port}`.
@immutable
final class NetdiscoPort {
  /// Creates a port.
  const NetdiscoPort({
    required this.port,
    this.up,
    this.isUplink = false,
    this.remoteIp,
  });

  /// Port name.
  final String port;

  /// Operational status at NetDisco's last poll, such as `up` or `down`.
  final String? up;

  /// Whether NetDisco marks the port as an uplink.
  final bool isUplink;

  /// The neighbour device seen on the port (CDP/LLDP), if any.
  final String? remoteIp;

  /// Whether the port faces another network device rather than an end
  /// device.
  bool get facesNetworkDevice => isUplink || remoteIp != null;

  /// Parses a row, or returns null when it has no port name.
  static NetdiscoPort? tryParse(Object? json) {
    if (json is! Map) return null;
    final port = _text(json['port']);
    if (port == null) return null;
    return NetdiscoPort(
      port: port,
      up: _text(json['up']),
      isUplink: parseNetdiscoBool(json['is_uplink']) ?? false,
      remoteIp: _text(json['remote_ip']),
    );
  }
}

int _compareNewestFirst(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}

/// Orders two timestamps newest first, nulls last.
int compareNewestFirst(DateTime? a, DateTime? b) => _compareNewestFirst(a, b);
