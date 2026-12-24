import 'package:meta/meta.dart';

import 'csv_reader.dart';
import 'date_time_format.dart';

/// A value the CSV import can read. Nothing else is ever kept.
enum ScheduleField {
  /// The whole location, such as `SCI 124` or `Science Hall - 124`.
  location('Location'),

  /// The building, joined with [room] when there is no location column.
  building('Building'),

  /// The room number, joined after [building].
  room('Room'),

  /// The date, when the start and end columns hold only a time.
  date('Date'),

  /// Start time or date-time.
  start('Start'),

  /// End time or date-time.
  end('End'),

  /// A category such as "Class" or "Exam".
  eventType('Event type'),

  /// Expected attendance.
  headcount('Headcount');

  const ScheduleField(this.label);

  /// Label for the mapping screen.
  final String label;
}

/// Compares header names case-insensitively, ignoring spaces, underscores
/// and punctuation: `Start Time`, `start_time` and `StartTime` are equal.
String normalizeHeader(String header) =>
    header.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Which file column feeds each [ScheduleField].
///
/// Columns are named by their header text, so a later export with the
/// columns in another order still maps. The importer reads only these
/// columns and drops every other one before anything is stored.
@immutable
final class ColumnMapping {
  /// Creates a mapping. It needs [start], [end], and either [location] or
  /// [building] and [room]; see [problems].
  const ColumnMapping({
    this.location,
    this.building,
    this.room,
    this.date,
    required this.start,
    required this.end,
    this.eventType,
    this.headcount,
    this.headerRow = 0,
    this.formats = const ScheduleFormats(),
  });

  /// Decodes a mapping written by [toJson].
  ///
  /// Throws [FormatException] when `start` or `end` is missing.
  factory ColumnMapping.fromJson(Object? json) {
    if (json is! Map) {
      throw const FormatException('A column mapping must be a JSON object.');
    }
    String? text(String key) {
      final v = json[key];
      return v is String && v.trim().isNotEmpty ? v : null;
    }

    final start = text('start');
    final end = text('end');
    if (start == null || end == null) {
      throw const FormatException(
        'A column mapping needs a start and an end column.',
      );
    }
    final headerRow = json['headerRow'];
    return ColumnMapping(
      location: text('location'),
      building: text('building'),
      room: text('room'),
      date: text('date'),
      start: start,
      end: end,
      eventType: text('eventType'),
      headcount: text('headcount'),
      headerRow: headerRow is int && headerRow >= 0 ? headerRow : 0,
      formats: ScheduleFormats.fromJson(json['formats']),
    );
  }

  /// The location column.
  final String? location;

  /// The building column.
  final String? building;

  /// The room column.
  final String? room;

  /// The date column, when start and end hold only times.
  final String? date;

  /// The start column.
  final String start;

  /// The end column.
  final String end;

  /// The optional event type column.
  final String? eventType;

  /// The optional headcount column.
  final String? headcount;

  /// The 0-based index of the header among the file's records, for exports
  /// with title lines above the header.
  final int headerRow;

  /// The formats tried for dates and times.
  final ScheduleFormats formats;

  /// The header mapped to [field], or null.
  String? columnFor(ScheduleField field) => switch (field) {
    ScheduleField.location => location,
    ScheduleField.building => building,
    ScheduleField.room => room,
    ScheduleField.date => date,
    ScheduleField.start => start,
    ScheduleField.end => end,
    ScheduleField.eventType => eventType,
    ScheduleField.headcount => headcount,
  };

  /// Every mapped field and its header.
  Map<ScheduleField, String> get columns => {
    for (final f in ScheduleField.values) f: ?columnFor(f),
  };

  /// What is wrong, in plain language; empty when the mapping is usable.
  ///
  /// It performs the following checks:
  /// 1. A location column, or a building and a room column, is chosen.
  /// 2. No mapped column looks like one that holds names or free text
  ///    ([isPersonColumn]), such as `Event Name` mapped as the event type.
  ///    Such a column is never imported.
  /// 3. Every date and time format can be read (no unclosed quote).
  List<String> get problems => [
    if (location == null && building == null && room == null)
      'Choose a location column, or a building and a room column.',
    // The header is not quoted: with a wrong header row it could be a data
    // cell holding a name.
    for (final MapEntry(key: field, value: header) in columns.entries)
      if (isPersonColumn(header))
        'The column chosen as the ${field.label.toLowerCase()} may contain '
            'names and cannot be imported. Choose another column.',
    for (final f in _invalidFormats()) 'The format "$f" has an unclosed quote.',
  ];

  // Combined date-time formats are built from the date and time lists, so
  // they are checked only when those are all valid (else each bad part
  // would be reported many times).
  Set<String> _invalidFormats() {
    final parts = {
      for (final f in [...formats.dateFormats, ...formats.timeFormats])
        if (!isValidDateTimeFormat(f)) f,
    };
    if (parts.isNotEmpty) return parts;
    return {
      for (final f in formats.dateTimeFormats)
        if (!isValidDateTimeFormat(f)) f,
    };
  }

  /// Returns a copy with the given fields replaced. Pass an empty string
  /// to clear an optional column.
  ColumnMapping copyWith({
    String? location,
    String? building,
    String? room,
    String? date,
    String? start,
    String? end,
    String? eventType,
    String? headcount,
    int? headerRow,
    ScheduleFormats? formats,
  }) {
    String? pick(String? next, String? current) =>
        next == null ? current : (next.isEmpty ? null : next);
    return ColumnMapping(
      location: pick(location, this.location),
      building: pick(building, this.building),
      room: pick(room, this.room),
      date: pick(date, this.date),
      start: start ?? this.start,
      end: end ?? this.end,
      eventType: pick(eventType, this.eventType),
      headcount: pick(headcount, this.headcount),
      headerRow: headerRow ?? this.headerRow,
      formats: formats ?? this.formats,
    );
  }

  /// Encodes the mapping as JSON, for `SourceConfig.options['csvMapping']`.
  Map<String, Object?> toJson() => {
    'location': ?location,
    'building': ?building,
    'room': ?room,
    'date': ?date,
    'start': start,
    'end': end,
    'eventType': ?eventType,
    'headcount': ?headcount,
    'headerRow': headerRow,
    'formats': formats.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is ColumnMapping &&
      other.location == location &&
      other.building == building &&
      other.room == room &&
      other.date == date &&
      other.start == start &&
      other.end == end &&
      other.eventType == eventType &&
      other.headcount == headcount &&
      other.headerRow == headerRow &&
      other.formats == formats;

  @override
  int get hashCode => Object.hash(
    location,
    building,
    room,
    date,
    start,
    end,
    eventType,
    headcount,
    headerRow,
    formats,
  );

  @override
  String toString() =>
      'ColumnMapping(${columns.entries.map((e) => '${e.key.name}: '
          '${e.value}').join(', ')})';
}

/// Header names that may hold people's names or free text. The preview
/// warns about them: "This column may contain names and will not be
/// imported". The allow-list ([ColumnMapping]) is the real guarantee; this
/// list only explains what is dropped.
const List<String> personColumnHints = [
  'Instructor',
  'Instructor Name',
  'Primary Instructor',
  'Faculty',
  'Teacher',
  'Professor',
  'Organizer',
  'Organiser',
  'Requestor',
  'Requester',
  'Scheduler',
  'Contact',
  'Contact Name',
  'Customer',
  'Owner',
  'Created By',
  'Modified By',
  'Email',
  'Phone',
  'Attendee',
  'Event Name',
  'Activity Name',
  'Title',
  'Summary',
  'Description',
  'Notes',
  'Comments',
];

final List<String> _personFragments = [
  for (final h in personColumnHints) normalizeHeader(h),
];

/// Whether [header] looks like a column that may hold names or free text.
bool isPersonColumn(String header) {
  final n = normalizeHeader(header);
  return n.isNotEmpty && _personFragments.any(n.contains);
}

/// A starting mapping for a known export, by header names.
///
/// **Every preset's header names are unverified guesses** from vendor field
/// names and help pages (see `docs/dev/vendor-apis/schedule-files.md`). The
/// user confirms the mapping in the preview.
@immutable
final class CsvPreset {
  /// Creates a preset.
  const CsvPreset({
    required this.id,
    required this.label,
    required this.headers,
    required this.basis,
    this.formats = const ScheduleFormats(),
    this.verified = false,
  });

  /// Stable identifier, such as `25live-report`.
  final String id;

  /// Name shown to the user.
  final String label;

  /// Candidate header names for each field, best first.
  final Map<ScheduleField, List<String>> headers;

  /// Where the header names come from.
  final String basis;

  /// Formats the export is expected to use.
  final ScheduleFormats formats;

  /// Whether the header names were checked against a real export. False
  /// for every preset so far.
  final bool verified;

  /// Maps [fileHeaders] with this preset, or returns null when the file
  /// lacks a location (or building and room), a start or an end column.
  ColumnMapping? mappingFor(List<String> fileHeaders, {int headerRow = 0}) {
    final found = matchFields(fileHeaders);
    final start = found[ScheduleField.start];
    final end = found[ScheduleField.end];
    final useParts =
        found.containsKey(ScheduleField.building) &&
        found.containsKey(ScheduleField.room);
    // A lone room column is the whole location.
    final location = found[ScheduleField.location] ?? found[ScheduleField.room];
    if (start == null || end == null || (!useParts && location == null)) {
      return null;
    }
    return ColumnMapping(
      location: useParts ? null : location,
      building: useParts ? found[ScheduleField.building] : null,
      room: useParts ? found[ScheduleField.room] : null,
      date: found[ScheduleField.date],
      start: start,
      end: end,
      eventType: found[ScheduleField.eventType],
      headcount: found[ScheduleField.headcount],
      headerRow: headerRow,
      formats: formats,
    );
  }

  /// The file header matched to each field this preset knows.
  Map<ScheduleField, String> matchFields(List<String> fileHeaders) {
    final byNorm = <String, String>{};
    for (final h in fileHeaders) {
      byNorm.putIfAbsent(normalizeHeader(h), () => h);
    }
    final used = <String>{};
    final result = <ScheduleField, String>{};
    for (final MapEntry(key: field, value: names) in headers.entries) {
      for (final name in names) {
        final header = byNorm[normalizeHeader(name)];
        if (header != null && used.add(header)) {
          result[field] = header;
          break;
        }
      }
    }
    return result;
  }

  @override
  String toString() => 'CsvPreset($id)';
}

/// The built-in presets.
abstract final class CsvPresets {
  /// Plain column names: `Room` or `Location`, `Date`, `Start`, `End`.
  static const CsvPreset generic = CsvPreset(
    id: 'generic',
    label: 'Generic',
    basis: 'Fallback with common column names.',
    headers: {
      ScheduleField.location: ['Location', 'Space'],
      ScheduleField.building: ['Building'],
      ScheduleField.room: ['Room Number', 'Room'],
      ScheduleField.date: ['Date'],
      ScheduleField.start: ['Start', 'Start Time', 'Begin', 'From'],
      ScheduleField.end: ['End', 'End Time', 'Finish', 'To'],
      ScheduleField.eventType: ['Type', 'Event Type', 'Category'],
      ScheduleField.headcount: [
        'Headcount',
        'Head Count',
        'Attendance',
        'Enrollment',
        'Expected',
      ],
    },
  );

  /// 25Live report or export. **Unverified guesses** from 25Live UI terms;
  /// export headers vary by report.
  static const CsvPreset liveReport25 = CsvPreset(
    id: '25live-report',
    label: '25Live report export (unverified)',
    basis:
        '25Live UI terms such as "Expected Head Count", from vendor and '
        'customer help pages. Not checked against a real export.',
    headers: {
      ScheduleField.location: [
        'Location',
        'Space',
        'Space Name',
        'Location Name',
      ],
      ScheduleField.date: ['Date', 'Event Date', 'Reservation Date'],
      ScheduleField.start: [
        'Start',
        'Start Time',
        'Reservation Start',
        'Event Start',
      ],
      ScheduleField.end: ['End', 'End Time', 'Reservation End', 'Event End'],
      ScheduleField.headcount: [
        'Expected Head Count',
        'Headcount',
        'Expected Attendance',
        'Registered Head Count',
      ],
      ScheduleField.eventType: ['Event Type'],
    },
  );

  /// 25Live Publisher CSV: one row per occurrence. **Unverified.**
  static const CsvPreset livePublisher25 = CsvPreset(
    id: '25live-publisher',
    label: '25Live Publisher CSV (unverified)',
    basis:
        'Vendor help: start and end dates, title, location, description and '
        'custom fields, one row per occurrence. Not checked against a real '
        'export.',
    headers: {
      ScheduleField.location: ['Location'],
      ScheduleField.date: ['Start Date'],
      ScheduleField.start: ['Start Time'],
      ScheduleField.end: ['End Time'],
      ScheduleField.eventType: ['Event Type'],
    },
  );

  /// Astra Schedule report export, using `calendarList` field names.
  /// **Unverified**: report exports may use friendlier labels.
  static const CsvPreset astraReport = CsvPreset(
    id: 'astra-report',
    label: 'Astra report export (unverified)',
    basis:
        'Astra Schedule 8 calendarList field names. Report exports may use '
        'friendlier labels. Not checked against a real export.',
    headers: {
      ScheduleField.building: ['BuildingCode', 'Building Code'],
      ScheduleField.room: ['RoomNumber', 'Room Number'],
      ScheduleField.location: ['LocationName', 'RoomName', 'Location'],
      ScheduleField.date: ['StartDate', 'Start Date'],
      ScheduleField.start: ['StartMinute', 'StartDateTime', 'Start Time'],
      ScheduleField.end: ['EndMinute', 'EndDateTime', 'End Time'],
      ScheduleField.headcount: ['Enrollment', 'MaxEnrollment', 'MaxAttendance'],
      ScheduleField.eventType: ['MeetingType', 'EventType', 'Meeting Type'],
    },
    formats: ScheduleFormats(
      timeFormats: [
        DateTimeFormat.minutes,
        ...ScheduleFormats.defaultTimeFormats,
      ],
    ),
  );

  /// Every built-in preset, most specific first.
  static const List<CsvPreset> all = [
    astraReport,
    liveReport25,
    livePublisher25,
    generic,
  ];

  /// The preset with [id], or null.
  static CsvPreset? byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// What sniffing a CSV file's header suggests.
@immutable
final class CsvSniffResult {
  /// Creates a result.
  const CsvSniffResult({
    required this.delimiter,
    required this.headerRow,
    required this.headers,
    required this.preset,
    required this.mapping,
    required this.personColumns,
    required this.unmappedColumns,
  });

  /// The delimiter found.
  final String delimiter;

  /// The 0-based record index of the header.
  final int headerRow;

  /// The header cells, trimmed.
  final List<String> headers;

  /// The preset that matched best, or null when none could map the file.
  final CsvPreset? preset;

  /// The suggested mapping, or null. The user confirms it.
  final ColumnMapping? mapping;

  /// Headers that may hold names: "This column may contain names and will
  /// not be imported".
  final List<String> personColumns;

  /// Headers the suggested mapping leaves out. They are dropped on import.
  final List<String> unmappedColumns;
}

/// Looks at the first records of [text] and suggests a mapping.
///
/// It performs the following:
/// 1. Detects the delimiter.
/// 2. Finds the header among the first ten records: the one that matches
///    the most known column names (exports may have title lines above it).
/// 3. Tries each of [presets] and keeps the one that maps the most fields.
/// 4. Looks at sample dates and puts day-first (`d/M/yyyy`) ahead when a
///    first number above 12 shows the file is not month-first.
/// 5. Lists the columns that may hold names, and the unmapped ones.
CsvSniffResult sniffScheduleCsv(
  String text, {
  List<CsvPreset> presets = CsvPresets.all,
}) {
  final delimiter = detectCsvDelimiter(text);
  final records = readCsv(text, delimiter, maxRecords: 60);
  final known = {
    for (final p in presets)
      for (final names in p.headers.values)
        for (final n in names) normalizeHeader(n),
  };
  var headerRow = 0;
  var bestHits = 0;
  for (var i = 0; i < records.length && i < 10; i++) {
    final hits = records[i].cells
        .where((c) => known.contains(normalizeHeader(c)))
        .length;
    if (hits > bestHits) {
      bestHits = hits;
      headerRow = i;
    }
  }
  final headers = records.isEmpty
      ? const <String>[]
      : [for (final c in records[headerRow].cells) c.trim()];

  CsvPreset? bestPreset;
  ColumnMapping? bestMapping;
  var bestCount = 0;
  for (final preset in presets) {
    final mapping = preset.mappingFor(headers, headerRow: headerRow);
    if (mapping == null) continue;
    final count = mapping.columns.length;
    if (count > bestCount) {
      bestCount = count;
      bestPreset = preset;
      bestMapping = mapping;
    }
  }

  if (bestMapping?.date case final dateColumn?) {
    final index = headers.indexWhere((h) => h == dateColumn);
    final samples = [
      for (final r in records.skip(headerRow + 1))
        if (index >= 0 && index < r.cells.length) r.cells[index],
    ];
    if (looksDayFirst(samples)) {
      final formats = bestMapping!.formats;
      bestMapping = bestMapping.copyWith(
        formats: formats.copyWith(
          dateFormats: ['d/M/yyyy', 'd/M/yy', ...formats.dateFormats],
        ),
      );
    }
  }

  final mapped = bestMapping?.columns.values.toSet() ?? const <String>{};
  return CsvSniffResult(
    delimiter: delimiter,
    headerRow: headerRow,
    headers: headers,
    preset: bestPreset,
    mapping: bestMapping,
    personColumns: [
      for (final h in headers)
        if (!mapped.contains(h) && isPersonColumn(h)) h,
    ],
    unmappedColumns: [
      for (final h in headers)
        if (h.isNotEmpty && !mapped.contains(h)) h,
    ],
  );
}

/// Whether slash dates in [samples] are day-first: some first number is
/// above 12 and no second number is.
bool looksDayFirst(Iterable<String> samples) {
  final pattern = RegExp(r'^\s*(\d{1,2})[/.](\d{1,2})[/.]\d{2,4}');
  var firstOver12 = false;
  for (final s in samples) {
    final m = pattern.firstMatch(s);
    if (m == null) continue;
    if (int.parse(m[2]!) > 12) return false;
    if (int.parse(m[1]!) > 12) firstOver12 = true;
  }
  return firstOver12;
}
