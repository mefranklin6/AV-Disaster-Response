import 'package:adr_core/adr_core.dart';

import 'astra_api.dart';

/// One page of `calendarList` rows, reduced to schedule entries.
final class AstraCalendarPage {
  /// Creates a page result.
  const AstraCalendarPage({
    required this.entries,
    required this.rowCount,
    required this.totalRecords,
    required this.skippedNoLocation,
    required this.skippedCancelled,
    required this.skippedInvalid,
  });

  /// Entries read from the page, with their Astra row IDs (or `null` when a
  /// row had none).
  final List<(String?, ScheduleEntry)> entries;

  /// Rows in the page's `data` array, kept or not.
  final int rowCount;

  /// The server's `totalRecords`, when it sent one.
  final int? totalRecords;

  /// Rows with no building and no room.
  final int skippedNoLocation;

  /// Rows marked cancelled.
  final int skippedCancelled;

  /// Rows whose date or minutes could not be read.
  final int skippedInvalid;
}

/// Reads one `calendarList` response body.
///
/// It performs the following:
/// 1. Requires a JSON object with a `data` array; anything else throws
///    [SourceProtocolException] (an HTML error page, or a JSON error with
///    `Message` or `ErrorCode`).
/// 2. Maps columns with the response's `fields` key when present, else by
///    the order of [requested]. Rows may also be JSON objects keyed by
///    alias.
/// 3. Reads **only** the [requested] aliases. Any other column, such as an
///    instructor or title the server sent unasked, is never read or copied.
/// 4. Builds the location as `"<BuildingCode> <RoomNumber>"`, and the
///    times from `StartDate` + `StartMinute` as local wall-clock time on
///    this PC (see the time zone note in `AstraSource`).
/// 5. Skips cancelled rows and rows with no location.
AstraCalendarPage parseAstraCalendarPage(
  Object? body, {
  required List<AstraField> requested,
  required String sourceId,
}) {
  if (body is! Map || body['data'] is! List) {
    throw SourceProtocolException(
      'Astra did not return schedule data (no "data" list in the answer).',
      sourceId: sourceId,
    );
  }
  final data = body['data'] as List;
  final columns = _columnIndex(body['fields'], requested);

  final entries = <(String?, ScheduleEntry)>[];
  var noLocation = 0;
  var cancelled = 0;
  var invalid = 0;
  for (final raw in data) {
    final row = _Row(raw, columns);
    if (row.isEmpty) {
      invalid++;
      continue;
    }
    if (_bool(row[AstraApi.cancelled]) == true ||
        _isCancelledState(row[AstraApi.currentState])) {
      cancelled++;
      continue;
    }
    final building = _text(row[AstraApi.buildingCode]);
    final room = _text(row[AstraApi.roomNumber]);
    if (building == null && room == null) {
      noLocation++;
      continue;
    }
    final startDay = _date(row[AstraApi.startDate]);
    final endDay = _date(row[AstraApi.endDate]) ?? startDay;
    final startMin = _int(row[AstraApi.startMinute]);
    final endMin = _int(row[AstraApi.endMinute]);
    if (startDay == null ||
        endDay == null ||
        startMin == null ||
        endMin == null ||
        startMin < 0 ||
        endMin < 0 ||
        startMin > 1440 ||
        endMin > 1440) {
      invalid++;
      continue;
    }
    // The DateTime constructor normalizes minute overflow on the wall clock,
    // so 08:00 stays 08:00 on a daylight-saving changeover day.
    final start = DateTime(startDay.$1, startDay.$2, startDay.$3, 0, startMin);
    final end = DateTime(endDay.$1, endDay.$2, endDay.$3, 0, endMin);
    if (end.isBefore(start)) {
      invalid++;
      continue;
    }
    final code = _int(row[AstraApi.activityTypeCode]);
    entries.add((
      _text(row[AstraApi.activityId]),
      ScheduleEntry(
        sourceId: sourceId,
        locationText: [?building, ?room].join(' '),
        start: start,
        end: end,
        eventType: _eventType(row, code),
        headcount: _headcount(row),
      ),
    ));
  }
  return AstraCalendarPage(
    entries: entries,
    rowCount: data.length,
    totalRecords: _int(body['totalRecords']),
    skippedNoLocation: noLocation,
    skippedCancelled: cancelled,
    skippedInvalid: invalid,
  );
}

/// Maps each requested alias (lower case) to its column position.
Map<String, int> _columnIndex(Object? fieldsKey, List<AstraField> requested) {
  final names = switch (fieldsKey) {
    String() when fieldsKey.trim().isNotEmpty => fieldsKey.split(','),
    List() when fieldsKey.isNotEmpty => [for (final f in fieldsKey) '$f'],
    _ => null,
  };
  if (names == null) {
    return {
      for (var i = 0; i < requested.length; i++)
        requested[i].alias.toLowerCase(): i,
    };
  }
  final index = <String, int>{};
  for (var i = 0; i < names.length; i++) {
    final name = names[i].trim().toLowerCase();
    final alias = name.split(':').first;
    for (final field in requested) {
      final a = field.alias.toLowerCase();
      if (index.containsKey(a)) continue;
      if (name == a ||
          alias == a ||
          name == field.spec.toLowerCase() ||
          name == field.path.toLowerCase()) {
        index[a] = i;
      }
    }
  }
  return index;
}

/// One row, readable by requested alias only.
final class _Row {
  _Row(Object? raw, Map<String, int> columns)
    : _values = switch (raw) {
        List() => {
          for (final MapEntry(:key, :value) in columns.entries)
            if (value < raw.length) key: raw[value],
        },
        Map() => {
          for (final MapEntry(key: k, :value) in raw.entries)
            if (columns.containsKey('$k'.toLowerCase()))
              '$k'.toLowerCase(): value,
        },
        _ => const {},
      };

  final Map<String, Object?> _values;

  bool get isEmpty => _values.isEmpty;

  Object? operator [](String alias) => _values[alias.toLowerCase()];
}

String? _text(Object? value) {
  final text = switch (value) {
    String() => value.trim(),
    num() => '$value',
    _ => null,
  };
  return text == null || text.isEmpty ? null : text;
}

int? _int(Object? value) => switch (value) {
  int() => value,
  double() when value == value.truncateToDouble() && value.isFinite =>
    value.toInt(),
  String() => int.tryParse(value.trim()),
  _ => null,
};

bool? _bool(Object? value) => switch (value) {
  bool() => value,
  num() => value != 0,
  String() => switch (value.trim().toLowerCase()) {
    'true' || '1' || 'yes' => true,
    'false' || '0' || 'no' || '' => false,
    _ => null,
  },
  _ => null,
};

bool _isCancelledState(Object? value) =>
    value is String && value.toLowerCase().contains('cancel');

final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

(int, int, int)? _date(Object? value) {
  if (value is! String) return null;
  final m = _datePattern.firstMatch(value.trim());
  if (m == null) return null;
  return (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

String? _eventType(_Row row, int? code) {
  final meeting = _text(row[AstraApi.meetingType]);
  final event = _text(row[AstraApi.eventType]);
  return switch (code) {
    1 => meeting ?? 'Class',
    2 => event ?? 'Event',
    _ => meeting ?? event,
  };
}

int? _headcount(_Row row) {
  for (final alias in [
    AstraApi.enrollment,
    AstraApi.eventAttendance,
    AstraApi.maxEnrollment,
  ]) {
    final value = _int(row[alias]);
    if (value != null && value > 0) return value;
  }
  return null;
}
