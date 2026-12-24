import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/setup_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import '../setup_wizard/steps/source_form.dart';
import 'settings_files.dart';
import '../../widgets/heading.dart';
import 'settings_form.dart';

/// The chip for a source that is turned on or off in settings.
StatusSpec sourceEnabledSpec(bool enabled) => enabled
    ? const StatusSpec('On', Icons.toggle_on_outlined, Tone.good)
    : const StatusSpec('Turned off', Icons.toggle_off_outlined, Tone.neutral);

/// "Data sources": every configured source with on and off, editing with
/// the setup wizard's source form, and removing it together with its saved
/// secret. New sources are added in the setup wizard.
class SourcesSection extends StatefulWidget {
  /// Creates the section.
  const SourcesSection({
    super.key,
    required this.sources,
    required this.onOpenSetup,
    this.pickFile = pickScheduleFile,
  });

  /// The configured sources.
  final List<SourceConfig> sources;

  /// Opens the setup wizard.
  final VoidCallback onOpenSetup;

  /// Chooses a schedule file in the edit form.
  final ScheduleFilePicker? pickFile;

  @override
  State<SourcesSection> createState() => _SourcesSectionState();
}

class _SourcesSectionState extends State<SourcesSection> {
  final Set<String> _busy = {};
  final Map<String, FocusNode> _editButtons = {};
  final _openSetupButton = FocusNode(debugLabel: 'Open setup wizard');
  String? _editing;
  String? _message;
  bool _messageIsError = false;

  FocusNode _editButton(String id) =>
      _editButtons.putIfAbsent(id, () => FocusNode(debugLabel: 'edit $id'));

  @override
  void dispose() {
    for (final f in _editButtons.values) {
      f.dispose();
    }
    _openSetupButton.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SourcesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final s in widget.sources) s.id};
    if (_editing != null && !ids.contains(_editing)) _editing = null;
  }

  void _edit(SourceConfig source) => setState(() {
    _editing = source.id;
    _message = null;
  });

  /// Closes the form and puts focus back on the source's Edit button.
  void _closeEditor(String id) {
    setState(() => _editing = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _editButtons[id]?.requestFocus();
    });
  }

  void _saved(SourceConfig source) {
    final message = '${source.label} saved.';
    _closeEditor(source.id);
    setState(() {
      _message = message;
      _messageIsError = false;
    });
    Announcer.announceNow(context, message);
  }

  Future<void> _run(
    SourceConfig source,
    Future<void> Function(SetupState) action,
    String done,
  ) async {
    final setup = context.read<SetupState?>();
    if (setup == null) return;
    setState(() => _busy.add(source.id));
    String message = done;
    var isError = false;
    try {
      await action(setup);
    } on Object {
      message = '${source.label} could not be changed. Try again.';
      isError = true;
    }
    if (!mounted) return;
    setState(() {
      _busy.remove(source.id);
      _message = message;
      _messageIsError = isError;
    });
    Announcer.announceNow(context, message);
  }

  Future<void> _setEnabled(SourceConfig source, bool enabled) => _run(
    source,
    (s) => s.saveSource(source.copyWith(enabled: enabled)),
    enabled ? '${source.label} turned on.' : '${source.label} turned off.',
  );

  Future<void> _remove(SourceConfig source) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove ${source.label}?',
      message:
          'The source and its saved password, key or token are deleted from '
          'this computer. Nothing changes on the ${source.kind.label} '
          'system itself.',
      confirmLabel: 'Remove source',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(
      source,
      (s) => s.removeSource(source.id),
      '${source.label} removed.',
    );
    // The source's buttons are gone; keep keyboard focus in the section.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stillThere = widget.sources.any((s) => s.id == source.id);
      if (!stillThere) _openSetupButton.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState?>();
    final status = context.watch<StatusState?>();
    final health = status?.allSourceHealth ?? const <String, SourceHealth>{};
    final cs = Theme.of(context).colorScheme;
    return SectionCard(
      title: 'Data sources',
      children: [
        const SettingsNote(
          'The systems the app reads devices and schedules from. The app '
          'only reads; it never changes anything on them. Add new sources '
          'in the setup wizard.',
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            focusNode: _openSetupButton,
            onPressed: widget.onOpenSetup,
            icon: const Icon(Icons.checklist),
            label: const Text('Open setup wizard'),
          ),
        ),
        const SizedBox(height: 16),
        if (widget.sources.isEmpty)
          const EmptyState(
            icon: Icons.cable,
            title: 'No data sources yet',
            text: 'Add sources in the setup wizard.',
          ),
        for (final source in widget.sources)
          Container(
            key: ValueKey('source-${source.id}'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: cs.outline),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Heading(source.label, level: 3),
                    StatusChip.spec(sourceEnabledSpec(source.enabled)),
                    if (source.enabled && health[source.id] != null)
                      StatusChip.source(health[source.id]!.status),
                  ],
                ),
                const SizedBox(height: 4),
                Text(source.kind.label),
                if (source.baseUrl case final url?)
                  Text(
                    'Address: ${url.host}${url.hasPort ? ':${url.port}' : ''}',
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Use this source',
                          semanticsLabel: 'Use ${source.label}',
                        ),
                        value: source.enabled,
                        onChanged: setup == null || _busy.contains(source.id)
                            ? null
                            : (v) => _setEnabled(source, v),
                      ),
                    ),
                    OutlinedButton.icon(
                      focusNode: _editButton(source.id),
                      onPressed:
                          setup == null ||
                              _busy.contains(source.id) ||
                              _editing == source.id
                          ? null
                          : () => _edit(source),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(
                        'Edit',
                        semanticsLabel: 'Edit ${source.label}',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: setup == null || _busy.contains(source.id)
                          ? null
                          : () => _remove(source),
                      icon: const Icon(Icons.delete_outline),
                      label: Text(
                        'Remove',
                        semanticsLabel: 'Remove ${source.label}',
                      ),
                    ),
                  ],
                ),
                if (_editing == source.id && setup != null) ...[
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 8),
                  SourceForm(
                    key: ValueKey('source-form-${source.id}'),
                    kind: source.kind,
                    id: source.id,
                    existing: source,
                    onSaved: _saved,
                    onCancel: () => _closeEditor(source.id),
                    pickFile: widget.pickFile,
                  ),
                ],
              ],
            ),
          ),
        if (_message case final m?)
          SettingsMessage(m, isError: _messageIsError),
      ],
    );
  }
}
