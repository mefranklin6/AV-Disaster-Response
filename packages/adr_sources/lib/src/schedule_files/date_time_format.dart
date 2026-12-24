import 'package:meta/meta.dart';

/// The calendar and clock fields read from one cell.
@immutable
final class DateTimeParts {
  /// Creates parts; any field may be missing.
  const DateTimeParts({
    this.year,
    this.month,
    this.day,
    this.hour,
    this.minute,
    this.second,
    this.instant,
  });

  /// Year, such as 2027.
  final int? year;

  /// Month, 1 to 12.
  final int? month;

  /// Day of the month.
  final int? day;

  /// Hour, 0 to 24 (24 only as 24:00, the end of the day).
  final int? hour;

  /// Minute.
  final int? minute;

  /// Second.
  final int? second;

  /// An exact moment, for ISO 8601 text with `Z` or an offset.
  final DateTime? instant;

  /// Whether a date is present.
  bool get hasDate => instant != null || (year != null && month != null);

  /// Whether a time of day is present.
  bool get hasTime => instant != null || hour != null;

  /// Minutes after midnight, when a time is present.
  int? get minuteOfDay =>
      hour == null ? null : hour! * 60 + (minute ?? 0) + (second ?? 0) ~/ 60;
}

/// A date or time format, such as `M/d/yyyy`, `h:mm a` or `HH:mm`.
///
/// Pattern letters:
/// - `yyyy` four-digit year, `yy` two-digit year (2000 to 2099).
/// - `M` month 1 to 12 with one or two digits, `MM` exactly two digits,
///   `MMM` a month name or abbreviation (`Jan`, `Sept.`), `MMMM` the same.
/// - `d` day with one or two digits, `dd` exactly two.
/// - `EEE` or `EEEE` a weekday name, read and ignored.
/// - `H` hour 0 to 24, `HH` exactly two digits; `h` and `hh` hour 1 to 12
///   with `a`.
/// - `m`/`mm` minutes, `s`/`ss` seconds (`mm` and `ss` exactly two digits).
/// - `a` AM or PM, also `am`, `a.m.`, `A` or `P`.
/// - Text in single quotes is literal, such as `'T'`. Spaces match any
///   amount of space, including none. Other characters are literal.
///
/// Two special formats: `iso` (ISO 8601 such as `2027-01-11T08:00:00` or
/// `2027-01-11T16:00:00Z`) and `minutes` (minutes after midnight, such as
/// Astra's `480` for 08:00).
///
/// Matching ignores case and surrounding spaces.
@immutable
final class DateTimeFormat {
  /// Compiles [pattern]. Throws [FormatException] for an unclosed quote.
  DateTimeFormat(this.pattern) : _compiled = _compile(pattern);

  /// The pattern text.
  final String pattern;

  final _Compiled? _compiled;

  /// The ISO 8601 format.
  static const String iso = 'iso';

  /// Minutes after midnight.
  static const String minutes = 'minutes';

  /// Parses [text], or returns null when it does not match.
  DateTimeParts? parse(String text) {
    final value = text.trim();
    if (value.isEmpty) return null;
    if (pattern == iso) return _parseIso(value);
    if (pattern == minutes) {
      if (!RegExp(r'^\d{1,4}$').hasMatch(value)) return null;
      final m = int.parse(value);
      if (m > 1440) return null;
      return DateTimeParts(hour: m ~/ 60, minute: m % 60);
    }
    final compiled = _compiled!;
    final match = compiled.regex.firstMatch(value);
    if (match == null) return null;
    int? year, month, day, hour, minute, second;
    bool? pm;
    for (var i = 0; i < compiled.fields.length; i++) {
      final raw = match.group(i + 1)!;
      switch (compiled.fields[i]) {
        case _Field.year4:
          year = int.parse(raw);
        case _Field.year2:
          year = 2000 + int.parse(raw);
        case _Field.month:
          month = int.parse(raw);
        case _Field.monthName:
          month = _monthNumber(raw);
          if (month == null) return null;
        case _Field.day:
          day = int.parse(raw);
        case _Field.hour24:
          hour = int.parse(raw);
        case _Field.hour12:
          hour = int.parse(raw);
          if (hour < 1 || hour > 12) return null;
        case _Field.minute:
          minute = int.parse(raw);
        case _Field.second:
          second = int.parse(raw);
        case _Field.amPm:
          pm = raw.toLowerCase().startsWith('p');
        case _Field.weekday:
          break;
      }
    }
    if (pm != null && hour != null) {
      if (hour > 12) return null;
      hour = hour % 12 + (pm ? 12 : 0);
    }
    if (month != null && (month < 1 || month > 12)) return null;
    if (day != null) {
      if (day < 1) return null;
      if (year != null && month != null) {
        if (day > DateTime.utc(year, month + 1, 0).day) return null;
      } else if (day > 31) {
        return null;
      }
    }
    if (minute != null && minute > 59) return null;
    if (second != null && second > 59) return null;
    if (hour != null) {
      if (hour > 24) return null;
      if (hour == 24 && ((minute ?? 0) != 0 || (second ?? 0) != 0)) {
        return null;
      }
    }
    return DateTimeParts(
      year: year,
      month: month,
      day: day,
      hour: hour,
      minute: hour == null ? null : (minute ?? 0),
      second: hour == null ? null : (second ?? 0),
    );
  }

  static final RegExp _isoShape = RegExp(r'^\d{4}-\d{2}-\d{2}([T ]|$)');
  static final RegExp _hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$');

  static DateTimeParts? _parseIso(String value) {
    if (!_isoShape.hasMatch(value)) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    final dateOnly = value.length == 10;
    if (_hasZone.hasMatch(value) && !dateOnly) {
      return DateTimeParts(
        year: parsed.year,
        month: parsed.month,
        day: parsed.day,
        hour: parsed.hour,
        minute: parsed.minute,
        second: parsed.second,
        instant: parsed,
      );
    }
    return DateTimeParts(
      year: parsed.year,
      month: parsed.month,
      day: parsed.day,
      hour: dateOnly ? null : parsed.hour,
      minute: dateOnly ? null : parsed.minute,
      second: dateOnly ? null : parsed.second,
    );
  }

  static const List<String> _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];

  static int? _monthNumber(String raw) {
    final text = raw.toLowerCase().replaceAll('.', '');
    if (text.length < 3) return null;
    for (var i = 0; i < _months.length; i++) {
      if (text.startsWith(_months[i])) return i + 1;
    }
    return null;
  }

  static _Compiled? _compile(String pattern) {
    if (pattern == iso || pattern == minutes) return null;
    final buffer = StringBuffer('^');
    final fields = <_Field>[];
    var i = 0;
    while (i < pattern.length) {
      final c = pattern[i];
      if (c == "'") {
        final close = pattern.indexOf("'", i + 1);
        if (close < 0) {
          throw FormatException('Unclosed quote in date format "$pattern".');
        }
        buffer.write(RegExp.escape(pattern.substring(i + 1, close)));
        i = close + 1;
        continue;
      }
      if (c.trim().isEmpty) {
        buffer.write(r'\s*');
        while (i < pattern.length && pattern[i].trim().isEmpty) {
          i++;
        }
        continue;
      }
      var run = 1;
      while (i + run < pattern.length && pattern[i + run] == c) {
        run++;
      }
      final token = (c, run);
      final (regex, field) = switch (token) {
        ('y', 4) => (r'(\d{4})', _Field.year4),
        ('y', 2) => (r'(\d{2})', _Field.year2),
        ('M', 1) => (r'(\d{1,2})', _Field.month),
        ('M', 2) => (r'(\d{2})', _Field.month),
        ('M', >= 3) => (r'([A-Za-z]{3,}\.?)', _Field.monthName),
        ('d', 1) => (r'(\d{1,2})', _Field.day),
        ('d', 2) => (r'(\d{2})', _Field.day),
        ('E', >= 3) => (r'([A-Za-z]{2,}\.?,?)', _Field.weekday),
        ('H', 1) => (r'(\d{1,2})', _Field.hour24),
        ('H', 2) => (r'(\d{2})', _Field.hour24),
        ('h', 1) => (r'(\d{1,2})', _Field.hour12),
        ('h', 2) => (r'(\d{2})', _Field.hour12),
        ('m', 1) => (r'(\d{1,2})', _Field.minute),
        ('m', 2) => (r'(\d{2})', _Field.minute),
        ('s', 1) => (r'(\d{1,2})', _Field.second),
        ('s', 2) => (r'(\d{2})', _Field.second),
        ('a', 1) => (r'([AaPp]\.?(?:[Mm]\.?)?)', _Field.amPm),
        _ => (RegExp.escape(c * run), null),
      };
      buffer.write(regex);
      if (field != null) fields.add(field);
      i += run;
    }
    buffer.write(r'$');
    return _Compiled(
      RegExp(buffer.toString(), caseSensitive: false),
      List.unmodifiable(fields),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DateTimeFormat && other.pattern == pattern;

  @override
  int get hashCode => pattern.hashCode;

  @override
  String toString() => pattern;
}

enum _Field {
  year4,
  year2,
  month,
  monthName,
  day,
  weekday,
  hour24,
  hour12,
  minute,
  second,
  amPm,
}

final class _Compiled {
  const _Compiled(this.regex, this.fields);
  final RegExp regex;
  final List<_Field> fields;
}

/// The date, time and date-time formats a CSV import tries, in order. The
/// first format that matches a cell wins.
@immutable
final class ScheduleFormats {
  /// Creates the format lists. When [dateTimeFormats] is null, every date
  /// format is combined with every time format (`"<date> <time>"`), after
  /// `iso`.
  const ScheduleFormats({
    this.dateFormats = defaultDateFormats,
    this.timeFormats = defaultTimeFormats,
    this._dateTimeFormats,
  });

  /// Decodes formats written by [toJson]; missing lists use the defaults.
  factory ScheduleFormats.fromJson(Object? json) {
    if (json is! Map) return const ScheduleFormats();
    List<String>? list(Object? v) =>
        v is List ? [for (final s in v) '$s'] : null;
    return ScheduleFormats(
      dateFormats: list(json['dateFormats']) ?? defaultDateFormats,
      timeFormats: list(json['timeFormats']) ?? defaultTimeFormats,
      dateTimeFormats: list(json['dateTimeFormats']),
    );
  }

  /// Month-first slash dates, ISO dates, and dotted day-first dates
  /// (`25.01.2027`; dots are not used month-first). Day-first slash dates
  /// (`d/M/yyyy`) are offered when sniffing finds a first number above 12.
  static const List<String> defaultDateFormats = [
    'M/d/yyyy',
    'M/d/yy',
    'd.M.yyyy',
    'yyyy-MM-dd',
    'yyyy/M/d',
    'd-MMM-yyyy',
    'd-MMM-yy',
    'MMM d, yyyy',
    'EEE, MMM d, yyyy',
    'EEE MMM d, yyyy',
    'EEE MMM d yyyy',
    DateTimeFormat.iso,
  ];

  /// 12-hour and 24-hour clock times, and compact `0800`.
  static const List<String> defaultTimeFormats = [
    'h:mm a',
    'h:mm:ss a',
    'h a',
    'H:mm',
    'H:mm:ss',
    'HHmm',
  ];

  /// Date formats tried for a date-only column.
  final List<String> dateFormats;

  /// Time formats tried when a separate date column is mapped.
  final List<String> timeFormats;

  final List<String>? _dateTimeFormats;

  /// Formats tried for a cell holding a date and a time.
  List<String> get dateTimeFormats =>
      _dateTimeFormats ??
      [
        DateTimeFormat.iso,
        for (final d in dateFormats)
          if (d != DateTimeFormat.iso && d != DateTimeFormat.minutes)
            for (final t in timeFormats)
              if (t != DateTimeFormat.iso && t != DateTimeFormat.minutes)
                '$d $t',
      ];

  /// Returns a copy with the given lists replaced.
  ScheduleFormats copyWith({
    List<String>? dateFormats,
    List<String>? timeFormats,
    List<String>? dateTimeFormats,
  }) => ScheduleFormats(
    dateFormats: dateFormats ?? this.dateFormats,
    timeFormats: timeFormats ?? this.timeFormats,
    dateTimeFormats: dateTimeFormats ?? _dateTimeFormats,
  );

  /// Encodes the lists as JSON.
  Map<String, Object?> toJson() => {
    'dateFormats': dateFormats,
    'timeFormats': timeFormats,
    'dateTimeFormats': ?_dateTimeFormats,
  };

  @override
  bool operator ==(Object other) =>
      other is ScheduleFormats &&
      _listEq(other.dateFormats, dateFormats) &&
      _listEq(other.timeFormats, timeFormats) &&
      _listEq(other._dateTimeFormats, _dateTimeFormats);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(dateFormats),
    Object.hashAll(timeFormats),
    _dateTimeFormats == null ? null : Object.hashAll(_dateTimeFormats),
  );

  static bool _listEq(List<String>? a, List<String>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Whether [pattern] compiles as a [DateTimeFormat].
bool isValidDateTimeFormat(String pattern) {
  try {
    DateTimeFormat(pattern);
    return true;
  } on FormatException {
    return false;
  }
}

/// Parses with each of [formats] in order and returns the first match. A
/// format that does not compile (see [isValidDateTimeFormat]) matches
/// nothing.
DateTimeParts? parseWithFormats(String text, Iterable<String> formats) {
  for (final f in formats) {
    final format = _cache.putIfAbsent(f, () {
      try {
        return DateTimeFormat(f);
      } on FormatException {
        return null;
      }
    });
    final parts = format?.parse(text);
    if (parts != null) return parts;
  }
  return null;
}

final Map<String, DateTimeFormat?> _cache = {};
