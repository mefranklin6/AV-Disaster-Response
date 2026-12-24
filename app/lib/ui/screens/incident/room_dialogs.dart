import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for an optional note when a room is blocked, starting from
/// [initialNote]. Returns the note (possibly empty), or `null` when the
/// commander cancels.
Future<String?> showBlockedDialog(
  BuildContext context,
  String roomLabel, {
  String? initialNote,
}) => showDialog<String>(
  context: context,
  builder: (context) =>
      _BlockedDialog(roomLabel: roomLabel, initialNote: initialNote),
);

class _BlockedDialog extends StatefulWidget {
  const _BlockedDialog({required this.roomLabel, this.initialNote});

  final String roomLabel;
  final String? initialNote;

  @override
  State<_BlockedDialog> createState() => _BlockedDialogState();
}

class _BlockedDialogState extends State<_BlockedDialog> {
  late final TextEditingController _note = TextEditingController(
    text: widget.initialNote ?? '',
  );

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_note.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Semantics(
        header: true,
        child: Text('Mark ${widget.roomLabel} blocked'),
      ),
      content: SingleChildScrollView(
        child: TextField(
          controller: _note,
          autofocus: true,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Note (optional)',
            helperText:
                'Facts only, such as "Room locked". Do not enter names or '
                'other personal data.',
            helperMaxLines: 4,
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Mark blocked')),
      ],
    );
  }
}

/// Asks which technician should take a room. Returns the technician ID, or
/// `null` when the commander cancels.
Future<String?> showReassignDialog(
  BuildContext context, {
  required String roomLabel,
  required List<Technician> technicians,
  String? currentTechnicianId,
  String title = 'Reassign',
}) => showDialog<String>(
  context: context,
  builder: (context) => _ReassignDialog(
    roomLabel: roomLabel,
    technicians: technicians,
    currentTechnicianId: currentTechnicianId,
    title: title,
  ),
);

class _ReassignDialog extends StatefulWidget {
  const _ReassignDialog({
    required this.roomLabel,
    required this.technicians,
    required this.currentTechnicianId,
    required this.title,
  });

  final String roomLabel;
  final List<Technician> technicians;
  final String? currentTechnicianId;
  final String title;

  @override
  State<_ReassignDialog> createState() => _ReassignDialogState();
}

class _ReassignDialogState extends State<_ReassignDialog> {
  late final List<Technician> _choices = [
    for (final t in widget.technicians)
      if (t.id != widget.currentTechnicianId) t,
  ];
  late String? _picked = _choices.firstOrNull?.id;

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    return AlertDialog(
      title: Semantics(
        header: true,
        child: Text('${widget.title} ${widget.roomLabel}'),
      ),
      content: SingleChildScrollView(
        child: _choices.isEmpty
            ? const Text(
                'No other technician is available. Add one under '
                'Technicians first.',
              )
            : Semantics(
                container: true,
                explicitChildNodes: true,
                label: 'Technician',
                child: RadioGroup<String>(
                  groupValue: picked,
                  onChanged: (v) => setState(() => _picked = v),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, t) in _choices.indexed)
                        RadioListTile<String>(
                          value: t.id,
                          autofocus: i == 0,
                          title: Text(t.label),
                        ),
                    ],
                  ),
                ),
              ),
      ),
      actions: [
        OutlinedButton(
          autofocus: _choices.isEmpty,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (_choices.isNotEmpty)
          FilledButton(
            onPressed: picked == null
                ? null
                : () => Navigator.of(context).pop(picked),
            child: Text(widget.title),
          ),
      ],
    );
  }
}
