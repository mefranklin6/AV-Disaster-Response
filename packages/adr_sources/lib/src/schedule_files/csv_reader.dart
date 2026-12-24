import 'package:meta/meta.dart';

/// One CSV record and the 1-based file line it starts on.
@immutable
final class CsvRecord {
  /// Creates a record.
  const CsvRecord(this.line, this.cells);

  /// The 1-based line where the record starts. A quoted cell can span
  /// lines, so the next record may start several lines later.
  final int line;

  /// The cells, unquoted.
  final List<String> cells;

  /// Whether every cell is blank.
  bool get isBlank => cells.every((c) => c.trim().isEmpty);
}

/// The delimiters a schedule CSV may use: comma, semicolon or tab.
const List<String> csvDelimiters = [',', ';', '\t'];

/// Picks the delimiter that splits the first lines of [text] most
/// consistently, defaulting to a comma.
String detectCsvDelimiter(String text) {
  final records = <String, List<CsvRecord>>{
    for (final d in csvDelimiters) d: readCsv(text, d, maxRecords: 6),
  };
  var best = ',';
  var bestScore = 0.0;
  for (final MapEntry(key: d, value: rows) in records.entries) {
    final widths = [
      for (final r in rows)
        if (!r.isBlank) r.cells.length,
    ];
    if (widths.isEmpty) continue;
    final widest = widths.reduce((a, b) => a > b ? a : b);
    if (widest < 2) continue;
    final consistent = widths.where((w) => w == widest).length;
    final score = widest * consistent / widths.length;
    if (score > bestScore) {
      bestScore = score;
      best = d;
    }
  }
  return best;
}

/// Reads [text] as CSV (RFC 4180): quoted cells may hold the delimiter,
/// line breaks and doubled quotes. Lines may end in CRLF, LF or CR.
///
/// Stops after [maxRecords] records when it is given.
List<CsvRecord> readCsv(String text, String delimiter, {int? maxRecords}) {
  final records = <CsvRecord>[];
  var cells = <String>[];
  final cell = StringBuffer();
  var line = 1;
  var recordLine = 1;
  var inQuotes = false;
  var i = 0;

  void endRecord() {
    cells.add(cell.toString());
    cell.clear();
    records.add(CsvRecord(recordLine, List.unmodifiable(cells)));
    cells = <String>[];
  }

  while (i < text.length) {
    if (maxRecords != null && records.length >= maxRecords) return records;
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
        i++;
        continue;
      }
      if (c == '\r' || c == '\n') {
        // Line breaks inside quotes are kept as \n and still counted.
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        cell.write('\n');
        line++;
        i++;
        continue;
      }
      cell.write(c);
      i++;
      continue;
    }
    if (c == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      inQuotes = true;
      i++;
      continue;
    }
    if (c == delimiter) {
      cells.add(cell.toString());
      cell.clear();
      i++;
      continue;
    }
    if (c == '\r' || c == '\n') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endRecord();
      line++;
      recordLine = line;
      i++;
      continue;
    }
    cell.write(c);
    i++;
  }
  if (cell.isNotEmpty || cells.isNotEmpty) endRecord();
  return records;
}
