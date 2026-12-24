/// Normalizers for MAC addresses, hostnames and IPv4 addresses.
///
/// De-duplication joins identities from different sources on these keys, so
/// every adapter must run raw values through the same functions.
library;

import 'package:meta/meta.dart';

/// MAC address normalization.
abstract final class MacAddress {
  static final RegExp _separated = RegExp(
    r'^[0-9A-F]{1,2}([:-])[0-9A-F]{1,2}(\1[0-9A-F]{1,2}){4}$',
  );
  static final RegExp _ciscoDotted = RegExp(
    r'^[0-9A-F]{4}\.[0-9A-F]{4}\.[0-9A-F]{4}$',
  );
  static final RegExp _bare = RegExp(r'^[0-9A-F]{12}$');

  /// Normalizes a MAC address to upper-case, colon-separated form, such as
  /// `AA:BB:CC:DD:EE:FF`.
  ///
  /// Accepts `aa:bb:cc:dd:ee:ff`, `AA-BB-CC-DD-EE-FF`, `aabb.ccdd.eeff` and
  /// `aabbccddeeff`, with surrounding whitespace. Colon or dash forms may drop
  /// leading zeros (`0:1b:2c:3d:4e:5f`), as some SNMP and Unix tools print
  /// them. Separators must not be mixed. Returns `null` for anything else,
  /// and for the all-zero and broadcast addresses that some sources report
  /// as placeholders.
  static String? normalize(String? input) {
    if (input == null) return null;
    final upper = input.trim().toUpperCase();
    final String hex;
    final separated = _separated.firstMatch(upper);
    if (separated != null) {
      hex = upper
          .split(separated[1]!)
          .map((octet) => octet.padLeft(2, '0'))
          .join();
    } else if (_ciscoDotted.hasMatch(upper) || _bare.hasMatch(upper)) {
      hex = upper.replaceAll('.', '');
    } else {
      return null;
    }
    if (hex == '000000000000' || hex == 'FFFFFFFFFFFF') return null;
    return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
  }

  /// The OUI (first three octets, `AA:BB:CC`) of a MAC address, for vendor
  /// lookup, or `null` when [input] is not a valid MAC.
  static String? ouiPrefix(String? input) => normalize(input)?.substring(0, 8);
}

/// Hostname normalization.
abstract final class Hostname {
  static final RegExp _label = RegExp(r'^[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?$');

  /// Returns the lower-case short name of a hostname or FQDN, such as
  /// `sci-124-proj1` for `SCI-124-PROJ1.campus.example.edu.`.
  ///
  /// Returns `null` for empty input, for anything that looks like an
  /// address rather than a name (IPv4 or IPv6 literals, including malformed
  /// ones such as `10.1.2.300`, whose first label `10` would otherwise join
  /// unrelated devices), for all-digit names, for the `localhost`
  /// placeholder, and for names that are not valid DNS labels.
  static String? shortName(String? input) {
    if (input == null) return null;
    var name = input.trim().toLowerCase();
    while (name.endsWith('.')) {
      name = name.substring(0, name.length - 1);
    }
    if (name.isEmpty || name.contains(':') || _numeric.hasMatch(name)) {
      return null;
    }
    final short = name.split('.').first;
    if (short == 'localhost' || _digitsOnly.hasMatch(short)) return null;
    return _label.hasMatch(short) ? short : null;
  }

  static final RegExp _numeric = RegExp(r'^[0-9.]+$');
  static final RegExp _digitsOnly = RegExp(r'^[0-9]+$');
}

/// IPv4 parsing and formatting.
///
/// v1 handles IPv4 only. IPv6 addresses are rejected by these helpers and
/// ignored by de-duplication.
abstract final class Ipv4 {
  static final RegExp _octet = RegExp(r'^(0|[1-9][0-9]{0,2})$');

  /// Parses dotted-quad text into a 32-bit unsigned integer, or returns
  /// `null`.
  ///
  /// The parse is strict: exactly four decimal octets from 0 to 255, with no
  /// leading zeros (which some tools read as octal).
  static int? parse(String? input) {
    if (input == null) return null;
    final parts = input.trim().split('.');
    if (parts.length != 4) return null;
    var value = 0;
    for (final part in parts) {
      if (!_octet.hasMatch(part)) return null;
      final octet = int.parse(part);
      if (octet > 255) return null;
      value = (value << 8) | octet;
    }
    return value;
  }

  /// Whether [input] is a valid dotted-quad IPv4 address.
  static bool isValid(String? input) => parse(input) != null;

  /// Formats a 32-bit unsigned integer as dotted-quad text.
  static String format(int value) {
    RangeError.checkValueInInterval(value, 0, 0xFFFFFFFF, 'value');
    return [
      (value >> 24) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 8) & 0xFF,
      value & 0xFF,
    ].join('.');
  }

  /// Returns the canonical dotted-quad form of [input], or `null` when it is
  /// not a valid IPv4 address.
  static String? normalize(String? input) {
    final value = parse(input);
    return value == null ? null : format(value);
  }
}

/// An IPv4 network in CIDR notation, such as `10.20.0.0/24`.
@immutable
final class Ipv4Cidr {
  const Ipv4Cidr._(this.network, this.prefixLength);

  /// Parses `a.b.c.d/n`, or a bare address as a `/32`. Host bits are
  /// cleared, so `10.20.0.5/24` gives `10.20.0.0/24`. Returns `null` for
  /// invalid input.
  static Ipv4Cidr? tryParse(String? input) {
    if (input == null) return null;
    final parts = input.trim().split('/');
    if (parts.isEmpty || parts.length > 2) return null;
    final address = Ipv4.parse(parts.first);
    if (address == null) return null;
    var prefix = 32;
    if (parts.length == 2) {
      if (!RegExp(r'^\d{1,2}$').hasMatch(parts[1])) return null;
      prefix = int.parse(parts[1]);
      if (prefix > 32) return null;
    }
    return Ipv4Cidr._(address & _mask(prefix), prefix);
  }

  static int _mask(int prefix) =>
      prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;

  /// The network address as a 32-bit unsigned integer.
  final int network;

  /// The prefix length, 0 to 32.
  final int prefixLength;

  /// The number of addresses in the network, including network and
  /// broadcast addresses.
  int get size => 1 << (32 - prefixLength);

  /// Whether [address] (dotted-quad text) is inside this network.
  bool contains(String address) {
    final value = Ipv4.parse(address);
    return value != null && containsValue(value);
  }

  /// Whether the 32-bit address [value] is inside this network.
  bool containsValue(int value) => (value & _mask(prefixLength)) == network;

  /// The usable host addresses: every address except the network and
  /// broadcast addresses, or both addresses of a `/31` and the single
  /// address of a `/32`.
  ///
  /// The iterable is lazy, but a short prefix still yields millions of
  /// addresses; sweeps refuse networks larger than a /16 (see
  /// `SubnetSpec.validate`).
  Iterable<String> get hosts sync* {
    if (prefixLength >= 31) {
      for (var i = 0; i < size; i++) {
        yield Ipv4.format(network + i);
      }
      return;
    }
    for (var i = 1; i < size - 1; i++) {
      yield Ipv4.format(network + i);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Ipv4Cidr &&
      other.network == network &&
      other.prefixLength == prefixLength;

  @override
  int get hashCode => Object.hash(network, prefixLength);

  /// The canonical `a.b.c.d/n` form.
  @override
  String toString() => '${Ipv4.format(network)}/$prefixLength';
}
