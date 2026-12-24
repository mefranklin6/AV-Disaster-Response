/// Small helpers for the plain text the app hands to people: run sheets,
/// message drafts and after-action reports.
library;

/// Formats a moment for display, such as `10:50`.
typedef TimeFormatter = String Function(DateTime moment);

/// Cleaning and formatting for plain text that is pasted into Teams, email
/// or a report.
abstract final class PlainText {
  // C0 controls except tab and newline, DEL, C1 controls, and the Unicode
  // bidirectional overrides and isolates that can make text read differently
  // from how it is stored.
  static final RegExp _controls = RegExp(
    '[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F'
    '\u202A-\u202E\u2066-\u2069\u200E\u200F\u061C]',
  );
  static final RegExp _lineBreaks = RegExp('\r\n?|[\u2028\u2029\u0085]');
  static final RegExp _spaceRun = RegExp(r'[ \t\n]+');

  /// Returns [text] with control characters removed and line endings
  /// normalized to `\n`. Tabs and newlines are kept.
  ///
  /// With [singleLine], tabs and newlines become single spaces and the
  /// result is trimmed, for values placed inside a line.
  static String clean(String text, {bool singleLine = false}) {
    final normalized = text
        .replaceAll(_lineBreaks, '\n')
        .replaceAll(_controls, '');
    if (!singleLine) return normalized;
    return normalized.replaceAll(_spaceRun, ' ').trim();
  }

  /// Local clock time as `HH:mm`, such as `09:05` or `14:30`.
  static String clockTime(DateTime moment) {
    final local = moment.toLocal();
    return '${_two(local.hour)}:${_two(local.minute)}';
  }

  /// Local date as `yyyy-MM-dd`.
  static String date(DateTime moment) {
    final local = moment.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${_two(local.month)}-${_two(local.day)}';
  }

  /// Local date and time as `yyyy-MM-dd HH:mm`.
  static String dateTime(DateTime moment) =>
      '${date(moment)} ${clockTime(moment)}';

  /// A duration in whole minutes, such as `45 min` or `2 h 5 min`.
  /// Negative values read as `0 min`.
  static String minutes(num minutes) {
    final total = minutes.isFinite && minutes > 0 ? minutes.round() : 0;
    if (total < 60) return '$total min';
    final hours = total ~/ 60;
    final rest = total % 60;
    return rest == 0 ? '$hours h' : '$hours h $rest min';
  }

  /// [count] with the right noun form, such as `1 room` or `3 rooms`.
  static String count(int count, String singular, [String? plural]) =>
      '$count ${count == 1 ? singular : plural ?? '${singular}s'}';

  /// Joins [items] as `a`, `a and b` or `a, b and c`.
  static String list(List<String> items) => switch (items.length) {
    0 => '',
    1 => items.first,
    _ => '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}',
  };

  static String _two(int value) => value.toString().padLeft(2, '0');
}
