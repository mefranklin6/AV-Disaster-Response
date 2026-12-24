import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// Picks files for exporting and importing the configuration. The
/// settings screen uses [FileSelectorSettingsFiles]; tests pass a fake.
abstract interface class SettingsFiles {
  /// Asks where to save a file named [suggestedName] and writes [text]
  /// there. Returns the path, or `null` when the user cancelled.
  Future<String?> saveText({
    required String suggestedName,
    required String text,
  });

  /// Asks for a file to open and returns its text, or `null` when the user
  /// cancelled.
  Future<String?> openText();

  /// Asks for a CSV file, such as building aliases, and returns its text,
  /// or `null` when the user cancelled. Throws [SettingsFileTooLarge] for a
  /// file over [maxCsvBytes].
  Future<String?> openCsvText();
}

/// The largest CSV file [SettingsFiles.openCsvText] reads, in bytes.
const int maxCsvBytes = 4 * 1024 * 1024;

/// Thrown when a chosen file is too large to read.
class SettingsFileTooLarge implements Exception {
  /// Creates the exception.
  const SettingsFileTooLarge();

  @override
  String toString() => 'SettingsFileTooLarge';
}

/// [SettingsFiles] with the Windows file dialogs.
class FileSelectorSettingsFiles implements SettingsFiles {
  /// Creates the file access.
  const FileSelectorSettingsFiles();

  static const XTypeGroup _json = XTypeGroup(
    label: 'Configuration files',
    extensions: ['json'],
  );

  @override
  Future<String?> saveText({
    required String suggestedName,
    required String text,
  }) async {
    final location = await getSaveLocation(
      acceptedTypeGroups: const [_json],
      suggestedName: suggestedName,
      confirmButtonText: 'Export',
    );
    if (location == null) return null;
    var path = location.path;
    if (!path.toLowerCase().endsWith('.json')) path = '$path.json';
    await File(path).writeAsString(text, flush: true);
    return path;
  }

  @override
  Future<String?> openText() async {
    final file = await openFile(
      acceptedTypeGroups: const [_json],
      confirmButtonText: 'Import',
    );
    if (file == null) return null;
    return file.readAsString();
  }

  static const XTypeGroup _csv = XTypeGroup(
    label: 'CSV files',
    extensions: ['csv', 'txt'],
  );

  @override
  Future<String?> openCsvText() async {
    final file = await openFile(
      acceptedTypeGroups: const [_csv],
      confirmButtonText: 'Preview',
    );
    if (file == null) return null;
    if (await file.length() > maxCsvBytes) throw const SettingsFileTooLarge();
    return decodeCsvBytes(await file.readAsBytes());
  }
}

/// Decodes a CSV file's [bytes]:
///
/// 1. UTF-16 when the file starts with a UTF-16 byte order mark, as
///    Excel's "Unicode Text" export does.
/// 2. Otherwise UTF-8.
/// 3. When they are not valid UTF-8 (a spreadsheet's "CSV" in the Windows
///    code page), Windows-1252, so curly quotes and dashes stay readable.
String decodeCsvBytes(List<int> bytes) {
  if (bytes.length >= 2) {
    final (b0, b1) = (bytes[0], bytes[1]);
    if ((b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF)) {
      return _decodeUtf16(bytes, littleEndian: b0 == 0xFF);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return String.fromCharCodes([
      for (final b in bytes)
        if (b >= 0x80 && b < 0xA0) _cp1252[b - 0x80] else b,
    ]);
  }
}

/// [bytes] after a 2-byte order mark, as UTF-16 code units. A trailing
/// odd byte is dropped.
String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
  final units = <int>[
    for (var i = 2; i + 1 < bytes.length; i += 2)
      littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1],
  ];
  return String.fromCharCodes(units);
}

/// Windows-1252 characters for bytes 0x80 to 0x9F; the five bytes it
/// leaves undefined keep their Latin-1 control character.
const List<int> _cp1252 = [
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, //
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, //
];

/// Asks for a schedule file (CSV or iCalendar) with the Windows file
/// dialog. Returns its path, or `null` when the commander cancels.
Future<String?> pickScheduleFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Schedule files', extensions: ['csv', 'ics']),
    ],
    confirmButtonText: 'Choose',
  );
  return file?.path;
}
