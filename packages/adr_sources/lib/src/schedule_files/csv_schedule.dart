import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

import 'csv_mapping.dart';
import 'csv_reader.dart';
import 'date_time_format.dart';
import 'schedule_text.dart';

/// The result of reading a schedule CSV with a [ColumnMapping].
@immutable
final class CsvParseResult {
  /// Creates a result.
  const CsvParseResult({
    required this.entries,
    required this.issues,
    required this.rowsRead,
    required this.delimiter,
    required this.droppedColumns,
    required this.personColumns,
  });

  /// The bookings read, in file order. Each holds only location, start,
  /// end, event type and headcount.
  final List<ScheduleEntry> entries;

  /// Rows that were skipped, or kept with a value missing. Reasons never
  /// quote cell values.
  final List<ScheduleParseIssue> issues;

  /// Data rows read after the header, not counting blank rows.
  final int rowsRead;

  /// The delimiter used.
  final String delimiter;

  /// Header names of the columns that were not mapped and so were dropped.
  final List<String> droppedColumns;

  /// Dropped columns that may hold names, for the preview warning.
  final List<String> personColumns;

  /// Issues for rows that were left out.
  Iterable<ScheduleParseIssue> get skipped => issues.where((i) => i.skipped);

  /// Whether the mapping did not fit the file at all (a mapped column is
  /// missing), so no row could be read.
  bool get mappingFailed => rowsRead == 0 && issues.isNotEmpty;
}

/// Longest event type kept. A longer value is more likely a misplaced
/// title (which can name people) than a category, so it is dropped, not
/// shortened: a shortened title would still carry the name.
const int maxEventTypeLength = 40;

/// Reads a schedule CSV [text] with [mapping].
///
/// Only the mapped columns are read. Every other column, such as an
/// instructor or a title, is dropped before any value is kept. Times are
/// local wall-clock time on this PC unless a cell holds an ISO 8601 time
/// with `Z` or an offset.
///
/// It performs the following for each data row after the header:
/// 1. Builds the location from the location column, or from the building
///    and room columns joined with a space. A row without one is skipped.
/// 2. Reads the date, if mapped, with `formats.dateFormats`, or the date
///    part of a date-time (`formats.dateTimeFormats`), as spreadsheets
///    often write `1/11/2027 0:00`.
/// 3. Reads start and end: a time (`formats.timeFormats`) on the row's
///    date, or a date-time (`formats.dateTimeFormats`). A time-only end
///    before the start means the booking runs past midnight.
/// 4. Reads the optional headcount (digits, commas allowed) and event type
///    (left out when longer than [maxEventTypeLength]).
///
/// [delimiter] defaults to the one [detectCsvDelimiter] finds.
CsvParseResult parseScheduleCsv(
  String text,
  ColumnMapping mapping, {
  required String sourceId,
  String? delimiter,
}) {
  final sep = delimiter ?? detectCsvDelimiter(text);
  final records = readCsv(text, sep);
  if (records.length <= mapping.headerRow) {
    return CsvParseResult(
      entries: const [],
      issues: const [ScheduleParseIssue(1, 'The file has no header row.')],
      rowsRead: 0,
      delimiter: sep,
      droppedColumns: const [],
      personColumns: const [],
    );
  }
  final headerRecord = records[mapping.headerRow];
  final headers = [for (final c in headerRecord.cells) c.trim()];
  final normalized = [for (final h in headers) normalizeHeader(h)];

  final index = <ScheduleField, int>{};
  final missing = <String>[];
  for (final MapEntry(key: field, value: header) in mapping.columns.entries) {
    var i = headers.indexOf(header.trim());
    if (i < 0) i = normalized.indexOf(normalizeHeader(header));
    if (i < 0) {
      missing.add(field.label.toLowerCase());
    } else {
      index[field] = i;
    }
  }
  final used = index.values.toSet();
  final dropped = [
    for (var i = 0; i < headers.length; i++)
      if (!used.contains(i) && headers[i].isNotEmpty) headers[i],
  ];
  final person = [
    for (final h in dropped)
      if (isPersonColumn(h)) h,
  ];
  final problems = [
    ...mapping.problems,
    if (missing.isNotEmpty)
      'The ${missing.join(', ')} column${missing.length == 1 ? ' is' : 's are'}'
          ' not in the file header.',
  ];
  if (problems.isNotEmpty) {
    return CsvParseResult(
      entries: const [],
      issues: [
        for (final p in problems) ScheduleParseIssue(headerRecord.line, p),
      ],
      rowsRead: 0,
      delimiter: sep,
      droppedColumns: dropped,
      personColumns: person,
    );
  }

  final entries = <ScheduleEntry>[];
  final issues = <ScheduleParseIssue>[];
  var rows = 0;
  for (final record in records.skip(mapping.headerRow + 1)) {
    if (record.isBlank) continue;
    rows++;
    // Copy only the mapped cells; the rest of the row is never read.
    final row = <ScheduleField, String>{
      for (final MapEntry(key: field, value: i) in index.entries)
        field: i < record.cells.length ? record.cells[i].trim() : '',
    };
    final outcome = _readRow(row, mapping.formats, sourceId);
    switch (outcome) {
      case _Skip(:final reason):
        issues.add(ScheduleParseIssue(record.line, reason));
      case _Keep(:final entry, :final note):
        entries.add(entry);
        if (note != null) {
          issues.add(ScheduleParseIssue(record.line, note, skipped: false));
        }
    }
  }
  return CsvParseResult(
    entries: entries,
    issues: issues,
    rowsRead: rows,
    delimiter: sep,
    droppedColumns: dropped,
    personColumns: person,
  );
}

sealed class _Outcome {}

final class _Skip extends _Outcome {
  _Skip(this.reason);
  final String reason;
}

final class _Keep extends _Outcome {
  _Keep(this.entry, [this.note]);
  final ScheduleEntry entry;
  final String? note;
}

// Day letters of a weekly meeting pattern, such as MWF, TR or TuTh,
// followed by a space, a digit or the end. Weekday names such as "Mon" do
// not match.
final RegExp _meetingPattern = RegExp(
  r'^(?:M|T|W|R|F|S|U|Mo|Tu|We|Th|Fr|Sa|Su)+(?=\s|\d|$)',
);

bool _looksLikePattern(String value) => _meetingPattern.hasMatch(value.trim());

_Outcome _readRow(
  Map<ScheduleField, String> row,
  ScheduleFormats formats,
  String sourceId,
) {
  String? cell(ScheduleField f) {
    final v = row[f];
    return v == null || v.isEmpty ? null : v;
  }

  final building = cell(ScheduleField.building);
  final room = cell(ScheduleField.room);
  final location =
      cell(ScheduleField.location) ??
      ([?building, ?room].isEmpty ? null : [?building, ?room].join(' '));
  if (location == null) return _Skip('No location.');

  final startText = cell(ScheduleField.start);
  final endText = cell(ScheduleField.end);
  if (startText == null) return _Skip('No start time.');
  if (endText == null) return _Skip('No end time.');

  DateTimeParts? date;
  final dateText = cell(ScheduleField.date);
  if (row.containsKey(ScheduleField.date)) {
    if (dateText == null) return _Skip('No date.');
    date = parseWithFormats(dateText, formats.dateFormats);
    if (date == null || !date.hasDate) {
      final full = parseWithFormats(dateText, formats.dateTimeFormats);
      if (full != null && full.hasDate && full.instant == null) {
        date = DateTimeParts(year: full.year, month: full.month, day: full.day);
      }
    }
    if (date == null || !date.hasDate) {
      if (_looksLikePattern(dateText)) {
        return _Skip(
          'The date is a repeating meeting pattern (such as MWF), which '
          'is not supported. Export one row per meeting.',
        );
      }
      return _Skip(
        'The date does not match the date formats '
        '(${formats.dateFormats.join(', ')}).',
      );
    }
  }

  final start = _moment(startText, date, formats);
  if (start == null) {
    return _Skip(_timeReason('start', startText, date, formats));
  }
  var end = _moment(endText, date, formats);
  if (end == null) return _Skip(_timeReason('end', endText, date, formats));

  if (end.isBefore(start)) {
    final endOnlyTime = parseWithFormats(endText, formats.timeFormats) != null;
    if (date != null && endOnlyTime) {
      // A time-only end before the start runs past midnight.
      end = _moment(endText, _nextDay(date), formats)!;
    }
    if (end.isBefore(start)) return _Skip('The end is before the start.');
  }

  final notes = <String>[];
  int? headcount;
  final headText = cell(ScheduleField.headcount);
  if (headText != null) {
    headcount = int.tryParse(headText.replaceAll(RegExp(r'[,\s]'), ''));
    if (headcount == null || headcount < 0) {
      headcount = null;
      notes.add(
        'The headcount is not a whole number; the row was kept without it.',
      );
    }
  }
  var type = cell(ScheduleField.eventType);
  if (type != null && type.length > maxEventTypeLength) {
    type = null;
    notes.add(
      'The event type is longer than $maxEventTypeLength characters and may '
      'be a title; the row was kept without it.',
    );
  }
  final note = notes.isEmpty ? null : notes.join(' ');
  return _Keep(
    ScheduleEntry(
      sourceId: sourceId,
      locationText: location,
      start: start,
      end: end,
      eventType: type,
      headcount: headcount,
    ),
    note,
  );
}

String _timeReason(
  String which,
  String text,
  DateTimeParts? date,
  ScheduleFormats formats,
) {
  if (_looksLikePattern(text)) {
    return 'The $which is a repeating meeting pattern (such as MWF), which '
        'is not supported. Export one row per meeting.';
  }
  if (date == null && parseWithFormats(text, formats.timeFormats) != null) {
    return 'The $which has a time but no date. Map a date column.';
  }
  return date == null
      ? 'The $which does not match the date-time formats.'
      : 'The $which does not match the time formats '
            '(${formats.timeFormats.join(', ')}).';
}

DateTimeParts _nextDay(DateTimeParts d) {
  final next = DateTime(d.year!, d.month!, (d.day ?? 1) + 1);
  return DateTimeParts(year: next.year, month: next.month, day: next.day);
}

// Reads a start or end cell on [date] (if mapped) as a local moment.
DateTime? _moment(String text, DateTimeParts? date, ScheduleFormats formats) {
  if (date != null) {
    final time = parseWithFormats(text, formats.timeFormats);
    if (time != null && time.hour != null && !time.hasDate) {
      return DateTime(
        date.year!,
        date.month!,
        date.day ?? 1,
        time.hour!,
        time.minute ?? 0,
        time.second ?? 0,
      );
    }
  }
  final full = parseWithFormats(text, formats.dateTimeFormats);
  if (full == null || !full.hasDate || !full.hasTime) return null;
  if (full.instant case final instant?) return instant.toLocal();
  return DateTime(
    full.year!,
    full.month!,
    full.day ?? 1,
    full.hour!,
    full.minute ?? 0,
    full.second ?? 0,
  );
}
