import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:material_ui/material_ui.dart';

import '../../../widgets/heading.dart';
import '../../../widgets/sortable_table.dart';
import '../../../widgets/status_chip.dart';
import '../../../widgets/time_text.dart';
import '../wizard_common.dart';

/// Reads a file's bytes. Replaced in tests.
typedef FileBytesReader = Future<List<int>> Function(String path);

Future<List<int>> _readFile(String path) async {
  final file = File(path);
  // A file too large to preview is not read into memory at all.
  if (await file.length() > CsvMappingController.maxBytes) {
    throw const _TooLarge();
  }
  return file.readAsBytes();
}

class _TooLarge implements Exception {
  const _TooLarge();
}

const String _tooLargeMessage =
    'The file is larger than 20 MB, too large to preview.';

/// The column mapping of a schedule CSV, worked out from the file's header
/// and edited by the commander.
///
/// The file's text stays in memory for the preview only. The preview shows
/// parsed bookings, which hold only the location, times, event type and
/// headcount; other columns, which may hold names, are never shown.
class CsvMappingController extends ChangeNotifier {
  /// Creates a controller, starting from a saved [mapping] and [presetId].
  CsvMappingController({
    ColumnMapping? mapping,
    this._presetId,
    FileBytesReader? readBytes,
  }) : _readBytes = readBytes ?? _readFile {
    if (mapping != null) {
      _columns.addAll(mapping.columns);
      _headerRow = mapping.headerRow;
      _formats = mapping.formats;
    }
  }

  /// The largest file read for the preview.
  static const int maxBytes = maxScheduleFileBytes;

  final FileBytesReader _readBytes;
  String? _text;
  CsvSniffResult? _sniff;
  String? _readError;
  bool _reading = false;
  String? _presetId;
  final Map<ScheduleField, String> _columns = {};
  int _headerRow = 0;
  ScheduleFormats _formats = const ScheduleFormats();
  bool _disposed = false;

  /// The header of the file read, or empty before a file is read.
  List<String> get headers => _sniff?.headers ?? const [];

  /// Headers that may hold names.
  List<String> get personColumns => [
    for (final h in headers)
      if (isPersonColumn(h)) h,
  ];

  /// Why the file could not be read, or null.
  String? get readError => _readError;

  /// Whether the file is being read.
  bool get reading => _reading;

  /// Whether a file has been read.
  bool get hasFile => _text != null;

  /// The chosen preset, or null for a custom mapping.
  String? get presetId => _presetId;

  /// The header mapped to [field], or null.
  String? columnFor(ScheduleField field) => _columns[field];

  /// The mapping, or null while the start or end column is missing.
  ColumnMapping? get mapping {
    final start = _columns[ScheduleField.start];
    final end = _columns[ScheduleField.end];
    if (start == null || end == null) return null;
    return ColumnMapping(
      location: _columns[ScheduleField.location],
      building: _columns[ScheduleField.building],
      room: _columns[ScheduleField.room],
      date: _columns[ScheduleField.date],
      start: start,
      end: end,
      eventType: _columns[ScheduleField.eventType],
      headcount: _columns[ScheduleField.headcount],
      headerRow: _headerRow,
      formats: _formats,
    );
  }

  /// What is wrong with the mapping, in plain language.
  List<String> get problems {
    final m = mapping;
    return [
      if (_columns[ScheduleField.start] == null) 'Choose the start column.',
      if (_columns[ScheduleField.end] == null) 'Choose the end column.',
      ...?m?.problems,
      if (m == null &&
          _columns[ScheduleField.location] == null &&
          _columns[ScheduleField.building] == null &&
          _columns[ScheduleField.room] == null)
        'Choose a location column, or a building and a room column.',
    ];
  }

  /// The bookings read with the current mapping, or null without a file or
  /// a usable mapping.
  CsvParseResult? preview(String sourceId) {
    final text = _text;
    final m = mapping;
    if (text == null || m == null || m.problems.isNotEmpty) return null;
    return parseScheduleCsv(text, m, sourceId: sourceId);
  }

  /// Reads the file at [path] and suggests a mapping from its header.
  Future<void> load(String path) async {
    _reading = true;
    _readError = null;
    _notify();
    try {
      final bytes = await _readBytes(path);
      if (bytes.length > maxBytes) throw const _TooLarge();
      final text = decodeScheduleBytes(bytes);
      final sniff = sniffScheduleCsv(text);
      _text = text;
      _sniff = sniff;
      // Keep a saved mapping that still fits the file.
      final keep =
          _columns.isNotEmpty && _columns.values.every(sniff.headers.contains);
      if (!keep) {
        _columns.clear();
        if (sniff.mapping case final m?) _columns.addAll(m.columns);
        _headerRow = sniff.mapping?.headerRow ?? sniff.headerRow;
        _formats = sniff.mapping?.formats ?? const ScheduleFormats();
        _presetId = sniff.preset?.id;
      }
    } on _TooLarge {
      _text = null;
      _sniff = null;
      _readError = _tooLargeMessage;
    } on FileSystemException {
      _text = null;
      _sniff = null;
      _readError =
          'The file could not be read. Check the path and that the '
          'file is not open in another program.';
    } on Object {
      _text = null;
      _sniff = null;
      _readError =
          'The file could not be read as a CSV schedule. Check that it is '
          'a CSV file.';
    } finally {
      _reading = false;
      _notify();
    }
  }

  /// Applies the preset [id] to the file's header.
  void applyPreset(String? id) {
    _presetId = id;
    final preset = id == null ? null : CsvPresets.byId(id);
    if (preset != null && headers.isNotEmpty) {
      final m = preset.mappingFor(headers, headerRow: _sniff!.headerRow);
      _columns.clear();
      if (m != null) {
        _columns.addAll(m.columns);
        _headerRow = m.headerRow;
        _formats = m.formats;
      } else {
        _columns.addAll(preset.matchFields(headers));
        _formats = preset.formats;
      }
    }
    _notify();
  }

  /// Maps [field] to [header], or clears it when [header] is null.
  void setColumn(ScheduleField field, String? header) {
    if (header == null || header.isEmpty) {
      _columns.remove(field);
    } else {
      _columns[field] = header;
    }
    _presetId = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _text = null;
    super.dispose();
  }
}

/// The column mapping and preview of a schedule CSV.
class CsvMappingPanel extends StatelessWidget {
  /// Creates the panel.
  const CsvMappingPanel({
    super.key,
    required this.controller,
    required this.sourceId,
  });

  /// The mapping.
  final CsvMappingController controller;

  /// The source the preview is read for.
  final String sourceId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final c = controller;
    final cs = Theme.of(context).colorScheme;
    if (c.reading) return const Text('Reading the file.');
    if (c.readError case final error?) {
      return Text(error, style: TextStyle(color: cs.error));
    }
    if (!c.hasFile) {
      return const Text(
        'Choose the file, then choose "Read columns" to map its columns.',
      );
    }
    final headers = c.headers;
    final people = c.personColumns;
    final problems = c.problems;
    final preview = c.preview(sourceId);
    final mapped = {for (final f in ScheduleField.values) ?c.columnFor(f)};
    final left = [
      for (final h in headers)
        if (h.isNotEmpty && !mapped.contains(h) && !people.contains(h)) h,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Columns', level: 4),
        smallGap,
        Text(
          'The file has ${plural(headers.length, 'column')}. Only the '
          'columns mapped below are imported; every other column is dropped.',
        ),
        smallGap,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: DropdownButtonFormField<String>(
            initialValue: c.presetId ?? '',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Preset',
              helperText:
                  'Presets are starting points. Their column names are '
                  'unverified guesses; check the mapping below.',
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('Custom')),
              for (final p in CsvPresets.all)
                DropdownMenuItem(value: p.id, child: Text(p.label)),
            ],
            onChanged: (id) =>
                c.applyPreset(id == null || id.isEmpty ? null : id),
          ),
        ),
        if (people.isNotEmpty) ...[
          smallGap,
          WizardNote(
            icon: Icons.person_off_outlined,
            tone: Tone.attention,
            title: 'Not imported',
            text:
                'These columns may contain names and will not be imported: '
                '${people.join(', ')}.',
          ),
        ],
        smallGap,
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final field in ScheduleField.values)
              SizedBox(
                width: 300,
                child: DropdownButtonFormField<String>(
                  key: ValueKey('csv-${field.name}-${c.columnFor(field)}'),
                  initialValue: c.columnFor(field) ?? '',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: switch (field) {
                      ScheduleField.start ||
                      ScheduleField.end => '${field.label} column (required)',
                      _ => '${field.label} column',
                    },
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Not used')),
                    for (final h in headers)
                      if (h.isNotEmpty)
                        DropdownMenuItem(value: h, child: Text(h)),
                  ],
                  onChanged: (h) => c.setColumn(field, h),
                ),
              ),
          ],
        ),
        if (left.isNotEmpty) ...[
          smallGap,
          Text('Also left out: ${left.join(', ')}.'),
        ],
        if (problems.isNotEmpty) ...[
          smallGap,
          for (final p in problems) Text(p, style: TextStyle(color: cs.error)),
        ],
        if (preview != null) ...[
          gap,
          const Heading('Preview', level: 4),
          smallGap,
          _PreviewSummary(result: preview),
          smallGap,
          if (preview.entries.isNotEmpty)
            SortableTable<ScheduleEntry>(
              rows: preview.entries.take(8).toList(),
              columns: _columns(context),
            ),
        ],
      ],
    );
  }

  List<TableColumnSpec<ScheduleEntry>> _columns(BuildContext context) {
    final time = TimeText.of(context);
    final loc = MaterialLocalizations.of(context);
    return [
      TableColumnSpec(label: 'Location', cell: (e) => Text(e.locationText)),
      TableColumnSpec(
        label: 'Date',
        cell: (e) => Text(loc.formatShortDate(e.start)),
      ),
      TableColumnSpec(label: 'Start', cell: (e) => Text(time.clock(e.start))),
      TableColumnSpec(label: 'End', cell: (e) => Text(time.clock(e.end))),
      TableColumnSpec(
        label: 'Event type',
        cell: (e) => Text(e.eventType ?? 'None'),
      ),
      TableColumnSpec(
        label: 'Headcount',
        numeric: true,
        cell: (e) => Text(e.headcount?.toString() ?? 'None'),
      ),
    ];
  }
}

class _PreviewSummary extends StatelessWidget {
  const _PreviewSummary({required this.result});

  final CsvParseResult result;

  @override
  Widget build(BuildContext context) {
    final skipped = result.skipped.toList();
    final lines = <String>[
      'Read ${plural(result.rowsRead, 'row')}: '
          '${plural(result.entries.length, 'booking')} kept, '
          '${skipped.length} left out.',
      if (result.entries.isNotEmpty)
        'The first ${result.entries.length < 8 ? result.entries.length : 8} '
            'are shown.',
      for (final issue in skipped.take(3))
        'Line ${issue.line}: ${issue.reason}',
      if (skipped.length > 3) 'And ${skipped.length - 3} more left out.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final l in lines) Text(l)],
    );
  }
}
