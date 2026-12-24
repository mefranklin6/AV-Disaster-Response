import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/incident_service.dart';
import '../../../state/incident_command_state.dart';
import '../../widgets/error_panel.dart';
import 'history_actions.dart';
import 'history_format.dart';

/// Shows the "Export after-action report" dialog for [incident].
///
/// Returns the saved file's path, or `null` when the commander cancelled.
/// The report comes from [IncidentCommandState.exportAfterAction], which
/// holds no secrets and no schedule names, and numbers technicians unless
/// "Include technician labels" is ticked.
Future<String?> showExportDialog(
  BuildContext context, {
  required Incident incident,
  required IncidentCommandState state,
  required AfterActionSaver saver,
}) => showDialog<String>(
  context: context,
  builder: (_) => ExportDialog(incident: incident, state: state, saver: saver),
);

/// The export options: format and technician labels, then "Save".
///
/// Focus starts on the first format; Escape and "Cancel" close it without
/// saving. A failure is shown in the dialog next to the buttons.
class ExportDialog extends StatefulWidget {
  /// Creates the dialog.
  const ExportDialog({
    super.key,
    required this.incident,
    required this.state,
    required this.saver,
  });

  /// The incident to report on.
  final Incident incident;

  /// Builds the report.
  final IncidentCommandState state;

  /// Asks where to save and writes the file.
  final AfterActionSaver saver;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  AfterActionFormat _format = AfterActionFormat.markdown;
  bool _includeLabels = false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final String content;
    try {
      content = await widget.state.exportAfterAction(
        widget.incident.id,
        format: _format,
        includeTechnicianLabels: _includeLabels,
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'The report could not be made. Try again.';
      });
      return;
    }
    try {
      final chosen = await widget.saver.chooseLocation(
        suggestedName: HistoryFormat.fileName(widget.incident, _format),
        format: _format,
      );
      if (chosen == null) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      final path = HistoryFormat.withExtension(chosen, _format);
      await widget.saver.write(path, content);
      if (mounted) Navigator.of(context).pop(path);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error =
            'The report was not saved. Check that the folder exists and '
            'the file is not open in another program, then try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AlertDialog(
      title: Semantics(
        header: true,
        child: const Text('Export after-action report'),
      ),
      scrollable: false,
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Format', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              RadioGroup<AfterActionFormat>(
                groupValue: _format,
                onChanged: (value) {
                  if (value != null && !_saving) {
                    setState(() => _format = value);
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, format) in AfterActionFormat.values.indexed)
                      RadioListTile<AfterActionFormat>(
                        value: format,
                        autofocus: i == 0,
                        enabled: !_saving,
                        contentPadding: EdgeInsets.zero,
                        title: Text(HistoryFormat.formatLabel(format)),
                        subtitle: Text(HistoryFormat.formatHint(format)),
                      ),
                  ],
                ),
              ),
              const Divider(height: 24),
              CheckboxListTile(
                value: _includeLabels,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _includeLabels = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('Include technician labels'),
                subtitle: const Text(
                  'Off: technicians are written as Technician 1, '
                  'Technician 2 and so on. The labels you typed may be '
                  "people's names, so leave this off when the report goes "
                  'to others.',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(Icons.lock_outline, color: cs.onSurface),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Passwords, keys and tokens are never included. '
                      'Schedules add no names.',
                    ),
                  ),
                ],
              ),
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                ErrorPanel(message: error),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_alt),
          label: Text(_saving ? 'Saving...' : 'Save as file...'),
        ),
      ],
    );
  }
}
