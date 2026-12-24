import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/app_paths.dart' show LocalDataDeletion;
import '../../../state/app_config_state.dart';
import '../../../state/app_services.dart';
import '../../startup/startup_controller.dart';
import '../../widgets/announcer.dart';
import '../../widgets/heading.dart';
import 'settings_files.dart';
import 'settings_form.dart';

/// The word the commander types to confirm deleting all local data.
const String deleteConfirmWord = 'DELETE';

/// "Data and privacy": how long data is kept, exporting and importing the
/// configuration (never with secrets), and deleting all local data.
class DataSection extends SettingsFormSection {
  /// Creates the section; [files] picks the export and import files.
  const DataSection({super.key, required super.config, required this.files});

  /// Picks files for export and import.
  final SettingsFiles files;

  @override
  State<DataSection> createState() => _DataSectionState();
}

class _DataSectionState
    extends SettingsFormState<DataSection, RetentionSettings> {
  bool _includeBaselines = true;
  bool _busy = false;
  String? _fileMessage;
  bool _fileMessageIsError = false;
  String? _deleteMessage;
  bool _deleteMessageIsError = false;

  /// Whether local data was deleted: the services are shut down until the
  /// app restarts. Read from the services, so it holds however often the
  /// section is rebuilt.
  bool get _deleted => context.read<AppServices?>()?.isShutDown ?? false;

  static const _fields = <(String, String, String)>[
    ('incidentDays', 'Closed incidents', 'Incidents and their timelines.'),
    ('observationDays', 'Device status history', 'Polled states.'),
    ('scheduleDays', 'Schedule entries', 'Only today matters.'),
  ];

  @override
  String get title => 'Data and privacy';

  @override
  RetentionSettings get defaults => const RetentionSettings();

  @override
  RetentionSettings savedFrom(AppConfig config) => config.settings.retention;

  @override
  void load(RetentionSettings value) {
    fields
      ..set('retention.incidentDays', '${value.incidentDays}')
      ..set('retention.observationDays', '${value.observationDays}')
      ..set('retention.scheduleDays', '${value.scheduleDays}');
  }

  @override
  DraftResult<RetentionSettings> read() {
    final r = FieldReader(fields);
    return r.result(
      RetentionSettings(
        incidentDays: r.whole('retention.incidentDays'),
        observationDays: r.whole('retention.observationDays'),
        scheduleDays: r.whole('retention.scheduleDays'),
      ),
    );
  }

  @override
  List<ValidationIssue> check(RetentionSettings value) => [
    for (final i in value.validate()) i.under('retention'),
  ];

  @override
  AppConfig apply(AppConfig config, RetentionSettings value) =>
      config.copyWith(settings: config.settings.copyWith(retention: value));

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    return [
      const SettingsNote(
        'Everything stays on this computer in an encrypted database. The '
        'app deletes data older than these limits at start and every six '
        'hours.',
      ),
      const Heading('Keep data for', level: 3),
      const SizedBox(height: 8),
      FieldWrap(
        children: [
          for (final (key, label, help) in _fields)
            SettingsTextField(
              label: label,
              controller: fields.controller('retention.$key'),
              focusNode: fields.focusNode('retention.$key'),
              suffix: 'days',
              helper: help,
              width: 240,
              error: errors['retention.$key'],
            ),
        ],
      ),
    ];
  }

  Future<void> _export() async {
    final state = context.read<AppConfigState?>();
    if (state == null) return;
    setState(() => _busy = true);
    String? message;
    var isError = false;
    try {
      final path = await widget.files.saveText(
        suggestedName: 'av-disaster-response-config.json',
        text: state.exportJson(includeBaselines: _includeBaselines),
      );
      if (path != null) message = 'Configuration exported to $path.';
    } on Object {
      message = 'The file could not be saved. Choose another folder.';
      isError = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (message != null) {
        _fileMessage = message;
        _fileMessageIsError = isError;
      }
    });
    if (message != null) {
      Announcer.announceNow(
        context,
        isError ? message : 'Configuration exported.',
      );
    }
  }

  Future<void> _import() async {
    final state = context.read<AppConfigState?>();
    if (state == null) return;
    setState(() => _busy = true);
    String? text;
    try {
      text = await widget.files.openText();
    } on Object {
      _setFileMessage('The file could not be read.', isError: true);
      return;
    }
    if (text == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    final ConfigImportPreview preview;
    try {
      preview = await state.previewImport(text);
    } on Object {
      _setFileMessage('The file could not be read.', isError: true);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final apply = await showDialog<bool>(
      context: context,
      builder: (_) => ImportPreviewDialog(preview: preview),
    );
    if (apply != true || !mounted) return;
    setState(() => _busy = true);
    List<ValidationIssue> issues;
    try {
      issues = await state.applyImport(preview);
    } on Object {
      issues = const [
        ValidationIssue('', 'The configuration could not be saved.'),
      ];
    }
    if (!mounted) return;
    if (issues.isNotEmpty) {
      _setFileMessage(
        'Nothing was imported. ${issues.first.message}',
        isError: true,
      );
      return;
    }
    final needing = preview.sourcesNeedingSecrets;
    _setFileMessage(
      needing.isEmpty
          ? 'Configuration imported.'
          : 'Configuration imported. Enter the password, key or token again '
                'in setup for: ${needing.join(', ')}.',
    );
  }

  /// Shows [message] under the export and import buttons and speaks it.
  void _setFileMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _fileMessage = message;
      _fileMessageIsError = isError;
    });
    Announcer.announceNow(context, message);
  }

  Future<void> _deleteAll() async {
    final services = context.read<AppServices?>();
    if (services == null) return;
    // In the running app, start-up reopens it afresh with the setup wizard
    // once the data is gone. Without it (tests), the commander quits.
    final startup = context.read<StartupController?>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const DeleteAllDialog(),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    LocalDataDeletion? result;
    try {
      result = await services.deleteAllLocalData();
    } on Object {
      result = null;
    }
    if (!mounted) {
      // The page was left during the deletion. The services are stopped
      // either way, so the app must not stay open half closed.
      if (startup != null) await startup.restart();
      return;
    }
    final complete = result != null && result.isComplete;
    final nextStep = startup != null
        ? 'The app starts again'
        : 'Quit the app and start it again';
    // Demo mode reopens the demo, not setup.
    final reopens = startup != null && startup.demoMode
        ? 'All local data was deleted. Demo mode starts again.'
        : 'All local data was deleted. The app starts again with setup.';
    setState(() {
      _busy = false;
      if (result == null) {
        _deleteMessage =
            'Local data could not be deleted completely. $nextStep and '
            'try again.';
        _deleteMessageIsError = true;
      } else if (complete) {
        _deleteMessage = startup != null
            ? reopens
            : 'All local data was deleted. Quit the app and start it again '
                  'to run setup.';
        _deleteMessageIsError = false;
      } else {
        _deleteMessage =
            'Some local data could not be deleted: '
            '${result.failed.join(', ')}. $nextStep and try again.';
        _deleteMessageIsError = true;
      }
    });
    Announcer.announceNow(context, _deleteMessage!);
    if (startup != null) {
      // What could not be deleted is shown before the app starts again;
      // however the dialog closes, the half-closed session does not stay.
      if (!complete) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => DeletedDialog(
            result: result,
            onQuit: () => Navigator.of(dialogContext).pop(),
            restarts: true,
          ),
        );
      }
      await startup.restart();
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) =>
          DeletedDialog(result: result, onQuit: () => services.desktop.quit()),
    );
  }

  @override
  List<Widget> buildAfter(BuildContext context) {
    final services = context.read<AppServices?>();
    final cs = Theme.of(context).colorScheme;
    return [
      const SizedBox(height: 24),
      const Heading('Export and import', level: 3),
      const SizedBox(height: 8),
      const SettingsNote(
        'The file holds the campus, buildings, rooms, sources, settings '
        'and technicians. It never holds passwords, keys or tokens; after '
        'an import, enter them again in setup.',
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Include network baselines in the export'),
        value: _includeBaselines,
        onChanged: (v) => setState(() => _includeBaselines = v ?? true),
      ),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy || _deleted ? null : _export,
            icon: const Icon(Icons.upload_file),
            label: const Text('Export configuration'),
          ),
          OutlinedButton.icon(
            onPressed: _busy || _deleted ? null : _import,
            icon: const Icon(Icons.download),
            label: const Text('Import configuration'),
          ),
        ],
      ),
      if (_fileMessage case final m?) ...[
        const SizedBox(height: 8),
        SettingsMessage(m, isError: _fileMessageIsError),
      ],
      const SizedBox(height: 24),
      const Heading('Delete all local data', level: 3),
      const SizedBox(height: 8),
      const SettingsNote(
        'Removes the database with every incident, device and setting, the '
        'database key, every saved source password, key and token, the '
        'downloaded MAC vendor lists and the saved map tiles. Vendor systems '
        'are not changed. This cannot be undone.',
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
          ),
          onPressed: _busy || _deleted || services == null ? null : _deleteAll,
          icon: const Icon(Icons.delete_forever_outlined),
          label: const Text('Delete all local data'),
        ),
      ),
      if (services == null) ...[
        const SizedBox(height: 8),
        const SettingsNote('Not available: the app data is not open.'),
      ],
      if (_deleteMessage case final m?) ...[
        const SizedBox(height: 8),
        SettingsMessage(m, isError: _deleteMessageIsError),
      ],
      // Once deleted, the shell covers the window with Restart and Quit.
    ];
  }
}

/// Shows what an import would do and asks to go ahead. Pops `true` to
/// import.
class ImportPreviewDialog extends StatelessWidget {
  /// Creates the dialog for [preview].
  const ImportPreviewDialog({super.key, required this.preview});

  /// The checked file.
  final ConfigImportPreview preview;

  @override
  Widget build(BuildContext context) {
    final p = preview;
    final cs = Theme.of(context).colorScheme;
    final error = p.error;
    final lines = <Widget>[
      if (error != null)
        Text(
          'The file could not be read. ${Redaction.redactText(error)}',
          style: TextStyle(color: cs.error),
        )
      else ...[
        if (p.issues.isNotEmpty) ...[
          Text(
            'The file has ${p.issues.length == 1 ? '1 problem' : '${p.issues.length} problems'}. '
            'Nothing will be imported until they are fixed in the file:',
            style: TextStyle(color: cs.error),
          ),
          for (final i in p.issues.take(10))
            Text('${i.path}: ${i.message}', style: TextStyle(color: cs.error)),
          if (p.issues.length > 10) Text('And ${p.issues.length - 10} more.'),
        ] else ...[
          const Text(
            'Importing replaces the campus, buildings, rooms, sources and '
            'settings on this computer.',
          ),
          const SizedBox(height: 8),
          Text(
            p.config!.sources.isEmpty
                ? 'The file has no data sources.'
                : 'Data sources: ${p.config!.sources.map((s) => s.label).join(', ')}.',
          ),
          if (p.sourcesNeedingSecrets.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Enter the password, key or token again in setup for: '
              '${p.sourcesNeedingSecrets.join(', ')}.',
            ),
          ],
          if (p.sourcesKeepingSecrets.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'These keep the secret already saved on this computer: '
              '${p.sourcesKeepingSecrets.join(', ')}.',
            ),
          ],
        ],
      ],
    ];
    return AlertDialog(
      title: Semantics(
        header: true,
        child: Text(error == null ? 'Import configuration?' : 'Cannot import'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: lines,
        ),
      ),
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(p.canApply ? 'Cancel' : 'Close'),
        ),
        if (p.canApply)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Import'),
          ),
      ],
    );
  }
}

/// Asks the commander to type [deleteConfirmWord] before deleting all
/// local data. Pops `true` to delete.
class DeleteAllDialog extends StatefulWidget {
  /// Creates the dialog.
  const DeleteAllDialog({super.key});

  @override
  State<DeleteAllDialog> createState() => _DeleteAllDialogState();
}

class _DeleteAllDialogState extends State<DeleteAllDialog> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _confirmed => _controller.text.trim() == deleteConfirmWord;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Semantics(
        header: true,
        child: const Text('Delete all local data?'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This removes from this computer:'),
            const SizedBox(height: 4),
            const Text(
              '1. The database: incidents, history, devices, baselines and '
              'settings.',
            ),
            const Text('2. The database key.'),
            const Text('3. Every saved source password, key and token.'),
            const Text('4. Downloaded MAC vendor lists.'),
            const Text('5. Saved map tiles.'),
            const SizedBox(height: 8),
            const Text(
              'It cannot be undone. Export the configuration first to keep '
              'it. The app stops monitoring and must be started again.',
            ),
            const SizedBox(height: 16),
            SettingsTextField(
              label: 'Type $deleteConfirmWord to confirm',
              controller: _controller,
              numeric: false,
              autofocus: true,
              width: 400,
              helper:
                  'Type it in capital letters. The delete button turns on '
                  'when it matches.',
              onSubmitted: (_) {
                if (_confirmed) Navigator.of(context).pop(true);
              },
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
          ),
          onPressed: _confirmed ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Delete all local data'),
        ),
      ],
    );
  }
}

/// Reports what deleting all local data removed, with a button to quit,
/// or with [restarts] a button to start the app again.
class DeletedDialog extends StatelessWidget {
  /// Creates the dialog for [result] (`null` when the deletion failed).
  const DeletedDialog({
    super.key,
    required this.result,
    required this.onQuit,
    this.restarts = false,
  });

  /// What was removed and what was not.
  final LocalDataDeletion? result;

  /// Quits the app, or with [restarts] closes the dialog so the app can
  /// start again.
  final VoidCallback onQuit;

  /// Whether the app starts again when the dialog closes, instead of
  /// asking the commander to quit.
  final bool restarts;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final complete = r != null && r.isComplete;
    return AlertDialog(
      title: Semantics(
        header: true,
        child: Text(
          complete ? 'Local data deleted' : 'Not everything was deleted',
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (r != null && r.deleted.isNotEmpty)
              Text('Deleted: ${r.deleted.join(', ')}.'),
            if (r != null && r.failed.isNotEmpty)
              Text('Could not delete: ${r.failed.join(', ')}.'),
            if (r == null) const Text('The deletion stopped with an error.'),
            const SizedBox(height: 8),
            Text(
              restarts
                  ? 'Monitoring has stopped. The app starts again when you '
                        'close this message.'
                  : 'Monitoring has stopped. Quit the app and start it again.',
            ),
          ],
        ),
      ),
      actions: [
        if (restarts)
          FilledButton(
            autofocus: true,
            onPressed: onQuit,
            child: const Text('Start again'),
          )
        else ...[
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: onQuit,
            child: const Text('Quit the app'),
          ),
        ],
      ],
    );
  }
}
