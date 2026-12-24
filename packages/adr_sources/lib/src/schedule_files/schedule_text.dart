import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// A problem with one row of a CSV file or one event of an ICS file.
///
/// [reason] never quotes the file's content, so a misplaced name or other
/// personal data cannot reach the preview, a log or an export through it.
@immutable
final class ScheduleParseIssue {
  /// Creates an issue at 1-based [line].
  const ScheduleParseIssue(this.line, this.reason, {this.skipped = true});

  /// The 1-based line of the file where the row or event starts.
  final int line;

  /// What is wrong, in plain language, without cell values.
  final String reason;

  /// Whether the row or event was left out. When false, it was kept with
  /// one optional value missing (such as an unreadable headcount).
  final bool skipped;

  @override
  bool operator ==(Object other) =>
      other is ScheduleParseIssue &&
      other.line == line &&
      other.reason == reason &&
      other.skipped == skipped;

  @override
  int get hashCode => Object.hash(line, reason, skipped);

  @override
  String toString() => 'Line $line: $reason';
}

/// Decodes a schedule file's bytes.
///
/// Accepts UTF-8 with or without a byte-order mark, UTF-16 with a
/// byte-order mark, and falls back to Windows-1252 (Excel's "CSV" on
/// Windows) when the bytes are not valid UTF-8.
String decodeScheduleBytes(List<int> bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes.sublist(2), littleEndian: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes.sublist(2), littleEndian: false);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return decodeWindows1252(bytes);
  }
}

String _utf16(List<int> bytes, {required bool littleEndian}) {
  final units = <int>[
    for (var i = 0; i + 1 < bytes.length; i += 2)
      littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1],
  ];
  return String.fromCharCodes(units);
}

// Windows-1252 code points for bytes 0x80 to 0x9F; the rest match Latin-1.
const List<int> _cp1252High = [
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
];

/// Decodes [bytes] as Windows-1252.
String decodeWindows1252(List<int> bytes) => String.fromCharCodes([
  for (final b in bytes)
    if (b >= 0x80 && b <= 0x9F) _cp1252High[b - 0x80] else b & 0xFF,
]);

/// The entries of [entries] that overlap the local calendar day containing
/// [day], sorted by start.
///
/// An entry overlaps when it starts before the next local midnight and ends
/// after this one. A zero-length entry counts when it starts on the day.
List<ScheduleEntry> entriesOnDay(
  Iterable<ScheduleEntry> entries,
  DateTime day,
) {
  final local = day.toLocal();
  final start = DateTime(local.year, local.month, local.day);
  final next = DateTime(local.year, local.month, local.day + 1);
  return [
    for (final e in entries)
      if (e.start.isBefore(next) &&
          (e.end.isAfter(start) ||
              (e.end.isAtSameMomentAs(e.start) && !e.start.isBefore(start))))
        e,
  ]..sort((a, b) => a.start.compareTo(b.start));
}
