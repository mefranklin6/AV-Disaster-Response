import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../state/setup_state.dart';
import '../../../widgets/announcer.dart';
import '../../../widgets/confirm_dialog.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../wizard_common.dart';
import 'csv_mapping.dart';
import 'source_form.dart';
import 'wizard_step.dart';

/// Step 4: the data sources, each with a form built from its adapter's
/// options, a connection test and its secret saved to Windows Credential
/// Manager.
class SourcesStep extends StatefulWidget {
  /// Creates the step.
  const SourcesStep({super.key, this.pickFile, this.readFile});

  /// Chooses a schedule file.
  final ScheduleFilePicker? pickFile;

  /// Reads a schedule file for the preview (tests replace it).
  final FileBytesReader? readFile;

  @override
  State<SourcesStep> createState() => SourcesStepState();
}

/// The state of [SourcesStep].
class SourcesStepState extends State<SourcesStep> implements WizardStepState {
  final _formKey = GlobalKey<SourceFormState>();
  SourceKind? _addingKind;
  SourceConfig? _editing;
  String? _formId;
  String? _message;
  String? _leaveError;

  bool get _formOpen => _addingKind != null || _editing != null;

  @override
  Future<bool> leave({bool check = true}) async {
    if (_formOpen && (_formKey.currentState?.dirty ?? false)) {
      const error =
          'Save or cancel the source you are editing before you go on.';
      setState(() => _leaveError = error);
      Announcer.announceNow(context, error);
      return false;
    }
    _close();
    return true;
  }

  void _close() {
    if (!mounted) return;
    setState(() {
      _addingKind = null;
      _editing = null;
      _formId = null;
      _leaveError = null;
    });
  }

  String _newId(SourceKind kind, AppConfig config) {
    final base = switch (kind) {
      SourceKind.scheduleFile => 'schedule-file',
      _ => kind.name.toLowerCase(),
    };
    final taken = {for (final s in config.sources) s.id};
    var id = base;
    for (var n = 2; taken.contains(id); n++) {
      id = '$base-$n';
    }
    return id;
  }

  void _add(SourceKind kind, AppConfig config) => setState(() {
    _addingKind = kind;
    _editing = null;
    _formId = _newId(kind, config);
    _message = null;
  });

  void _edit(SourceConfig source) => setState(() {
    _editing = source;
    _addingKind = null;
    _formId = source.id;
    _message = null;
  });

  void _saved(SourceConfig source) {
    final message = 'Saved ${source.label}.';
    _close();
    setState(() => _message = message);
    Announcer.announceNow(context, message);
  }

  Future<void> _remove(SourceConfig source) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove ${source.label}?',
      message:
          'The app stops reading this source and deletes its saved '
          'password, token or key from this PC. Nothing changes on the '
          'source itself.',
      confirmLabel: 'Remove source',
      destructive: true,
    );
    if (!ok || !mounted) return;
    var message = 'Removed ${source.label}.';
    try {
      await context.read<SetupState>().removeSource(source.id);
    } on Object {
      message = '${source.label} could not be removed. Try again.';
    }
    if (!mounted) return;
    setState(() => _message = message);
    Announcer.announceNow(context, message);
  }

  Future<void> _test(SourceConfig source) async {
    final setup = context.read<SetupState>();
    SourceHealth health;
    try {
      health = await setup.testSource(source);
    } on Object {
      health = SourceHealth(
        sourceId: source.id,
        status: SourceStatus.misconfigured,
        message: 'The test did not complete.',
      );
    }
    if (!mounted) return;
    setState(() {});
    Announcer.announceNow(
      context,
      '${source.label}: ${testResultSpec(health.status).label}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final config = setup.config;
    final sources = config.sources;
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Add the systems the app reads. Any mix works, even just a '
          'schedule file. The app only reads from them. Passwords, tokens '
          'and keys are saved in Windows secure storage for your account, '
          'never in the configuration or its exports.',
        ),
        gap,
        Heading(
          sources.isEmpty ? 'Sources: none yet' : 'Sources: ${sources.length}',
          level: 3,
        ),
        smallGap,
        if (sources.isEmpty)
          const Text('No sources yet. Add one below.')
        else
          for (final s in sources)
            _SourceCard(
              source: s,
              result: setup.testResults[s.id],
              testing: setup.isTesting(s.id),
              busy: _formOpen,
              onEdit: () => _edit(s),
              onTest: () => _test(s),
              onRemove: () => _remove(s),
            ),
        if (_message case final message?) ...[smallGap, Text(message)],
        gap,
        if (_formOpen)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SourceForm(
                key: _formKey,
                kind: _editing?.kind ?? _addingKind!,
                id: _formId!,
                existing: _editing,
                onSaved: _saved,
                onCancel: _close,
                pickFile: widget.pickFile,
                readFile: widget.readFile,
              ),
            ),
          )
        else ...[
          const Heading('Add a source', level: 3),
          smallGap,
          for (final kind in SourceKind.values)
            _KindTile(kind: kind, onAdd: () => _add(kind, config)),
        ],
        if (_leaveError case final error?) ...[
          smallGap,
          Text(error, style: TextStyle(color: cs.error)),
        ],
      ],
    );
  }
}

class _KindTile extends StatelessWidget {
  const _KindTile({required this.kind, required this.onAdd});

  final SourceKind kind;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                label: Text('Add ${kind.label}'),
              ),
              StatusChip.spec(testingStatusSpec(kind)),
            ],
          ),
          const SizedBox(height: 4),
          Text(kindDescription(kind)),
        ],
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.source,
    required this.result,
    required this.testing,
    required this.busy,
    required this.onEdit,
    required this.onTest,
    required this.onRemove,
  });

  final SourceConfig source;
  final SourceHealth? result;
  final bool testing;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onTest;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final kind = source.kind;
    // A rejected GVE sign-in is not tried again with the same details, so
    // repeated tests cannot lock the account. Saving new sign-in details
    // clears the result (SetupState.saveSource), which allows a new test.
    final gveRejected =
        kind == SourceKind.gve && r?.status == SourceStatus.authFailed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Heading(source.label, level: 4),
            const SizedBox(height: 4),
            Text(
              [
                kind.label,
                if (source.baseUrl case final url?) url.toString(),
                if (!source.enabled) 'Not read: turned off',
              ].join('. '),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusChip.spec(testingStatusSpec(kind)),
                const Text('Last test:'),
                StatusChip.spec(
                  testResultSpec(r?.status ?? SourceStatus.neverRun),
                ),
              ],
            ),
            if (r != null) ...[
              const SizedBox(height: 4),
              Text(testResultSentence(r)),
            ],
            if (gveRejected) ...[
              const SizedBox(height: 4),
              const Text(
                'Edit the source and change the user name or password before '
                'testing again.',
              ),
            ],
            const SizedBox(height: 8),
            ButtonRow(
              children: [
                if (kind.isKnown)
                  OutlinedButton(
                    onPressed: busy ? null : onEdit,
                    child: Text('Edit ${source.label}'),
                  ),
                if (kind.isKnown)
                  OutlinedButton(
                    onPressed: testing || busy || gveRejected ? null : onTest,
                    child: Text(
                      testing
                          ? 'Testing ${source.label}'
                          : 'Test ${source.label}',
                    ),
                  ),
                TextButton(
                  onPressed: busy ? null : onRemove,
                  child: Text('Remove ${source.label}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
