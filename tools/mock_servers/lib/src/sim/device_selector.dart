import '../campus/fake_campus.dart';
import '../campus/models.dart';

/// Picks devices of the fictional campus for a scenario step.
///
/// Every filter that is set must match (AND). Within one filter, any listed
/// value may match (OR). With no filter set, every device matches.
final class DeviceSelector {
  /// Creates a selector.
  const DeviceSelector({
    this.buildings,
    this.rooms,
    this.deviceIds,
    this.roles,
    this.models,
    this.firmware,
    this.subnets,
    this.knownTo,
    this.pingOnly = false,
    this.sample,
  });

  /// Every device on campus.
  static const all = DeviceSelector();

  /// Canonical building codes, for example `SCI`.
  final Set<String>? buildings;

  /// Room IDs, for example `SCI-124`.
  final Set<String>? rooms;

  /// Device IDs.
  final Set<String>? deviceIds;

  /// Device roles.
  final Set<DeviceRole>? roles;

  /// Model names.
  final Set<String>? models;

  /// Firmware versions.
  final Set<String>? firmware;

  /// IPv4 subnets in CIDR form, for example `10.40.16.0/24`.
  final Set<String>? subnets;

  /// Devices known to at least one of these sources.
  final Set<CampusSource>? knownTo;

  /// Only devices that just the ping sweep can see.
  final bool pingOnly;

  /// After filtering, keep only this many devices, chosen by a stable,
  /// seed-dependent hash. Devices already offline in the baseline are never
  /// sampled.
  final int? sample;

  /// The matching devices, in campus order.
  List<Device> select(FakeCampus campus) {
    final cidrs = subnets?.map(_Cidr.parse).toList();
    var matches = campus.devices.where((d) {
      if (buildings != null && !buildings!.contains(d.building.code)) {
        return false;
      }
      if (rooms != null && !rooms!.contains(d.room.id)) return false;
      if (deviceIds != null && !deviceIds!.contains(d.id)) return false;
      if (roles != null && !roles!.contains(d.role)) return false;
      if (models != null && !models!.contains(d.model)) return false;
      if (firmware != null && !firmware!.contains(d.firmware)) return false;
      if (cidrs != null && !cidrs.any((c) => c.contains(d.ip))) return false;
      if (knownTo != null && !knownTo!.any(d.knownTo)) return false;
      if (pingOnly && !d.isPingOnly) return false;
      return true;
    }).toList();
    final n = sample;
    if (n != null) {
      final ranked = matches.where((d) => !d.baselineOffline).toList()
        ..sort(
          (a, b) => stableHash(
            campus.seed,
            a.id,
          ).compareTo(stableHash(campus.seed, b.id)),
        );
      final keep = ranked.take(n).toSet();
      matches = matches.where(keep.contains).toList();
    }
    return matches;
  }

  /// Short human description, for example `building SCI`.
  String describe() {
    final parts = <String>[
      if (buildings != null) 'building ${buildings!.join(', ')}',
      if (rooms != null) 'room ${rooms!.join(', ')}',
      if (deviceIds != null) 'device ${deviceIds!.join(', ')}',
      if (roles != null) 'role ${roles!.map((r) => r.name).join(', ')}',
      if (models != null) 'model ${models!.join(', ')}',
      if (firmware != null) 'firmware ${firmware!.join(', ')}',
      if (subnets != null) 'subnet ${subnets!.join(', ')}',
      if (knownTo != null) 'known to ${knownTo!.map((s) => s.name).join(', ')}',
      if (pingOnly) 'ping-only',
      if (sample != null) '$sample sampled',
    ];
    return parts.isEmpty ? 'all devices' : parts.join('; ');
  }
}

/// A stable 32-bit FNV-1a hash of [seed] and [text], identical on every run
/// and platform.
int stableHash(int seed, String text) {
  var h = 0x811c9dc5 ^ (seed & 0xffffffff);
  for (final unit in text.codeUnits) {
    h ^= unit;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

final class _Cidr {
  _Cidr(this.network, this.mask);

  factory _Cidr.parse(String cidr) {
    final parts = cidr.split('/');
    final bits = parts.length == 2 ? int.parse(parts[1]) : 32;
    final mask = bits == 0 ? 0 : (0xffffffff << (32 - bits)) & 0xffffffff;
    return _Cidr(_ipToInt(parts[0]) & mask, mask);
  }

  final int network;
  final int mask;

  bool contains(String ip) => (_ipToInt(ip) & mask) == network;

  static int _ipToInt(String ip) =>
      ip.split('.').fold(0, (acc, o) => (acc << 8) | int.parse(o));
}
