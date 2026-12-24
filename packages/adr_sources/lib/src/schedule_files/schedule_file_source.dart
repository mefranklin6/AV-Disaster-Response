import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';

import 'csv_mapping.dart';
import 'csv_schedule.dart';
import 'ics_schedule.dart';
import 'schedule_text.dart';

/// The file formats a schedule file source reads.
enum ScheduleFileFormat {
  /// Comma, semicolon or tab separated values with a column mapping.
  csv,

  /// iCalendar (RFC 5545).
  ics,
}

/// [SourceConfig.options] keys for schedule file sources. None is secret.
abstract final class ScheduleFileOptions {
  /// The full path of the file, such as `C:\Schedules\today.csv`.
  static const String path = 'path';

  /// `csv` or `ics`. When missing, the file extension decides (`.ics` and
  /// `.ical` are ICS; anything else is CSV).
  static const String format = 'format';

  /// The CSV [ColumnMapping] as JSON (see [ColumnMapping.toJson]), as an
  /// object or as a JSON string.
  static const String csvMapping = 'csvMapping';

  /// A preset ID from [CsvPresets], used when no mapping is stored.
  static const String csvPreset = 'csvPreset';

  /// Whether ICS `CATEGORIES` becomes the event type (default true).
  static const String useCategories = 'useCategories';
}

/// Builds a schedule source for a CSV or ICS file from [config]; matches
/// [ScheduleSourceFactory]. [secrets] is not used: files have no secret.
///
/// A missing path or mapping does not throw here: [ScheduleSource.testConnection]
/// reports it and [ScheduleSource.entriesFor] throws [SourceConfigException].
ScheduleSource createScheduleFileSource(
  SourceConfig config,
  SecretResolver secrets,
) {
  final o = config.options;
  final path = o[ScheduleFileOptions.path];
  final pathText = path is String && path.trim().isNotEmpty
      ? path.trim()
      : null;
  final formatOption = o[ScheduleFileOptions.format];
  final format = switch (formatOption is String
      ? formatOption.trim().toLowerCase()
      : null) {
    'csv' => ScheduleFileFormat.csv,
    'ics' || 'ical' => ScheduleFileFormat.ics,
    _ => scheduleFileFormatFor(pathText ?? ''),
  };
  if (format == ScheduleFileFormat.ics) {
    return IcsScheduleSource(
      id: config.id,
      path: pathText,
      useCategoriesAsEventType: o[ScheduleFileOptions.useCategories] != false,
    );
  }
  ColumnMapping? mapping;
  String? problem;
  final stored = o[ScheduleFileOptions.csvMapping];
  if (stored != null) {
    try {
      mapping = ColumnMapping.fromJson(
        stored is String ? jsonDecode(stored) : stored,
      );
    } on FormatException catch (e) {
      problem = e.message;
    }
  }
  final presetId = o[ScheduleFileOptions.csvPreset];
  return CsvScheduleSource(
    id: config.id,
    path: pathText,
    mapping: mapping,
    preset: presetId is String ? CsvPresets.byId(presetId) : null,
    configProblem: problem,
  );
}

/// The format for a file at [path], by extension.
ScheduleFileFormat scheduleFileFormatFor(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.ics') || lower.endsWith('.ical')
      ? ScheduleFileFormat.ics
      : ScheduleFileFormat.csv;
}

/// The largest schedule file read, 20 MB: by every poll and by the setup
/// preview. A larger file is refused before it is read.
const int maxScheduleFileBytes = 20 * 1024 * 1024;

/// Shared file reading and health for the two file sources.
abstract base class _FileScheduleSource implements ScheduleSource {
  _FileScheduleSource({required this.id, required this.path});

  @override
  final String id;

  /// The file path, or null when none is set.
  final String? path;

  SourceHealth _health = SourceHealth.neverRun('');
  bool _closed = false;

  /// The result of the last read.
  SourceHealth get health =>
      _health.sourceId.isEmpty ? SourceHealth.neverRun(id) : _health;

  // Reads and decodes the file. Messages never include the path: it can
  // hold a user name (C:\Users\<name>\...).
  Future<String> _readText() async {
    if (_closed) {
      throw SourceConfigException(
        'This schedule file source is closed.',
        sourceId: id,
      );
    }
    final p = path;
    if (p == null) {
      throw SourceConfigException('Choose a schedule file.', sourceId: id);
    }
    final int length;
    final List<int> bytes;
    try {
      final file = File(p);
      length = await file.length();
      bytes = length > maxScheduleFileBytes
          ? const []
          : await file.readAsBytes();
    } on FileSystemException {
      throw SourceUnreachableException(
        'The schedule file could not be read. Check that it still exists '
        'and is not open in another program.',
        sourceId: id,
      );
    }
    // Checked again after reading: the file may have grown in between.
    if (length > maxScheduleFileBytes || bytes.length > maxScheduleFileBytes) {
      throw SourceConfigException(
        'The schedule file is larger than 20 MB, too large to read. Choose '
        'a smaller export, such as one term.',
        sourceId: id,
      );
    }
    return decodeScheduleBytes(bytes);
  }

  /// Parses the file into all its bookings plus a count of issues.
  Future<(List<ScheduleEntry> Function(DateTime day), int issues, String what)>
  _load();

  // [_load], with any unexpected error turned into a SourceException so
  // that callers see the documented failure type.
  Future<(List<ScheduleEntry> Function(DateTime day), int issues, String what)>
  _loadSafely() async {
    try {
      return await _load();
    } on SourceException {
      rethrow;
    } on Object {
      throw SourceProtocolException(
        'The schedule file could not be read.',
        sourceId: id,
      );
    }
  }

  @override
  Future<SourceHealth> testConnection() async {
    final at = clock.now();
    try {
      final (entriesOn, issues, what) = await _loadSafely();
      final today = entriesOn(at);
      return _health = SourceHealth(
        sourceId: id,
        status: issues == 0 ? SourceStatus.ok : SourceStatus.degraded,
        lastAttempt: at,
        lastSuccess: at,
        message:
            'Read $what. ${today.length} '
            '${today.length == 1 ? 'booking is' : 'bookings are'} today.'
            '${issues == 0 ? '' : ' $issues ${issues == 1 ? 'entry' : 'entries'}'
                      ' could not be fully read.'}',
      );
    } on SourceException catch (e) {
      return _health = e.toHealth(
        id,
        attemptedAt: at,
        lastSuccess: health.lastSuccess,
      );
    }
  }

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) async {
    final at = clock.now();
    try {
      final (entriesOn, issues, _) = await _loadSafely();
      final entries = entriesOn(day);
      _health = SourceHealth(
        sourceId: id,
        status: issues == 0 ? SourceStatus.ok : SourceStatus.degraded,
        lastAttempt: at,
        lastSuccess: at,
        message: issues == 0
            ? null
            : '$issues ${issues == 1 ? 'entry' : 'entries'} in the schedule '
                  'file could not be fully read.',
      );
      return entries;
    } on SourceException catch (e) {
      _health = e.toHealth(
        id,
        attemptedAt: at,
        lastSuccess: health.lastSuccess,
      );
      rethrow;
    }
  }

  @override
  Future<void> close() async => _closed = true;
}

/// Reads bookings from a CSV export with a [ColumnMapping].
///
/// The file is read again on every call, so a replaced export takes
/// effect at the next refresh. Only mapped columns are read; see
/// [parseScheduleCsv].
final class CsvScheduleSource extends _FileScheduleSource {
  /// Creates the source. Without a [mapping], the file header is sniffed on
  /// each read with [preset] (or every preset).
  CsvScheduleSource({
    required super.id,
    required super.path,
    this.mapping,
    this.preset,
    this._configProblem,
  });

  /// The column mapping, or null to sniff.
  final ColumnMapping? mapping;

  /// The preset used when sniffing.
  final CsvPreset? preset;

  final String? _configProblem;

  /// The result of the last parse, for the import preview.
  CsvParseResult? lastResult;

  @override
  Future<(List<ScheduleEntry> Function(DateTime), int, String)> _load() async {
    if (_configProblem != null) {
      throw SourceConfigException(
        'The stored column mapping is invalid: $_configProblem',
        sourceId: id,
      );
    }
    final text = await _readText();
    var map = mapping;
    if (map == null) {
      final sniff = sniffScheduleCsv(
        text,
        presets: preset == null ? CsvPresets.all : [preset!],
      );
      map = sniff.mapping;
      if (map == null) {
        throw SourceConfigException(
          'The schedule file columns could not be matched. Map the columns '
          'in the import settings.',
          sourceId: id,
        );
      }
    }
    final result = parseScheduleCsv(text, map, sourceId: id);
    lastResult = result;
    if (result.mappingFailed) {
      throw SourceConfigException(
        'The schedule file does not fit the column mapping: '
        '${result.issues.first.reason}',
        sourceId: id,
      );
    }
    return (
      (DateTime day) => entriesOnDay(result.entries, day),
      result.issues.length,
      '${result.entries.length} of ${result.rowsRead} rows',
    );
  }

  @override
  String toString() => 'CsvScheduleSource($id)';
}

/// Reads bookings from an iCalendar file; see [parseIcs].
final class IcsScheduleSource extends _FileScheduleSource {
  /// Creates the source.
  IcsScheduleSource({
    required super.id,
    required super.path,
    this.useCategoriesAsEventType = true,
  });

  /// Whether `CATEGORIES` becomes the event type.
  final bool useCategoriesAsEventType;

  /// The last parsed calendar, for the import preview.
  IcsCalendar? lastCalendar;

  @override
  Future<(List<ScheduleEntry> Function(DateTime), int, String)> _load() async {
    final text = await _readText();
    final calendar = parseIcs(
      text,
      useCategoriesAsEventType: useCategoriesAsEventType,
    );
    if (calendar.events.isEmpty && calendar.issues.isNotEmpty) {
      throw SourceProtocolException(
        'No timed events could be read from the calendar file: '
        '${calendar.issues.first.reason}',
        sourceId: id,
      );
    }
    lastCalendar = calendar;
    return (
      (DateTime day) => calendar.entriesOn(day, sourceId: id),
      calendar.issues.length,
      '${calendar.events.length} timed events',
    );
  }

  @override
  String toString() => 'IcsScheduleSource($id)';
}
