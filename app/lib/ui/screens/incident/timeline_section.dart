import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../widgets/time_text.dart';
import 'incident_widgets.dart';

/// The incident's timeline, oldest first, and "Add note".
///
/// While live updates are [paused], new detection entries are held back
/// (with a count) so the list does not change by itself; the commander's
/// own entries still appear.
class TimelineSection extends StatefulWidget {
  /// Creates the section.
  const TimelineSection({super.key, required this.paused});

  /// Whether live updates are paused.
  final bool paused;

  @override
  State<TimelineSection> createState() => _TimelineSectionState();
}

class _TimelineSectionState extends State<TimelineSection> with SectionActions {
  final TextEditingController _note = TextEditingController();
  String? _noteError;
  int? _detectionsShown;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _add(IncidentCommandState state) async {
    final text = PlainText.clean(_note.text, singleLine: true);
    if (text.isEmpty) {
      setState(() => _noteError = 'Enter a note first.');
      return;
    }
    setState(() => _noteError = null);
    if (await act(() => state.addNote(text)) && mounted) _note.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final incident = state.current!;
    final time = TimeText.of(context);
    final all = incident.timeline;
    final detections = all.where((e) => e.kind == TimelineKind.detection);
    if (widget.paused) {
      _detectionsShown ??= detections.length;
    } else {
      _detectionsShown = null;
    }
    final limit = _detectionsShown;
    final shown = <TimelineEntry>[];
    var seen = 0;
    var held = 0;
    for (final e in all) {
      if (e.kind == TimelineKind.detection && limit != null) {
        seen++;
        if (seen > limit) {
          held++;
          continue;
        }
      }
      shown.add(e);
    }
    final cs = Theme.of(context).colorScheme;
    return IncidentCard(
      title: 'Timeline',
      children: [
        if (shown.isEmpty) const Text('No entries yet.'),
        for (final e in shown)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                spacing: 12,
                children: [
                  Text(
                    time.clock(e.at),
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(e.text),
                ],
              ),
            ),
          ),
        if (held > 0)
          Text(
            '${PlainText.count(held, 'new detection entry', 'new detection entries')} '
            'held until you resume updates.',
          ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: fieldWidth(context, constraints.maxWidth, 420),
                child: TextField(
                  controller: _note,
                  maxLength: 300,
                  decoration: InputDecoration(
                    labelText: 'Note',
                    helperText:
                        'Facts only. Do not enter names or other personal '
                        'data.',
                    helperMaxLines: 3,
                    errorText: _noteError,
                    errorMaxLines: 3,
                  ),
                  onSubmitted: (_) => _add(state),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _add(state),
                icon: const Icon(Icons.note_add_outlined),
                label: const Text('Add note'),
              ),
            ],
          ),
        ),
        if (actionError case final error?) InlineError(error),
      ],
    );
  }
}
