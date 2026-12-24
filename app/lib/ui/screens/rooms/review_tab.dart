import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../state/status_state.dart';
import '../../theme/motion.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/heading.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'review_actions.dart';
import 'room_picker.dart';
import 'rooms_controls.dart';
import 'rooms_model.dart';

/// What the review queue shows.
enum ReviewKindFilter {
  /// Everything.
  all('All items'),

  /// Matching: nothing matched.
  unmatched('No room matched'),

  /// Matching: a weak match.
  lowConfidence('Low-confidence match'),

  /// Matching: identities name different places.
  conflict('Sources name different rooms'),

  /// Matching: a building but no room.
  buildingOnly('Building matched, no room'),

  /// Dedupe: a shared IP or key.
  possibleDuplicate('Possible duplicate'),

  /// Dedupe: different MACs.
  macConflict('MAC addresses differ');

  const ReviewKindFilter(this.label);

  /// The words in the filter.
  final String label;

  /// Whether [e] passes.
  bool accepts(ReviewEntry e) => switch (e) {
    MatchEntry(:final item) => switch (this) {
      all => true,
      unmatched => item.reason == ReviewReason.unmatched,
      lowConfidence => item.reason == ReviewReason.lowConfidence,
      conflict => item.reason == ReviewReason.conflict,
      buildingOnly => item.reason == ReviewReason.buildingOnly,
      _ => false,
    },
    DedupeEntry(:final item) => switch (this) {
      all => true,
      possibleDuplicate => item.kind == DedupeReviewKind.possibleDuplicate,
      macConflict => item.kind == DedupeReviewKind.macConflict,
      _ => false,
    },
  };
}

/// The filters of the review queue.
@immutable
class ReviewFilter {
  /// Creates filters.
  const ReviewFilter({this.kind = ReviewKindFilter.all, this.query = ''});

  /// The kind shown.
  final ReviewKindFilter kind;

  /// The search text.
  final String query;

  /// A copy with changes.
  ReviewFilter copyWith({ReviewKindFilter? kind, String? query}) =>
      ReviewFilter(kind: kind ?? this.kind, query: query ?? this.query);

  /// Whether [e] passes.
  bool accepts(ReviewEntry e, RoomsIndex index) {
    if (!kind.accepts(e)) return false;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final text = <String?>[
      ...switch (e) {
        MatchEntry(:final item) => [
          item.label,
          item.explanation,
          for (final ev in item.evidence) ev.result.text,
          for (final c in item.candidates) index.candidateLabel(c),
        ],
        DedupeEntry(:final item) => [
          item.value,
          item.message,
          for (final key in item.identityKeys) ...[
            index.identities[key]?.device.displayName,
            index.identities[key]?.identity.name,
          ],
        ],
      },
    ];
    return q.split(RegExp(r'\s+')).every((t) => matchesQuery(t, text));
  }
}

/// One item in the review queue.
sealed class ReviewEntry {
  const ReviewEntry();

  /// The ID used for selection and dismissal.
  String get id;
}

/// A device or schedule location that matched no room, or matched weakly.
final class MatchEntry extends ReviewEntry {
  /// Wraps [item].
  const MatchEntry(this.item);

  /// The item.
  final MatchReviewItem item;

  @override
  String get id => StatusState.reviewIdOf(item);
}

/// Identities that may be one device.
final class DedupeEntry extends ReviewEntry {
  /// Wraps [item].
  const DedupeEntry(this.item);

  /// The item.
  final DedupeReviewItem item;

  @override
  String get id => item.id;
}

/// Every review item in [status], matching first.
List<ReviewEntry> reviewEntries(StatusState status) => [
  for (final i in status.matchReview) MatchEntry(i),
  for (final i in status.dedupeReview) DedupeEntry(i),
];

/// The progress and result of the review queue's last action.
///
/// The page owns it, not the queue, so a bulk action that runs while the
/// commander looks at another tab keeps its progress and result, and a
/// second action cannot start until it ends.
class ReviewRun extends ChangeNotifier {
  bool _busy = false;
  int _done = 0;
  int _total = 0;
  String? _result;
  bool _resultIsError = false;
  bool _disposed = false;

  /// Whether an action is running.
  bool get busy => _busy;

  /// Items handled so far by the running bulk action.
  int get done => _done;

  /// Items the running bulk action will handle; 0 for a single action.
  int get total => _total;

  /// The sentence reporting the last action, or null.
  String? get result => _result;

  /// Whether [result] reports a failure.
  bool get resultIsError => _resultIsError;

  /// Starts an action over [total] items (0 for a single item). Returns
  /// false when another action is still running.
  bool start({int total = 0}) {
    if (_busy) return false;
    _busy = true;
    _done = 0;
    _total = total;
    _result = null;
    notifyListeners();
    return true;
  }

  /// Reports bulk progress.
  void progress(int done, int total) {
    _done = done;
    _total = total;
    notifyListeners();
  }

  /// Ends the action with [text].
  void finish(String text, {bool error = false}) {
    _busy = false;
    _result = text;
    _resultIsError = error;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The review queue: filters, selection, bulk actions and one card per
/// item.
class ReviewQueue extends StatefulWidget {
  /// Creates the queue.
  const ReviewQueue({
    super.key,
    required this.index,
    required this.actions,
    required this.filter,
    required this.searchController,
    required this.onFilterChanged,
    required this.selection,
    required this.onSelectionChanged,
    required this.run,
    required this.onAnnounce,
  });

  /// The data.
  final RoomsIndex index;

  /// How items are resolved.
  final ReviewActions actions;

  /// The filters in use.
  final ReviewFilter filter;

  /// The search text.
  final TextEditingController searchController;

  /// Called with new filters.
  final ValueChanged<ReviewFilter> onFilterChanged;

  /// The selected item IDs.
  final Set<String> selection;

  /// Called with a new selection.
  final ValueChanged<Set<String>> onSelectionChanged;

  /// The running action, its progress and the last result.
  final ReviewRun run;

  /// Speaks the result of the commander's action. The page does it, so a
  /// bulk action that ends while another tab shows is still reported.
  final ValueChanged<String> onAnnounce;

  @override
  State<ReviewQueue> createState() => _ReviewQueueState();
}

class _ReviewQueueState extends State<ReviewQueue> {
  bool get _busy => widget.run.busy;

  /// The IDs on screen at the last build, in order, so focus can move to
  /// the item that takes a resolved item's place.
  List<String> _shownIds = const [];

  /// The selection checkbox of each card, by review ID.
  final Map<String, FocusNode> _cardFocus = {};
  final FocusNode _resultFocus = FocusNode(debugLabel: 'review result');
  final FocusNode _selectAllFocus = FocusNode(debugLabel: 'select all');

  @override
  void initState() {
    super.initState();
    widget.run.addListener(_onRun);
  }

  @override
  void didUpdateWidget(ReviewQueue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run != widget.run) {
      oldWidget.run.removeListener(_onRun);
      widget.run.addListener(_onRun);
    }
  }

  void _onRun() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.run.removeListener(_onRun);
    for (final n in _cardFocus.values) {
      n.dispose();
    }
    _cardFocus.clear();
    _resultFocus.dispose();
    _selectAllFocus.dispose();
    super.dispose();
  }

  FocusNode _cardNode(String id) =>
      _cardFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'review $id'));

  /// Drops the focus nodes of items that left the queue, after the frame
  /// that removed their cards.
  void _pruneFocusNodes(Set<String> ids) {
    final gone = [
      for (final id in _cardFocus.keys)
        if (!ids.contains(id)) id,
    ];
    if (gone.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // dispose() has already disposed every node.
      if (!mounted) return;
      for (final id in gone) {
        if (ids.contains(id)) continue;
        final node = _cardFocus[id];
        if (node != null && node.context == null) {
          _cardFocus.remove(id)?.dispose();
        }
      }
    });
  }

  /// After an item is resolved its card leaves the queue, taking the
  /// focused button with it. Focus goes to the card that took its place
  /// (or the one before it at the end of the list), else to the result.
  void _refocusAfter(int position) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !focusWasLost()) return;
      final ids = _shownIds;
      if (ids.isNotEmpty && position >= 0) {
        final node = _cardFocus[ids[position.clamp(0, ids.length - 1)]];
        if (node != null && node.context != null) {
          node.requestFocus();
          return;
        }
      }
      if (_resultFocus.context != null) _resultFocus.requestFocus();
    });
  }

  /// Ends the running action with [text]. The run and the page outlive
  /// this queue, so the result is kept and spoken even when the commander
  /// has moved to another tab meanwhile.
  void _report(ReviewRun run, String text, {bool error = false}) {
    run.finish(text, error: error);
    widget.onAnnounce(text);
  }

  Future<void> _single(
    String entryId,
    String done,
    Future<void> Function() action,
  ) async {
    final run = widget.run;
    final position = _shownIds.indexOf(entryId);
    if (!run.start()) return;
    try {
      await action();
      _report(run, done);
    } on Object catch (e) {
      _report(run, actionErrorText(e), error: true);
    } finally {
      if (run.busy) run.finish(run.result ?? '');
      _refocusAfter(position);
    }
  }

  Future<void> _bulk({
    required String verb,
    required int count,
    required String message,
    required Future<BulkOutcome> Function(BulkProgress) run,
  }) async {
    if (_busy || count == 0) return;
    if (count > 1) {
      final ok = await showConfirmDialog(
        context,
        title: '$verb ${plural(count, 'item')}?',
        message: message,
        confirmLabel: '$verb ${plural(count, 'item')}',
      );
      if (!ok || !mounted) return;
    }
    final job = widget.run;
    final select = widget.onSelectionChanged;
    if (!job.start(total: count)) return;
    try {
      final outcome = await run(job.progress);
      final parts = ['$verb: ${plural(outcome.done, 'item')} done.'];
      if (outcome.skipped > 0) {
        parts.add('${plural(outcome.skipped, 'item')} had no suggestion.');
      }
      if (outcome.failed > 0) {
        parts.add('${plural(outcome.failed, 'item')} failed.');
      }
      select({});
      _report(job, parts.join(' '), error: outcome.failed > 0);
    } on Object catch (e) {
      _report(job, actionErrorText(e), error: true);
    } finally {
      if (job.busy) job.finish(job.result ?? '');
      // The bulk buttons are off once the selection is empty; the result
      // is the next place to read.
      keepFocusAfterChange(this, _resultFocus);
    }
  }

  Future<void> _pick(MatchReviewItem item) async {
    if (_busy) return;
    final device = item.subject == ReviewSubject.device;
    final choice = await showRoomPicker(
      context,
      index: widget.index,
      title: device
          ? 'Assign ${item.label} to a room'
          : 'Which room is "${item.label}"?',
      allowBuildingOnly: device,
    );
    if (choice == null || !mounted) return;
    await _single(
      StatusState.reviewIdOf(item),
      _assignedText(item, choice),
      () => widget.actions.assign(item, choice),
    );
  }

  String _assignedText(MatchReviewItem item, RoomChoice choice) {
    final index = widget.index;
    final place = choice.roomId == null
        ? '${index.buildingLabel(choice.buildingId)}, building only'
        : index.roomLabel(choice.roomId!);
    return item.subject == ReviewSubject.device
        ? '${item.label} assigned to $place.'
        : '"${item.label}" added as an alias of $place.';
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    final all = reviewEntries(index.status);
    final shown = [
      for (final e in all)
        if (widget.filter.accepts(e, index)) e,
    ];
    final ids = {for (final e in all) e.id};
    final selection = widget.selection.intersection(ids);
    final selected = [
      for (final e in all)
        if (selection.contains(e.id)) e,
    ];
    final shownIds = {for (final e in shown) e.id};
    _shownIds = [for (final e in shown) e.id];
    _pruneFocusNodes(ids);
    final hiddenSelected = selection.difference(shownIds).length;
    final allShownSelected =
        shown.isNotEmpty && shownIds.every(selection.contains);
    final matchSelected = [
      for (final e in selected)
        if (e is MatchEntry) e.item,
    ];
    final suggestible = [
      for (final i in matchSelected)
        if (suggestionFor(i, index.config) != null) i,
    ];
    final dedupeSelected = [
      for (final e in selected)
        if (e is DedupeEntry) e.item,
    ];
    final run = widget.run;
    final result = run.result;

    final header = <Widget>[
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SearchField(
            label: 'Search the review queue',
            hint: 'Name, location, IP or room',
            controller: widget.searchController,
            onChanged: (q) =>
                widget.onFilterChanged(widget.filter.copyWith(query: q)),
          ),
          FilterDropdown<ReviewKindFilter>(
            label: 'Kind',
            value: widget.filter.kind,
            width: 280,
            options: [for (final k in ReviewKindFilter.values) (k, k.label)],
            onChanged: (k) {
              final next = widget.filter.copyWith(kind: k);
              widget.onFilterChanged(next);
              final n = all.where((e) => next.accepts(e, index)).length;
              Announcer.announceNow(context, '${plural(n, 'item')} shown');
            },
          ),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        shown.length == all.length
            ? '${plural(all.length, 'item')} to review'
            : '${shown.length} of ${plural(all.length, 'item')} shown',
      ),
      if (all.isNotEmpty) ...[
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    LabeledCheckbox(
                      label: 'Select all ${shown.length} shown',
                      focusNode: _selectAllFocus,
                      value: allShownSelected,
                      onChanged: _busy || shown.isEmpty
                          ? null
                          : (v) => widget.onSelectionChanged(
                              v
                                  ? {...selection, ...shownIds}
                                  : selection.difference(shownIds),
                            ),
                    ),
                    Text(
                      hiddenSelected == 0
                          ? '${selection.length} selected'
                          : '${selection.length} selected, $hiddenSelected '
                                'of them not shown by these filters',
                    ),
                    if (selection.isNotEmpty)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                widget.onSelectionChanged({});
                                _selectAllFocus.requestFocus();
                                Announcer.announceNow(
                                  context,
                                  'Selection cleared',
                                );
                              },
                        child: const Text('Clear selection'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: _busy || suggestible.isEmpty
                          ? null
                          : () => _bulk(
                              verb: 'Assign to suggested room',
                              count: suggestible.length,
                              message:
                                  'Each selected item goes to its first '
                                  'suggestion. Devices can be moved again '
                                  'from the Devices tab; schedule locations '
                                  'become aliases of the room.',
                              run: (p) => widget.actions.assignSuggested(
                                suggestible,
                                onProgress: p,
                              ),
                            ),
                      child: Text(
                        'Assign to suggested room (${suggestible.length})',
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: _busy || dedupeSelected.isEmpty
                          ? null
                          : () => _bulk(
                              verb: 'Link as same device',
                              count: dedupeSelected.length,
                              message:
                                  'The source records in each selected item '
                                  'are merged into one device.',
                              run: (p) => widget.actions.linkAll(
                                dedupeSelected,
                                onProgress: p,
                              ),
                            ),
                      child: Text(
                        'Link as same device (${dedupeSelected.length})',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _busy || dedupeSelected.isEmpty
                          ? null
                          : () => _bulk(
                              verb: 'Keep separate',
                              count: dedupeSelected.length,
                              message:
                                  'The source records in each selected item '
                                  'stay separate devices and leave the '
                                  'queue.',
                              run: (p) => widget.actions.keepAllSeparate(
                                dedupeSelected,
                                onProgress: p,
                              ),
                            ),
                      child: Text('Keep separate (${dedupeSelected.length})'),
                    ),
                    OutlinedButton(
                      onPressed: _busy || selected.isEmpty
                          ? null
                          : () => _bulk(
                              verb: 'Dismiss',
                              count: selected.length,
                              message:
                                  'Dismissed items leave the queue. They '
                                  'come back only if they are raised again '
                                  'with different facts.',
                              run: (p) => widget.actions.dismissAll([
                                for (final e in selected) e.id,
                              ], onProgress: p),
                            ),
                      child: Text('Dismiss (${selected.length})'),
                    ),
                  ],
                ),
                if (run.busy && run.total > 0) ...[
                  const SizedBox(height: 8),
                  // A batched action finishes every item in one step, so
                  // "0 of N" would suggest a count that never moves. Until
                  // the first item is done, say what is being worked on.
                  Text(
                    run.done == 0
                        ? 'Working on ${plural(run.total, 'item')}…'
                        : 'Working: ${run.done} of ${run.total}',
                  ),
                  const SizedBox(height: 4),
                  if (run.done == 0)
                    // Moving bar only where motion is welcome; the text
                    // above says the work is under way either way. The
                    // still bar is hidden from screen readers, which would
                    // otherwise hear "0%" for work that is under way.
                    Motion.of(context).reduced
                        ? const ExcludeSemantics(
                            child: LinearProgressIndicator(value: 0),
                          )
                        : const LinearProgressIndicator(
                            semanticsLabel: 'Progress',
                          )
                  else
                    LinearProgressIndicator(
                      value: run.done / run.total,
                      // The value must be a number from 0 to 100; the
                      // words are in the text above.
                      semanticsLabel: 'Progress',
                      semanticsValue: '${(run.done * 100 / run.total).round()}',
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
      if (result != null && result.isNotEmpty)
        ResultText(result, isError: run.resultIsError, focusNode: _resultFocus),
      if (index.status.paused)
        const ResultText(
          'Updates are paused. Resolved items leave the queue when you '
          'resume updates.',
        ),
      const SizedBox(height: 8),
      if (all.isEmpty)
        const EmptyState(
          icon: Icons.task_alt,
          title: 'Nothing to review',
          text:
              'Every device and schedule location matched a room, and no '
              'possible duplicates were found.',
        )
      else if (shown.isEmpty)
        const EmptyState(
          icon: Icons.filter_alt_outlined,
          text: 'No review items match these filters.',
        ),
    ];

    return ListView.builder(
      key: const PageStorageKey<String>('review list'),
      padding: const EdgeInsets.all(16),
      itemCount: header.length + shown.length,
      itemBuilder: (context, i) {
        if (i < header.length) return header[i];
        final e = shown[i - header.length];
        return _ReviewCard(
          key: ValueKey(e.id),
          entry: e,
          index: index,
          selected: selection.contains(e.id),
          selectFocusNode: _cardNode(e.id),
          busy: _busy,
          onSelected: (v) => widget.onSelectionChanged(
            v ? {...selection, e.id} : ({...selection}..remove(e.id)),
          ),
          onAssign: (item, c) {
            final choice = RoomChoice(
              buildingId: c.buildingId,
              roomId: c.roomId,
            );
            _single(
              e.id,
              _assignedText(item, choice),
              () => widget.actions.assign(item, choice),
            );
          },
          onPick: _pick,
          onLink: (item) => _single(
            e.id,
            'Linked as one device.',
            () => widget.actions.link(item),
          ),
          onSeparate: (item) => _single(
            e.id,
            'Kept as separate devices.',
            () => widget.actions.keepSeparate(item),
          ),
          onDismiss: () => _single(
            e.id,
            'Item dismissed.',
            () => widget.actions.dismiss(e.id),
          ),
        );
      },
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    super.key,
    required this.entry,
    required this.index,
    required this.selected,
    required this.selectFocusNode,
    required this.busy,
    required this.onSelected,
    required this.onAssign,
    required this.onPick,
    required this.onLink,
    required this.onSeparate,
    required this.onDismiss,
  });

  final ReviewEntry entry;
  final RoomsIndex index;
  final bool selected;
  final FocusNode selectFocusNode;

  /// While an action runs, selection is locked. The action buttons stay
  /// enabled, because disabling the focused button would drop keyboard
  /// focus; the queue ignores presses while busy.
  final bool busy;
  final ValueChanged<bool> onSelected;
  final void Function(MatchReviewItem, MatchCandidate) onAssign;
  final ValueChanged<MatchReviewItem> onPick;
  final ValueChanged<DedupeReviewItem> onLink;
  final ValueChanged<DedupeReviewItem> onSeparate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final (title, chip, facts, actions) = switch (entry) {
      MatchEntry(:final item) => _match(item),
      DedupeEntry(:final item) => _dedupe(item),
    };
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                LabeledCheckbox(
                  label: 'Select $title',
                  focusNode: selectFocusNode,
                  value: selected,
                  onChanged: busy ? null : onSelected,
                ),
                chip,
              ],
            ),
            Heading(title, level: 3),
            const SizedBox(height: 4),
            for (final f in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(f),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ...actions,
                TextButton(
                  onPressed: onDismiss,
                  child: Text('Dismiss', semanticsLabel: 'Dismiss $title'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  (String, Widget, List<String>, List<Widget>) _match(MatchReviewItem item) {
    final isDevice = item.subject == ReviewSubject.device;
    final device = isDevice ? index.status.deviceById(item.subjectId) : null;
    final facts = <String>[
      isDevice
          ? 'Device. Now in: ${device == null ? 'not reported' : index.placeOf(device)}.'
          : 'Schedule location, used by ${plural(item.occurrences, 'booking')} today.',
      item.explanation,
      for (final ev in item.evidence)
        '${matchFieldLabel(ev.field)} "${ev.result.text}": '
            '${ev.result.isMatched ? _resultPlace(ev.result) : 'no match'}'
            '${ev.identityKey == null ? '' : ' (${_sourceOf(ev.identityKey!)})'}.',
      for (final c in item.candidates.take(5))
        'Could be ${index.candidateLabel(c)}: ${c.reason}.',
    ];
    final usable = [
      for (final c in item.candidates)
        if (index.buildings.containsKey(c.buildingId) &&
            (c.roomId == null || index.rooms.containsKey(c.roomId)) &&
            (isDevice || c.roomId != null))
          c,
    ].take(3);
    final actions = <Widget>[
      for (final c in usable)
        FilledButton.tonal(
          onPressed: () => onAssign(item, c),
          child: Text(
            isDevice
                ? 'Assign to ${index.candidateLabel(c)}'
                : 'Add as alias of ${index.candidateLabel(c)}',
            semanticsLabel: isDevice
                ? 'Assign ${item.label} to ${index.candidateLabel(c)}'
                : 'Add ${item.label} as alias of ${index.candidateLabel(c)}',
          ),
        ),
      OutlinedButton(
        onPressed: () => onPick(item),
        child: Text(
          'Pick a room',
          semanticsLabel: 'Pick a room for ${item.label}',
        ),
      ),
    ];
    final spec = StatusSpec(
      reviewReasonLabel(item.reason),
      switch (item.reason) {
        ReviewReason.unmatched => Icons.help_outline,
        ReviewReason.lowConfidence => Icons.rule,
        ReviewReason.conflict => Icons.compare_arrows,
        ReviewReason.buildingOnly => Icons.apartment,
      },
      item.reason == ReviewReason.conflict ? Tone.attention : Tone.neutral,
    );
    return (item.label, StatusChip.spec(spec), facts, actions);
  }

  String _resultPlace(MatchResult r) {
    final room = r.roomId;
    if (room != null && index.rooms.containsKey(room)) {
      return index.roomLabel(room);
    }
    final b = r.buildingId;
    if (b == null) return 'no match';
    final number = r.roomNumber;
    return number == null
        ? index.buildingLabel(b)
        : '${index.buildingLabel(b)} $number, not a known room';
  }

  String _sourceOf(String identityKey) {
    final found = index.identities[identityKey];
    if (found != null) return index.sourceLabel(found.identity.sourceId);
    final slash = identityKey.indexOf('/');
    return slash < 0
        ? identityKey
        : index.sourceLabel(identityKey.substring(0, slash));
  }

  (String, Widget, List<String>, List<Widget>) _dedupe(DedupeReviewItem item) {
    final title =
        '${dedupeKindLabel(item.kind)}: ${dedupeKeyLabel(item.matchedOn)} '
        '${item.value}';
    final facts = <String>[
      item.message,
      for (final key in item.identityKeys) _identityFact(key),
    ];
    final actions = <Widget>[
      FilledButton.tonal(
        onPressed: () => onLink(item),
        child: Text(
          'Link as same device',
          semanticsLabel: 'Link $title as same device',
        ),
      ),
      OutlinedButton(
        onPressed: () => onSeparate(item),
        child: Text('Keep separate', semanticsLabel: 'Keep $title separate'),
      ),
    ];
    final spec = StatusSpec(
      dedupeKindLabel(item.kind),
      item.kind == DedupeReviewKind.macConflict
          ? Icons.compare_arrows
          : Icons.content_copy_outlined,
      item.kind == DedupeReviewKind.macConflict ? Tone.attention : Tone.neutral,
    );
    return (title, StatusChip.spec(spec), facts, actions);
  }

  String _identityFact(String key) {
    final found = index.identities[key];
    if (found == null) return '$key: no longer reported.';
    final i = found.identity;
    final parts = [
      i.name ?? found.device.displayName,
      if (i.ip != null) 'IP ${i.ip}',
      if (i.mac != null) 'MAC ${i.mac}',
      if (i.hostname != null) 'hostname ${i.hostname}',
      'in ${index.placeOf(found.device)}',
    ];
    return '${index.sourceLabel(i.sourceId)}: ${parts.join(', ')}.';
  }
}
