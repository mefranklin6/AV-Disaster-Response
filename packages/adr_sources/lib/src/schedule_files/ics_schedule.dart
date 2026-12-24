import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

import 'schedule_text.dart';

/// Reads an iCalendar (RFC 5545) file, keeping only what the priority
/// engine needs.
///
/// Read from each `VEVENT`: `LOCATION`, `DTSTART`, `DTEND` or `DURATION`,
/// `RRULE`, `RDATE`, `EXDATE`, `RECURRENCE-ID`, `STATUS`, `CATEGORIES`
/// (as the event type, when [useCategoriesAsEventType] is set) and `UID`
/// (kept only as a SHA-256 hash, to pair changed instances with their
/// series). Every other property is never read: `SUMMARY` (titles often
/// name people), `DESCRIPTION`, `COMMENT`, `ORGANIZER`, `ATTENDEE`,
/// `CONTACT`, `URL`, `ATTACH` and all `X-` properties. Components nested in
/// an event, such as `VALARM`, are skipped.
///
/// Time zones: `Z` times are exact. Floating times and times with a `TZID`
/// are read as wall-clock time on this PC. There is no time zone database
/// here, so a `TZID` is not converted; this is right when the campus and
/// the PC share a time zone, which the setup guide requires. `VTIMEZONE`
/// blocks are ignored.
///
/// All-day events (`VALUE=DATE`) are counted and ignored: they do not book
/// a room at a time. Cancelled events (`STATUS:CANCELLED`) are skipped.
IcsCalendar parseIcs(String text, {bool useCategoriesAsEventType = true}) {
  final parser = _IcsParser(useCategoriesAsEventType);
  parser.run(text);
  return parser.result();
}

/// Longest `CATEGORIES` value used as an event type; longer values are
/// dropped.
const int maxCategoryLength = 40;

/// A parsed iCalendar file with person data already removed.
@immutable
final class IcsCalendar {
  /// Creates a calendar.
  IcsCalendar({
    required List<IcsEvent> events,
    required List<ScheduleParseIssue> issues,
    required this.ignoredAllDay,
    required this.cancelled,
  }) : events = List.unmodifiable(events),
       issues = List.unmodifiable(issues);

  /// Timed events, recurring or not, including changed instances.
  final List<IcsEvent> events;

  /// Events that were skipped or only partly read. Reasons never quote the
  /// file's text.
  final List<ScheduleParseIssue> issues;

  /// All-day events, which are ignored.
  final int ignoredAllDay;

  /// Cancelled events and cancelled instances.
  final int cancelled;

  /// The bookings that overlap the local calendar day containing [day],
  /// with recurrences expanded, changed instances applied and excluded
  /// dates removed, sorted by start.
  List<ScheduleEntry> entriesOn(DateTime day, {required String sourceId}) {
    final local = day.toLocal();
    final from = DateTime(local.year, local.month, local.day);
    final to = DateTime(local.year, local.month, local.day + 1);
    final overridden = <String, List<DateTime>>{};
    for (final e in events) {
      if (e.recurrenceId case final rid?) {
        (overridden[e.uidHash ?? ''] ??= []).add(rid);
      }
    }
    final entries = <ScheduleEntry>[];
    for (final event in events) {
      if (event.isCancelled) continue;
      final replaced = event.recurrenceId == null
          ? overridden[event.uidHash ?? '\u0000'] ?? const <DateTime>[]
          : const <DateTime>[];
      for (final (start, end) in event.occurrencesBetween(from, to)) {
        if (replaced.any((r) => r.isAtSameMomentAs(start))) continue;
        entries.add(
          ScheduleEntry(
            sourceId: sourceId,
            locationText: event.location,
            start: start,
            end: end,
            eventType: event.eventType,
          ),
        );
      }
    }
    return entriesOnDay(entries, day);
  }
}

/// How often a series repeats.
enum IcsFrequency {
  /// Every `INTERVAL` days.
  daily,

  /// Every `INTERVAL` weeks.
  weekly,
}

/// A supported `RRULE`: `FREQ=DAILY` or `WEEKLY`, with `INTERVAL`, `COUNT`,
/// `UNTIL`, `BYDAY` (weekday names only), `BYMONTH` and `WKST`.
@immutable
final class IcsRecurrenceRule {
  /// Creates a rule.
  const IcsRecurrenceRule({
    required this.frequency,
    this.interval = 1,
    this.count,
    this.until,
    this.untilIsDate = false,
    this.byDay = const [],
    this.byMonth = const [],
    this.weekStart = DateTime.monday,
  });

  /// Daily or weekly.
  final IcsFrequency frequency;

  /// Repeat every this many days or weeks.
  final int interval;

  /// The most occurrences, counting the first.
  final int? count;

  /// The last allowed start, inclusive.
  final DateTime? until;

  /// Whether [until] was a date: the whole day is allowed.
  final bool untilIsDate;

  /// Weekdays ([DateTime.monday] to [DateTime.sunday]).
  final List<int> byDay;

  /// Months, 1 to 12.
  final List<int> byMonth;

  /// First day of the week, for `INTERVAL` above 1.
  final int weekStart;
}

/// One timed event: a single booking, a series, or a changed instance of a
/// series. It holds no title, description or people.
@immutable
final class IcsEvent {
  /// Creates an event.
  const IcsEvent({
    required this.line,
    required this.location,
    required this.start,
    required this.duration,
    this.durationDays = 0,
    this.eventType,
    this.rule,
    this.extraStarts = const [],
    this.excluded = const [],
    this.excludedDates = const [],
    this.uidHash,
    this.recurrenceId,
    this.isCancelled = false,
  });

  /// The 1-based line of its `BEGIN:VEVENT`.
  final int line;

  /// The `LOCATION`, unescaped.
  final String location;

  /// The first start: UTC for `Z` times, else local wall-clock time.
  final DateTime start;

  /// The exact part of the length.
  final Duration duration;

  /// Whole days of a `DURATION` such as `P1D`, added on the calendar.
  final int durationDays;

  /// The first `CATEGORIES` value, when used.
  final String? eventType;

  /// The repeat rule, if any.
  final IcsRecurrenceRule? rule;

  /// Extra starts from `RDATE`.
  final List<DateTime> extraStarts;

  /// Starts removed by `EXDATE`.
  final List<DateTime> excluded;

  /// Whole dates removed by `EXDATE;VALUE=DATE`.
  final List<DateTime> excludedDates;

  /// SHA-256 of the `UID`, never the UID itself.
  final String? uidHash;

  /// The instance of the series this event replaces, if it is a changed
  /// instance.
  final DateTime? recurrenceId;

  /// Whether `STATUS:CANCELLED`.
  final bool isCancelled;

  /// The end of an occurrence starting at [start].
  DateTime endFor(DateTime start) =>
      _shiftDays(start, durationDays).add(duration);

  /// Every occurrence that overlaps `[from, to)`, as start and end. A start
  /// given twice (such as an `RDATE` equal to a rule occurrence) counts
  /// once.
  Iterable<(DateTime, DateTime)> occurrencesBetween(
    DateTime from,
    DateTime to,
  ) sync* {
    final seen = <int>{};
    for (final s in _starts(to)) {
      if (!seen.add(s.microsecondsSinceEpoch)) continue;
      if (_isExcluded(s)) continue;
      final e = endFor(s);
      final overlaps =
          s.isBefore(to) && (e.isAfter(from) || (e == s && !s.isBefore(from)));
      if (overlaps) yield (s, e);
    }
  }

  bool _isExcluded(DateTime s) {
    if (excluded.any((x) => x.isAtSameMomentAs(s))) return true;
    final local = s.toLocal();
    return excludedDates.any(
      (d) =>
          d.year == local.year && d.month == local.month && d.day == local.day,
    );
  }

  // Starts in order, stopping at the first at or after [to]. RDATE starts
  // are added afterwards.
  Iterable<DateTime> _starts(DateTime to) sync* {
    yield start;
    final r = rule;
    if (r != null) {
      var produced = 1;
      bool allowed(DateTime t) {
        if (r.until case final until?) {
          if (r.untilIsDate) {
            final local = t.toLocal();
            final day = DateTime(local.year, local.month, local.day);
            if (day.isAfter(until)) return false;
          } else if (t.isAfter(until)) {
            return false;
          }
        }
        return true;
      }

      bool inMonth(DateTime t) =>
          r.byMonth.isEmpty || r.byMonth.contains(t.month);

      const maxSteps = 200000;
      switch (r.frequency) {
        case IcsFrequency.daily:
          for (var n = 1; n < maxSteps; n++) {
            final t = _shiftDays(start, n * r.interval);
            if (!allowed(t) || !t.isBefore(to)) break;
            if (r.byDay.isNotEmpty && !r.byDay.contains(t.weekday)) continue;
            if (!inMonth(t)) continue;
            if (r.count != null && produced >= r.count!) break;
            produced++;
            yield t;
          }
        case IcsFrequency.weekly:
          final days = r.byDay.isEmpty ? [start.weekday] : r.byDay;
          final offsets = [for (final d in days) (d - r.weekStart + 7) % 7]
            ..sort();
          final back = (start.weekday - r.weekStart + 7) % 7;
          final weekStart = _shiftDays(start, -back);
          var done = false;
          for (var w = 0; !done && w < maxSteps; w += r.interval) {
            for (final off in offsets) {
              final t = _shiftDays(weekStart, w * 7 + off);
              if (!t.isAfter(start)) continue;
              if (!allowed(t) || !t.isBefore(to)) {
                done = true;
                break;
              }
              if (!inMonth(t)) continue;
              if (r.count != null && produced >= r.count!) {
                done = true;
                break;
              }
              produced++;
              yield t;
            }
          }
      }
    }
    for (final extra in extraStarts) {
      if (!extra.isAtSameMomentAs(start)) yield extra;
    }
  }
}

// Moves [t] by whole calendar days, keeping its wall-clock time (so a
// local 09:00 stays 09:00 across a daylight-saving change).
DateTime _shiftDays(DateTime t, int days) => days == 0
    ? t
    : t.isUtc
    ? DateTime.utc(
        t.year,
        t.month,
        t.day + days,
        t.hour,
        t.minute,
        t.second,
        t.millisecond,
      )
    : DateTime(
        t.year,
        t.month,
        t.day + days,
        t.hour,
        t.minute,
        t.second,
        t.millisecond,
      );

/// One unfolded content line.
final class _Line {
  _Line(this.number, this.name, this.params, this.value);
  final int number;
  final String name;
  final Map<String, String> params;
  final String value;
}

/// Splits [text] into unfolded content lines, each with the physical line
/// number it starts on.
List<(int, String)> _unfold(String text) {
  final physical = const LineSplitter().convert(text);
  final result = <(int, String)>[];
  for (var i = 0; i < physical.length; i++) {
    final line = physical[i];
    if ((line.startsWith(' ') || line.startsWith('\t')) && result.isNotEmpty) {
      final (n, previous) = result.removeLast();
      result.add((n, previous + line.substring(1)));
    } else if (line.isNotEmpty) {
      result.add((i + 1, line));
    }
  }
  return result;
}

_Line? _parseLine(int number, String raw) {
  var i = 0;
  var inQuote = false;
  var nameEnd = -1;
  var colon = -1;
  for (; i < raw.length; i++) {
    final c = raw[i];
    if (c == '"') inQuote = !inQuote;
    if (inQuote) continue;
    if (c == ';' && nameEnd < 0) nameEnd = i;
    if (c == ':') {
      colon = i;
      break;
    }
  }
  if (colon < 0) return null;
  if (nameEnd < 0) nameEnd = colon;
  final name = raw.substring(0, nameEnd).trim().toUpperCase();
  final params = <String, String>{};
  if (nameEnd < colon) {
    final paramText = raw.substring(nameEnd + 1, colon);
    final parts = <String>[];
    final current = StringBuffer();
    var q = false;
    for (final c in paramText.split('')) {
      if (c == '"') q = !q;
      if (c == ';' && !q) {
        parts.add(current.toString());
        current.clear();
      } else {
        current.write(c);
      }
    }
    parts.add(current.toString());
    for (final p in parts) {
      final eq = p.indexOf('=');
      if (eq <= 0) continue;
      params[p.substring(0, eq).trim().toUpperCase()] = p
          .substring(eq + 1)
          .replaceAll('"', '')
          .trim();
    }
  }
  return _Line(number, name, params, raw.substring(colon + 1));
}

/// Unescapes an RFC 5545 TEXT value.
String _unescape(String value) {
  final out = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final c = value[i];
    if (c == r'\' && i + 1 < value.length) {
      final n = value[++i];
      out.write(switch (n) {
        'n' || 'N' => ' ',
        _ => n,
      });
    } else {
      out.write(c);
    }
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Splits an escaped TEXT list on unescaped commas.
List<String> _splitTextList(String value) {
  final parts = <String>[];
  final current = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final c = value[i];
    if (c == r'\' && i + 1 < value.length) {
      current
        ..write(c)
        ..write(value[++i]);
    } else if (c == ',') {
      parts.add(current.toString());
      current.clear();
    } else {
      current.write(c);
    }
  }
  parts.add(current.toString());
  return parts;
}

/// A date or date-time value.
final class _IcsTime {
  _IcsTime(this.value, {required this.isDate});
  final DateTime value;
  final bool isDate;
}

final RegExp _dateRe = RegExp(r'^(\d{4})(\d{2})(\d{2})$');
final RegExp _dateTimeRe = RegExp(
  r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$',
);

_IcsTime? _parseTime(String value, Map<String, String> params) {
  final v = value.trim().toUpperCase();
  final d = _dateRe.firstMatch(v);
  if (d != null) {
    final y = int.parse(d[1]!), m = int.parse(d[2]!), day = int.parse(d[3]!);
    if (!_validDate(y, m, day)) return null;
    return _IcsTime(DateTime(y, m, day), isDate: true);
  }
  if (params['VALUE']?.toUpperCase() == 'DATE') return null;
  final t = _dateTimeRe.firstMatch(v);
  if (t == null) return null;
  final parts = [for (var i = 1; i <= 6; i++) int.parse(t[i]!)];
  if (!_validDate(parts[0], parts[1], parts[2]) ||
      parts[3] > 23 ||
      parts[4] > 59 ||
      parts[5] > 60) {
    return null;
  }
  final second = parts[5] == 60 ? 59 : parts[5];
  // TZID and floating: local wall-clock time on this PC (see parseIcs).
  final time = t[7] == 'Z'
      ? DateTime.utc(parts[0], parts[1], parts[2], parts[3], parts[4], second)
      : DateTime(parts[0], parts[1], parts[2], parts[3], parts[4], second);
  return _IcsTime(time, isDate: false);
}

bool _validDate(int y, int m, int d) =>
    m >= 1 && m <= 12 && d >= 1 && d <= DateTime.utc(y, m + 1, 0).day;

final RegExp _durationRe = RegExp(
  r'^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
);

/// Parses an RFC 5545 duration as (days, exact time), or null.
(int, Duration)? _parseDuration(String value) {
  final m = _durationRe.firstMatch(value.trim().toUpperCase());
  if (m == null || value.trim().toUpperCase() == 'P') return null;
  int n(int g) => int.tryParse(m[g] ?? '') ?? 0;
  final sign = m[1] == '-' ? -1 : 1;
  final days = sign * (n(2) * 7 + n(3));
  final time = Duration(hours: n(4), minutes: n(5), seconds: n(6)) * sign;
  return (days, time);
}

const Set<String> _rfcFrequencies = {
  'SECONDLY',
  'MINUTELY',
  'HOURLY',
  'MONTHLY',
  'YEARLY',
};

const Set<String> _rfcRuleParts = {
  'BYSECOND',
  'BYMINUTE',
  'BYHOUR',
  'BYMONTHDAY',
  'BYYEARDAY',
  'BYWEEKNO',
  'BYSETPOS',
  'RSCALE',
  'SKIP',
};

const Map<String, int> _weekdays = {
  'MO': DateTime.monday,
  'TU': DateTime.tuesday,
  'WE': DateTime.wednesday,
  'TH': DateTime.thursday,
  'FR': DateTime.friday,
  'SA': DateTime.saturday,
  'SU': DateTime.sunday,
};

/// Raw values of one VEVENT, before validation.
final class _RawEvent {
  _RawEvent(this.line);
  final int line;
  _Line? dtStart;
  _Line? dtEnd;
  String? duration;
  String? location;
  String? category;
  String? rrule;
  String? uidHash;
  _Line? recurrenceId;
  bool cancelled = false;
  final List<_Line> rdates = [];
  final List<_Line> exdates = [];
}

final class _IcsParser {
  _IcsParser(this.useCategories);

  final bool useCategories;
  final List<IcsEvent> events = [];
  final List<ScheduleParseIssue> issues = [];
  int allDay = 0;
  int cancelled = 0;

  void run(String text) {
    final stack = <String>[];
    _RawEvent? current;
    var sawCalendar = false;
    for (final (number, raw) in _unfold(text)) {
      final line = _parseLine(number, raw);
      if (line == null) continue;
      if (line.name == 'BEGIN') {
        final component = line.value.trim().toUpperCase();
        if (component == 'VEVENT' && current != null) {
          // The previous event was never closed: report it and start over,
          // so its properties are not mixed with this one's.
          issues.add(
            ScheduleParseIssue(current.line, 'The event is not closed (END).'),
          );
          current = null;
          final open = stack.indexOf('VEVENT');
          if (open >= 0) stack.removeRange(open, stack.length);
        }
        stack.add(component);
        if (component == 'VCALENDAR') sawCalendar = true;
        if (component == 'VEVENT' && stack.length <= 2) {
          current = _RawEvent(number);
        }
        continue;
      }
      if (line.name == 'END') {
        final component = line.value.trim().toUpperCase();
        // Close the named component and anything left open inside it, so
        // one unclosed VALARM does not swallow the rest of the file.
        final at = stack.lastIndexOf(component);
        if (at >= 0) stack.removeRange(at, stack.length);
        if (component == 'VEVENT' &&
            current != null &&
            !stack.contains('VEVENT')) {
          _finish(current);
          current = null;
        }
        continue;
      }
      // Only properties directly inside the VEVENT; never VALARM and such.
      if (current == null || stack.isEmpty || stack.last != 'VEVENT') {
        continue;
      }
      _read(current, line);
    }
    if (!sawCalendar) {
      issues.add(
        const ScheduleParseIssue(1, 'The file is not an iCalendar file.'),
      );
    }
    if (current != null) {
      issues.add(
        ScheduleParseIssue(current.line, 'The event is not closed (END).'),
      );
    }
  }

  // Reads the allow-listed properties. Everything else, including SUMMARY,
  // DESCRIPTION, ORGANIZER, ATTENDEE, CONTACT and X- properties, is never
  // looked at.
  void _read(_RawEvent e, _Line line) {
    switch (line.name) {
      case 'DTSTART':
        e.dtStart = line;
      case 'DTEND':
        e.dtEnd = line;
      case 'DURATION':
        e.duration = line.value;
      case 'LOCATION':
        e.location = _unescape(line.value);
      case 'CATEGORIES':
        if (useCategories && e.category == null) {
          final first = _splitTextList(line.value)
              .map(_unescape)
              .firstWhere((c) => c.isNotEmpty, orElse: () => '');
          // A long value is more likely a title than a category; drop it
          // rather than shorten it, since a shortened title keeps names.
          if (first.isNotEmpty && first.length <= maxCategoryLength) {
            e.category = first;
          }
        }
      case 'RRULE':
        e.rrule = line.value;
      case 'RDATE':
        e.rdates.add(line);
      case 'EXDATE':
        e.exdates.add(line);
      case 'RECURRENCE-ID':
        e.recurrenceId = line;
      case 'STATUS':
        e.cancelled = line.value.trim().toUpperCase() == 'CANCELLED';
      case 'UID':
        e.uidHash = sha256.convert(utf8.encode(line.value.trim())).toString();
    }
  }

  void _issue(_RawEvent e, String reason, {bool skipped = true}) =>
      issues.add(ScheduleParseIssue(e.line, reason, skipped: skipped));

  void _finish(_RawEvent e) {
    final dtStart = e.dtStart;
    if (dtStart == null) {
      _issue(e, 'The event has no start (DTSTART).');
      return;
    }
    final start = _parseTime(dtStart.value, dtStart.params);
    if (start == null) {
      _issue(e, 'The event start (DTSTART) could not be read.');
      return;
    }
    if (start.isDate) {
      allDay++;
      return;
    }
    DateTime? recurrenceId;
    if (e.recurrenceId case final rid?) {
      recurrenceId = _parseTime(rid.value, rid.params)?.value;
      if (recurrenceId == null) {
        _issue(e, 'The changed instance (RECURRENCE-ID) could not be read.');
        return;
      }
    }
    if (e.cancelled) {
      cancelled++;
      if (recurrenceId != null) {
        // A cancelled instance still hides its slot in the series.
        events.add(
          IcsEvent(
            line: e.line,
            location: e.location ?? '',
            start: start.value,
            duration: Duration.zero,
            uidHash: e.uidHash,
            recurrenceId: recurrenceId,
            isCancelled: true,
          ),
        );
      }
      return;
    }
    final location = e.location;
    if (location == null || location.isEmpty) {
      _issue(e, 'The event has no location (LOCATION).');
      return;
    }

    var duration = Duration.zero;
    var durationDays = 0;
    if (e.dtEnd case final dtEnd?) {
      final end = _parseTime(dtEnd.value, dtEnd.params);
      if (end == null || end.isDate) {
        _issue(e, 'The event end (DTEND) could not be read.');
        return;
      }
      duration = end.value.difference(start.value);
      if (duration.isNegative) {
        _issue(e, 'The event ends before it starts.');
        return;
      }
    } else if (e.duration case final text?) {
      final parsed = _parseDuration(text);
      if (parsed == null || parsed.$1 < 0 || parsed.$2.isNegative) {
        _issue(e, 'The event length (DURATION) could not be read.');
        return;
      }
      (durationDays, duration) = parsed;
    }

    IcsRecurrenceRule? rule;
    if (e.rrule case final text? when recurrenceId == null) {
      rule = _parseRule(e, text);
    }

    final extra = <DateTime>[];
    for (final line in e.rdates) {
      for (final v in line.value.split(',')) {
        final t = _parseTime(v, line.params);
        if (t == null || t.isDate) {
          _issue(
            e,
            'An extra date (RDATE) could not be read and was left out.',
            skipped: false,
          );
        } else {
          extra.add(t.value);
        }
      }
    }
    final excluded = <DateTime>[];
    final excludedDates = <DateTime>[];
    for (final line in e.exdates) {
      for (final v in line.value.split(',')) {
        final t = _parseTime(v, line.params);
        if (t == null) {
          _issue(
            e,
            'An excluded date (EXDATE) could not be read.',
            skipped: false,
          );
        } else if (t.isDate) {
          excludedDates.add(t.value);
        } else {
          excluded.add(t.value);
        }
      }
    }

    events.add(
      IcsEvent(
        line: e.line,
        location: location,
        start: start.value,
        duration: duration,
        durationDays: durationDays,
        eventType: e.category,
        rule: rule,
        extraStarts: extra,
        excluded: excluded,
        excludedDates: excludedDates,
        uidHash: e.uidHash,
        recurrenceId: recurrenceId,
      ),
    );
  }

  IcsRecurrenceRule? _parseRule(_RawEvent e, String text) {
    final parts = <String, String>{};
    for (final p in text.split(';')) {
      final eq = p.indexOf('=');
      if (eq > 0) {
        parts[p.substring(0, eq).trim().toUpperCase()] = p
            .substring(eq + 1)
            .trim()
            .toUpperCase();
      }
    }
    void unsupported(String what) => _issue(
      e,
      'The repeat rule uses $what, which is not supported; only the first '
      'occurrence is used.',
      skipped: false,
    );

    final freq = switch (parts['FREQ']) {
      'DAILY' => IcsFrequency.daily,
      'WEEKLY' => IcsFrequency.weekly,
      _ => null,
    };
    if (freq == null) {
      // Name only RFC 5545 values; never repeat unknown text from the file.
      final f = parts['FREQ'];
      unsupported(
        _rfcFrequencies.contains(f) ? 'FREQ=$f' : 'an unrecognized FREQ',
      );
      return null;
    }
    const known = {
      'FREQ',
      'INTERVAL',
      'COUNT',
      'UNTIL',
      'BYDAY',
      'BYMONTH',
      'WKST',
    };
    final other = parts.keys.where((k) => !known.contains(k)).toList();
    if (other.isNotEmpty) {
      unsupported(
        other.every(_rfcRuleParts.contains)
            ? other.join(', ')
            : 'unrecognized rule parts',
      );
      return null;
    }
    final interval = int.tryParse(parts['INTERVAL'] ?? '1');
    final count = parts['COUNT'] == null ? null : int.tryParse(parts['COUNT']!);
    if (interval == null || interval < 1 || (count != null && count < 1)) {
      unsupported('an invalid INTERVAL or COUNT');
      return null;
    }
    if (parts['COUNT'] != null && count == null) {
      unsupported('an invalid COUNT');
      return null;
    }
    DateTime? until;
    var untilIsDate = false;
    if (parts['UNTIL'] case final u?) {
      final t = _parseTime(u, const {});
      if (t == null) {
        unsupported('an unreadable UNTIL');
        return null;
      }
      until = t.value;
      untilIsDate = t.isDate;
    }
    final byDay = <int>[];
    if (parts['BYDAY'] case final days?) {
      for (final d in days.split(',')) {
        final day = _weekdays[d.trim()];
        if (day == null) {
          unsupported('BYDAY with a position (such as 1MO)');
          return null;
        }
        byDay.add(day);
      }
    }
    final byMonth = <int>[];
    if (parts['BYMONTH'] case final months?) {
      for (final m in months.split(',')) {
        final month = int.tryParse(m.trim());
        if (month == null || month < 1 || month > 12) {
          unsupported('an invalid BYMONTH');
          return null;
        }
        byMonth.add(month);
      }
    }
    return IcsRecurrenceRule(
      frequency: freq,
      interval: interval,
      count: count,
      until: until,
      untilIsDate: untilIsDate,
      byDay: byDay,
      byMonth: byMonth,
      weekStart: _weekdays[parts['WKST']] ?? DateTime.monday,
    );
  }

  IcsCalendar result() => IcsCalendar(
    events: events,
    issues: issues,
    ignoredAllDay: allDay,
    cancelled: cancelled,
  );
}
