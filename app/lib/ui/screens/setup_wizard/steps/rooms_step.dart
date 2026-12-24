import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../state/schedule_state.dart';
import '../../../../state/setup_state.dart';
import '../../../../state/status_state.dart';
import '../../../widgets/announcer.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/time_text.dart';
import '../wizard_common.dart';

/// Step 5: rooms that the sources name but the configuration lacks, for
/// bulk accept, and the number of names waiting in the review queue.
class RoomsStep extends StatefulWidget {
  /// Creates the step.
  const RoomsStep({super.key, required this.onOpenRooms});

  /// Opens the Rooms & devices screen.
  final VoidCallback onOpenRooms;

  @override
  State<RoomsStep> createState() => _RoomsStepState();
}

class _RoomsStepState extends State<RoomsStep> {
  // Proposals the commander unchecked, by suggested ID. Everything else
  // is selected, so new proposals from a later poll start selected.
  final Set<String> _unchecked = {};
  bool _fetching = false;
  bool _adding = false;
  String? _message;

  Future<void> _fetchNow() async {
    setState(() {
      _fetching = true;
      _message = null;
    });
    final status = context.read<StatusState>();
    final schedule = context.read<ScheduleState>();
    try {
      await Future.wait([status.refresh(), schedule.refresh()]);
    } on Object {
      // Each source's result shows on the status board; a failure here
      // leaves the proposals as they were.
    }
    if (!mounted) return;
    setState(() => _fetching = false);
    final found = context.read<SetupState>().roomProposals().length;
    Announcer.announceNow(
      context,
      found == 0
          ? 'Fetch finished. No new rooms found.'
          : 'Fetch finished. ${plural(found, 'new room')} found.',
    );
  }

  Future<void> _accept(List<RoomProposal> chosen) async {
    setState(() => _adding = true);
    final setup = context.read<SetupState>();
    String message;
    try {
      final added = await setup.acceptProposals(chosen);
      message = 'Added ${plural(added, 'room')}.';
    } on Object {
      message = 'The rooms could not be added. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _message = message;
    });
    Announcer.announceNow(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final status = context.watch<StatusState>();
    final config = setup.config;
    final proposals = setup.roomProposals();
    final chosen = [
      for (final p in proposals)
        if (!_unchecked.contains(p.suggestedId)) p,
    ];
    final hasSources = config.sources.any((s) => s.enabled);
    final review = status.reviewCount;
    final polling = _fetching || status.polling.isNotEmpty;

    String title(RoomProposal p) {
      final b = config.buildingById(p.buildingId);
      final code = b?.acronym ?? b?.name ?? p.buildingId;
      return '$code ${p.number}';
    }

    String detail(RoomProposal p) {
      final b = config.buildingById(p.buildingId);
      final parts = [
        if (b != null) b.name,
        'Named ${plural(p.occurrences, 'time')}',
        if (p.examples.isNotEmpty) 'such as ${p.examples.join(', ')}',
      ];
      return '${parts.join('. ')}.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Rooms come from the names your sources use. After the first '
          'poll, rooms that the sources name but that are not on record yet '
          'are listed here. ${plural(config.rooms.length, 'room')} on '
          'record now.',
        ),
        gap,
        if (!hasSources) ...[
          const Text('Add a data source in step 4 first.'),
          smallGap,
        ],
        ButtonRow(
          children: [
            // A poll already running is fine: the monitor never overlaps
            // polls of one source, so this one waits its turn.
            OutlinedButton.icon(
              onPressed: _fetching || !hasSources ? null : _fetchNow,
              icon: const Icon(Icons.refresh),
              label: Text(_fetching ? 'Fetching' : 'Fetch now'),
            ),
          ],
        ),
        if (polling) ...[smallGap, const Text('Reading the sources.')],
        gap,
        Heading(
          proposals.isEmpty
              ? 'New rooms: none found'
              : 'New rooms: ${proposals.length} found',
          level: 3,
        ),
        smallGap,
        if (proposals.isEmpty)
          const Text(
            'No new rooms to add. Fetch now after adding sources and '
            'buildings.',
          )
        else ...[
          ButtonRow(
            children: [
              OutlinedButton(
                onPressed: () => setState(_unchecked.clear),
                child: const Text('Select all rooms'),
              ),
              OutlinedButton(
                onPressed: () => setState(
                  () => _unchecked.addAll([
                    for (final p in proposals) p.suggestedId,
                  ]),
                ),
                child: const Text('Select no rooms'),
              ),
            ],
          ),
          smallGap,
          for (final p in proposals)
            CheckboxListTile(
              value: !_unchecked.contains(p.suggestedId),
              onChanged: (on) => setState(() {
                if (on ?? false) {
                  _unchecked.remove(p.suggestedId);
                } else {
                  _unchecked.add(p.suggestedId);
                }
              }),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(title(p)),
              subtitle: Text(detail(p)),
            ),
          smallGap,
          Text('${plural(chosen.length, 'room')} selected.'),
          smallGap,
          ButtonRow(
            children: [
              FilledButton.icon(
                onPressed: chosen.isEmpty || _adding
                    ? null
                    : () => _accept(chosen),
                icon: const Icon(Icons.add),
                label: Text('Add ${plural(chosen.length, 'selected room')}'),
              ),
            ],
          ),
        ],
        if (_message case final message?) ...[smallGap, Text(message)],
        gap,
        const Heading('Names to review', level: 3),
        smallGap,
        Text(
          review == 0
              ? 'No names need review.'
              : '${plural(review, 'name')} '
                    '${review == 1 ? 'needs' : 'need'} review: devices that '
                    'matched no room or matched with low confidence, and '
                    'possible duplicates.',
        ),
        smallGap,
        ButtonRow(
          children: [
            OutlinedButton.icon(
              onPressed: widget.onOpenRooms,
              icon: const Icon(Icons.meeting_room_outlined),
              label: const Text('Open Rooms & devices'),
            ),
          ],
        ),
      ],
    );
  }
}
