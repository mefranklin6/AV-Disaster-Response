import 'dart:io';
import 'dart:isolate';

import 'package:adr_core/adr_core.dart';
import 'package:csv/csv.dart';
import 'package:meta/meta.dart';

/// One IEEE assignment: a MAC prefix and the organization holding it.
@immutable
final class OuiAssignment {
  /// Creates an assignment.
  const OuiAssignment({
    required this.registry,
    required this.prefix,
    required this.organization,
  });

  /// `MA-L`, `MA-M`, `MA-S` or `IAB`.
  final String registry;

  /// The prefix as upper-case hex without separators: 6 digits (MA-L), 7
  /// (MA-M) or 9 (MA-S and IAB).
  final String prefix;

  /// The `Organization Name` column. Addresses are not kept.
  final String organization;

  @override
  bool operator ==(Object other) =>
      other is OuiAssignment &&
      other.registry == registry &&
      other.prefix == prefix &&
      other.organization == organization;

  @override
  int get hashCode => Object.hash(registry, prefix, organization);

  @override
  String toString() => 'OuiAssignment($registry $prefix, $organization)';
}

/// MAC vendor lookup from the IEEE registry CSV files.
///
/// Load the MA-L file (`oui.csv`) and, for better answers, the MA-M
/// (`mam.csv`), MA-S (`oui36.csv`) and IAB (`iab.csv`) files. The project
/// does not ship these files; the user downloads them from IEEE with
/// `OuiDownloader`. See `docs/dev/vendor-apis/ieee-oui.md` for the format
/// and lookup rules.
final class OuiDatabase {
  OuiDatabase._(this._byPrefix);

  /// A database with no entries; every lookup returns `null`.
  static final OuiDatabase empty = OuiDatabase._(const {});

  /// Builds a database from the text of one or more registry CSV files.
  ///
  /// Throws [FormatException] when a file does not start with the IEEE
  /// header.
  factory OuiDatabase.fromCsv(Iterable<String> contents) {
    final byPrefix = <String, OuiAssignment>{};
    for (final content in contents) {
      for (final assignment in parseCsv(content)) {
        byPrefix.putIfAbsent(assignment.prefix, () => assignment);
      }
    }
    return OuiDatabase._(byPrefix);
  }

  /// Builds a database from [assignments].
  factory OuiDatabase.fromAssignments(Iterable<OuiAssignment> assignments) =>
      OuiDatabase._({for (final a in assignments) a.prefix: a});

  /// Reads and parses the registry files at [paths] in a background
  /// isolate. Missing files are skipped, so optional MA-M and MA-S files
  /// can be listed whether or not the user downloaded them.
  ///
  /// Throws [FormatException] when a file is not an IEEE registry CSV.
  static Future<OuiDatabase> loadFiles(Iterable<String> paths) {
    final list = List<String>.of(paths);
    return Isolate.run(() {
      final contents = [
        for (final path in list)
          if (File(path).existsSync()) File(path).readAsStringSync(),
      ];
      return OuiDatabase.fromCsv(contents);
    });
  }

  /// The header row every IEEE registry CSV starts with. The address column
  /// is optional, so a minimized copy without addresses also loads.
  static const List<String> header = [
    'Registry',
    'Assignment',
    'Organization Name',
    'Organization Address',
  ];

  /// The text shown for a MAC whose locally administered bit is set, which
  /// usually means a randomized or virtual address with no vendor.
  static const String locallyAdministeredLabel =
      'Randomized or locally administered';

  // Holders that name the registry itself or hide the owner; reporting
  // them as a device's vendor would mislead.
  static const Set<String> _notVendors = {
    'IEEE Registration Authority',
    'Private',
  };

  static final RegExp _hex = RegExp(r'^[0-9A-F]+$');

  final Map<String, OuiAssignment> _byPrefix;

  /// The number of assignments loaded.
  int get length => _byPrefix.length;

  /// Whether no assignments are loaded.
  bool get isEmpty => _byPrefix.isEmpty;

  /// Whether [text] starts with the IEEE registry header (ignoring a byte
  /// order mark and surrounding spaces).
  static bool hasHeader(String text) {
    final firstLine = _stripBom(text).split(RegExp(r'\r?\n')).first;
    final cells = firstLine
        .split(',')
        .map((c) => c.trim().replaceAll('"', ''))
        .toList();
    return cells.length >= 3 &&
        cells[0] == header[0] &&
        cells[1] == header[1] &&
        cells[2] == header[2];
  }

  /// Parses the text of one registry CSV file.
  ///
  /// Quoting follows RFC 4180. Rows from the CID registry (company IDs,
  /// never used in MAC addresses) and rows whose `Assignment` is not 6, 7
  /// or 9 hex digits are skipped. Throws [FormatException] when the header
  /// is missing.
  static List<OuiAssignment> parseCsv(String content) {
    final text = _stripBom(content);
    if (!hasHeader(text)) {
      throw const FormatException(
        'This file is not an IEEE MAC registry CSV: the header row is '
        'missing.',
      );
    }
    final rows = Csv(autoDetect: false).decode(text);
    final result = <OuiAssignment>[];
    for (final row in rows.skip(1)) {
      if (row.length < 3) continue;
      final registry = '${row[0]}'.trim();
      final prefix = '${row[1]}'.trim().toUpperCase();
      final organization = '${row[2]}'.trim();
      if (registry == 'CID' || organization.isEmpty) continue;
      if (!const {6, 7, 9}.contains(prefix.length) || !_hex.hasMatch(prefix)) {
        continue;
      }
      result.add(
        OuiAssignment(
          registry: registry,
          prefix: prefix,
          organization: organization,
        ),
      );
    }
    return result;
  }

  static String _stripBom(String text) =>
      text.startsWith('\uFEFF') ? text.substring(1) : text;

  /// Whether the locally administered bit of [mac] is set (the first
  /// octet's second hex digit is 2, 6, A or E).
  static bool isLocallyAdministered(String? mac) {
    final normalized = MacAddress.normalize(mac);
    if (normalized == null) return false;
    return int.parse(normalized.substring(0, 2), radix: 16) & 0x02 != 0;
  }

  /// The assignment covering [mac], longest prefix first (9, then 7, then
  /// 6 hex digits), or `null`. Locally administered addresses never match.
  OuiAssignment? match(String? mac) {
    final normalized = MacAddress.normalize(mac);
    if (normalized == null || isLocallyAdministered(normalized)) return null;
    final hex = normalized.replaceAll(':', '');
    for (final length in const [9, 7, 6]) {
      final found = _byPrefix[hex.substring(0, length)];
      if (found != null) return found;
    }
    return null;
  }

  /// The vendor name for [mac], or `null`.
  ///
  /// Returns `null` for invalid and locally administered addresses, for
  /// unknown prefixes, and for holders that are not a vendor: `Private`
  /// listings, and `IEEE Registration Authority` parent blocks when the
  /// MA-M or MA-S file that names the real holder is not loaded.
  String? lookup(String? mac) {
    final organization = match(mac)?.organization;
    return organization == null || _notVendors.contains(organization)
        ? null
        : organization;
  }

  /// Text for the user describing [mac]'s vendor: the [lookup] result, or
  /// [locallyAdministeredLabel], or `null` when nothing is known.
  String? describe(String? mac) =>
      isLocallyAdministered(mac) ? locallyAdministeredLabel : lookup(mac);

  @override
  String toString() => 'OuiDatabase($length assignments)';
}
