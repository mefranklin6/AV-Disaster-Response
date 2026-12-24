import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/heading.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import 'settings_files.dart';
import 'settings_form.dart';

/// The word, icon and tone of a problem or note in the alias import
/// preview.
StatusSpec aliasIssueSpec(AliasCsvIssueKind kind) => switch (kind) {
  AliasCsvIssueKind.problem => const StatusSpec(
    'Skipped',
    Icons.block,
    Tone.attention,
  ),
  AliasCsvIssueKind.note => const StatusSpec(
    'Note',
    Icons.info_outline,
    Tone.info,
  ),
};

/// The word, icon and tone of a row that matches no building.
const StatusSpec noBuildingSpec = StatusSpec(
  'No match',
  Icons.remove_circle_outline,
  Tone.neutral,
);

/// "Import aliases from CSV" in Room matching: picks a CSV file of building
/// acronyms and aliases, shows what it would add to which building, the
/// rows that match no building and the problems, and on Apply saves the
/// buildings through [AppConfigState.edit]. No buildings are created.
///
/// The file format is described on [BuildingAliasCsv]. The preview gets
/// focus when it opens and the import button gets it back when it
/// closes; each result is spoken once.
class AliasCsvImport extends StatefulWidget {
  /// Creates the import for the buildings in [config].
  const AliasCsvImport({super.key, required this.config, required this.files});

  /// The configuration in use: its buildings and alias table.
  final AppConfig config;

  /// Picks the CSV file.
  final SettingsFiles files;

  @override
  State<AliasCsvImport> createState() => _AliasCsvImportState();
}

class _AliasCsvImportState extends State<AliasCsvImport> {
  final _importButton = FocusNode(debugLabel: 'Import aliases from CSV');
  final _previewHeading = FocusNode(debugLabel: 'Alias import preview');
  AliasCsvPreview? _preview;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void dispose() {
    _importButton.dispose();
    _previewHeading.dispose();
    super.dispose();
  }

  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  /// Shows [message] under the button, speaks it, and closes the preview.
  void _finish(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _preview = null;
      _message = message;
      _messageIsError = isError;
    });
    _focusAfterFrame(_importButton);
    Announcer.announceNow(context, message);
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? text;
    try {
      text = await widget.files.openCsvText();
    } on SettingsFileTooLarge {
      _finish(
        'The file is too large. Use a file of at most '
        '${maxCsvBytes ~/ (1024 * 1024)} MB.',
        isError: true,
      );
      return;
    } on Object {
      _finish('The file could not be read.', isError: true);
      return;
    }
    if (!mounted) return;
    if (text == null) {
      // The button was turned off while the dialog was open, which took
      // keyboard focus away from it; give it back.
      setState(() => _busy = false);
      _focusAfterFrame(_importButton);
      return;
    }
    final preview = BuildingAliasCsv.preview(
      text,
      buildings: widget.config.buildings,
      aliasTable: widget.config.settings.matching.aliases,
    );
    setState(() {
      _busy = false;
      _preview = preview;
    });
    _focusAfterFrame(_previewHeading);
    Announcer.announceNow(
      context,
      preview.error != null
          ? 'The file cannot be imported. ${preview.error}'
          : preview.canApply
          ? 'Alias import preview. ${preview.summary} Select Apply to add '
                'them, or Cancel.'
          : 'Alias import preview. ${preview.summary}',
    );
  }

  Future<void> _apply() async {
    final preview = _preview;
    final state = context.read<AppConfigState?>();
    if (preview == null || state == null) return;
    setState(() => _busy = true);
    List<ValidationIssue> issues;
    try {
      issues = await state.edit(
        (c) => c.copyWith(buildings: preview.applyTo(c.buildings)),
      );
    } on Object {
      issues = const [
        ValidationIssue('', 'The buildings could not be saved. Try again.'),
      ];
    }
    if (!mounted) return;
    if (issues.isNotEmpty) {
      _finish('Nothing was imported. ${issues.first.message}', isError: true);
      return;
    }
    _finish(_appliedText(preview));
  }

  void _cancel() => _finish('Alias import cancelled. Nothing was changed.');

  static String _count(int n, String one, String many) =>
      '$n ${n == 1 ? one : many}';

  static String _appliedText(AliasCsvPreview p) {
    final what = [
      if (p.aliasCount > 0) _count(p.aliasCount, 'alias', 'aliases'),
      if (p.acronymCount > 0) _count(p.acronymCount, 'acronym', 'acronyms'),
    ].join(' and ');
    return 'Added $what to '
        '${_count(p.changes.length, 'building', 'buildings')}.';
  }

  Widget _previewPanel(BuildContext context, AliasCsvPreview p) {
    final cs = Theme.of(context).colorScheme;
    final error = p.error;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: cs.outline),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading('Alias import preview', level: 4, focusNode: _previewHeading),
          const SizedBox(height: 8),
          if (error != null)
            SettingsMessage(
              'The file cannot be imported. $error',
              isError: true,
            )
          else ...[
            Semantics(container: true, child: Text(p.summary)),
            if (p.ignoredColumns.isNotEmpty) ...[
              const SizedBox(height: 8),
              SettingsNote('Columns not read: ${p.ignoredColumns.join(', ')}.'),
            ],
            if (p.changes.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Heading('To add', level: 5),
              const SizedBox(height: 4),
              SortableTable<AliasCsvChange>(
                rowKey: (c) => c.building.id,
                columns: [
                  TableColumnSpec(
                    label: 'Building',
                    cell: (c) => Text(c.building.name),
                    compare: (a, b) =>
                        a.building.name.compareTo(b.building.name),
                  ),
                  TableColumnSpec(
                    label: 'Acronym to set',
                    cell: (c) => Text(c.acronym ?? 'None'),
                  ),
                  TableColumnSpec(
                    label: 'Aliases to add',
                    cell: (c) =>
                        Text(c.aliases.isEmpty ? 'None' : c.aliases.join(', ')),
                  ),
                  TableColumnSpec(
                    label: 'Lines',
                    cell: (c) => Text(c.lines.join(', ')),
                  ),
                ],
                rows: p.changes,
              ),
            ],
            if (p.unmatched.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Heading('Rows that match no building', level: 5),
              const SizedBox(height: 4),
              const SettingsNote(
                'No building is created. Add these buildings in setup '
                'first, then import the file again.',
              ),
              SortableTable<AliasCsvUnmatched>(
                rowKey: (u) => u.line,
                columns: [
                  TableColumnSpec(
                    label: 'Line',
                    numeric: true,
                    cell: (u) => Text('${u.line}'),
                    compare: (a, b) => a.line.compareTo(b.line),
                  ),
                  TableColumnSpec(
                    label: 'Building in file',
                    cell: (u) => Text(u.text),
                    compare: (a, b) => a.text.compareTo(b.text),
                  ),
                  TableColumnSpec(
                    label: 'Result',
                    cell: (_) => StatusChip.spec(noBuildingSpec),
                  ),
                ],
                rows: p.unmatched,
              ),
            ],
            if (p.issues.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Heading('Problems and notes', level: 5),
              const SizedBox(height: 4),
              SortableTable<AliasCsvIssue>(
                columns: [
                  TableColumnSpec(
                    label: 'Line',
                    numeric: true,
                    cell: (i) => Text('${i.line}'),
                    compare: (a, b) => a.line.compareTo(b.line),
                  ),
                  TableColumnSpec(
                    label: 'Result',
                    cell: (i) => StatusChip.spec(aliasIssueSpec(i.kind)),
                    compare: (a, b) => a.kind.index.compareTo(b.kind.index),
                  ),
                  TableColumnSpec(
                    label: 'Details',
                    cell: (i) => ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Text(i.message),
                    ),
                  ),
                ],
                rows: p.issues,
              ),
              if (p.moreIssues > 0) ...[
                const SizedBox(height: 4),
                Text('And ${p.moreIssues} more not listed.'),
              ],
            ],
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (p.canApply)
                FilledButton.icon(
                  onPressed: _busy ? null : _apply,
                  icon: const Icon(Icons.check),
                  label: const Text(
                    'Apply',
                    semanticsLabel: 'Apply alias import',
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _cancel,
                icon: const Icon(Icons.close),
                label: Text(
                  p.canApply ? 'Cancel' : 'Close',
                  semanticsLabel: p.canApply
                      ? 'Cancel alias import'
                      : 'Close alias import preview',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasBuildings = widget.config.buildings.isNotEmpty;
    final preview = _preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Import aliases from CSV', level: 3),
        const SizedBox(height: 8),
        const SettingsNote(
          'Adds acronyms and aliases to the buildings set up here from a CSV '
          'file. It needs a Building column (ID, name or acronym) and an '
          'Acronym or Aliases column; separate several aliases in one cell '
          'with semicolons. You see what would change before anything is '
          'saved, and no buildings are created.',
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            focusNode: _importButton,
            onPressed: _busy || !hasBuildings ? null : _pick,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Import aliases from CSV'),
          ),
        ),
        if (!hasBuildings) ...[
          const SizedBox(height: 8),
          const SettingsNote('Add buildings in setup to import aliases.'),
        ],
        if (_message case final m?) ...[
          const SizedBox(height: 8),
          SettingsMessage(m, isError: _messageIsError),
        ],
        if (preview != null) _previewPanel(context, preview),
      ],
    );
  }
}
