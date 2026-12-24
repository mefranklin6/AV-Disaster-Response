import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../../state/status_state.dart';
import '../../widgets/copy_button.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/screen_body.dart';
import '../../widgets/status_chip.dart';
import 'declare_section.dart';
import 'incident_widgets.dart';
import 'incident_header.dart';
import 'messages_section.dart';
import 'plan_board.dart';
import 'run_sheets_section.dart';
import 'technicians_section.dart';
import 'timeline_section.dart';

/// The Incident page: declare or confirm an incident, then run it with
/// technicians, the plan board, run sheets, message drafts and the
/// timeline.
///
/// It reads [IncidentCommandState] (and [StatusState] for device facts
/// and the pause state). Without those providers, as in shell-only tests,
/// it shows a short placeholder.
class IncidentScreen extends StatelessWidget {
  /// Creates the page.
  const IncidentScreen({
    super.key,
    this.headingFocusNode,
    this.clipboardWriter,
    this.recoveryHold,
  });

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// Replaces the system clipboard, for tests.
  final ClipboardWriter? clipboardWriter;

  /// How long a new recovery suggestion must stay before it is shown;
  /// one minute by default.
  final Duration? recoveryHold;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState?>();
    if (state == null) {
      return ScreenBody(
        title: 'Incident',
        headingFocusNode: headingFocusNode,
        children: const [
          EmptyState(
            icon: Icons.emergency_outlined,
            title: 'No incident is open',
            text:
                'When an incident is open, this page holds the plan board, '
                'run sheets, room status, message drafts and the timeline.',
          ),
        ],
      );
    }
    return _IncidentPage(
      headingFocusNode: headingFocusNode,
      clipboardWriter: clipboardWriter,
      recoveryHold: recoveryHold,
    );
  }
}

class _IncidentPage extends StatefulWidget {
  const _IncidentPage({
    required this.headingFocusNode,
    required this.clipboardWriter,
    required this.recoveryHold,
  });

  final FocusNode? headingFocusNode;
  final ClipboardWriter? clipboardWriter;
  final Duration? recoveryHold;

  @override
  State<_IncidentPage> createState() => _IncidentPageState();
}

/// The page's parts, in page order. Each part's heading is a focus
/// anchor.
enum _Part {
  suggestion,
  declare,
  header,
  technicians,
  board,
  runSheets,
  messages,
  timeline,
}

class _IncidentPageState extends State<_IncidentPage> {
  /// The plan time at which the commander last changed a start place.
  DateTime? _startEditedForPlan;

  final FocusNode _pageNode = FocusNode(
    debugLabel: 'Incident page',
    canRequestFocus: false,
    skipTraversal: true,
  );
  late final Map<_Part, FocusNode> _partNodes = {
    for (final p in _Part.values)
      p: FocusNode(
        debugLabel: 'Incident ${p.name}',
        canRequestFocus: false,
        skipTraversal: true,
      ),
  };
  late final Map<_Part, FocusNode> _anchors = {
    for (final p in _Part.values)
      p: FocusNode(debugLabel: 'Incident ${p.name} heading'),
  };

  /// The control on this page that last had focus, and its part.
  FocusNode? _lastFocused;
  _Part? _lastPart;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusMoved);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusMoved);
    _pageNode.dispose();
    for (final n in [..._partNodes.values, ..._anchors.values]) {
      n.dispose();
    }
    super.dispose();
  }

  /// Follows keyboard focus. When the control that had focus on this page
  /// goes away (such as "Declare incident", "Remove Tech 2" or the Replan
  /// prompt), Flutter moves focus back to whatever had it before: the
  /// navigation, or another control on the page where Enter would do
  /// something else. Then focus moves instead to the heading of that
  /// section, or of the nearest section still shown, so keyboard and
  /// screen reader users keep their place (WCAG 2.4.3).
  void _focusMoved() {
    if (!mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    final last = _lastFocused;
    final lastPart = _lastPart;
    final inPage = primary != null && primary.ancestors.contains(_pageNode);
    _lastFocused = inPage ? primary : null;
    _lastPart = null;
    if (inPage) {
      for (final e in _partNodes.entries) {
        if (primary.ancestors.contains(e.value)) _lastPart = e.key;
      }
    }
    // Focus the commander moves (Tab, a click, a dialog) leaves the old
    // control in place; only a removed control means focus was lost.
    if (last == null || last == primary || _attached(last)) return;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      // Only if nothing else moved focus in the meantime.
      if (FocusManager.instance.primaryFocus == primary) _rescue(lastPart);
    });
    binding.scheduleFrame();
  }

  bool _attached(FocusNode node) =>
      (node.context?.mounted ?? false) && node.canRequestFocus;

  void _rescue(_Part? lost) {
    if (!mounted) return;
    const order = _Part.values;
    final from = lost?.index ?? 0;
    for (final i in [
      for (var i = from; i < order.length; i++) i,
      for (var i = from - 1; i >= 0; i--) i,
    ]) {
      final node = _anchors[order[i]]!;
      if (!_attached(node)) continue;
      node.requestFocus();
      final ctx = node.context;
      if (ctx != null && ctx.mounted) {
        unawaited(Scrollable.ensureVisible(ctx));
      }
      return;
    }
  }

  Widget _part(_Part part, Widget child) => Focus(
    focusNode: _partNodes[part],
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    child: SectionAnchor(node: _anchors[part]!, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final status = context.watch<StatusState?>();
    final paused = status?.paused ?? false;
    final monitoringPaused = status?.monitoringPaused ?? false;
    final open = state.hasOpenIncident;
    final planAt = state.plans?.current.createdAt;
    // A plan made after the edit already uses the new start place.
    final startEdited = planAt != null && _startEditedForPlan == planAt;

    // Built in full: a lazy list would drop or skip laying out sections
    // scrolled away, so Tab and Shift+Tab could not reach their controls,
    // and typed text would be lost. The column keeps the sections inside
    // the page's focus node.
    return ScreenBody(
      title: 'Incident',
      headingFocusNode: widget.headingFocusNode,
      lazy: false,
      children: [
        Focus(
          focusNode: _pageNode,
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (paused || monitoringPaused) ...[
                _PausedNotice(
                  displayPaused: paused,
                  monitoringPaused: monitoringPaused,
                  onResume: paused ? status!.resume : null,
                  onResumeMonitoring: monitoringPaused
                      ? status!.resumeMonitoring
                      : null,
                ),
                const SizedBox(height: 16),
              ],
              if (!open) ...[
                _part(_Part.suggestion, SuggestionSection(paused: paused)),
                _part(_Part.declare, const DeclareSection()),
              ] else ...[
                _part(
                  _Part.header,
                  IncidentHeader(paused: paused, holdFor: widget.recoveryHold),
                ),
                const SizedBox(height: 16),
                _part(
                  _Part.technicians,
                  TechniciansSection(
                    onStartChanged: () => setState(() {
                      final at = context
                          .read<IncidentCommandState>()
                          .plans
                          ?.current;
                      _startEditedForPlan = at?.createdAt;
                    }),
                  ),
                ),
                const SizedBox(height: 16),
                _part(
                  _Part.board,
                  PlanBoardSection(
                    paused: paused,
                    techniciansEdited: startEdited,
                  ),
                ),
                const SizedBox(height: 16),
                _part(
                  _Part.runSheets,
                  RunSheetsSection(writer: widget.clipboardWriter),
                ),
                const SizedBox(height: 16),
                _part(
                  _Part.messages,
                  MessagesSection(writer: widget.clipboardWriter),
                ),
                const SizedBox(height: 16),
                _part(_Part.timeline, TimelineSection(paused: paused)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Says that live updates or monitoring are paused, with the resume
/// buttons. Incident commands keep working either way.
class _PausedNotice extends StatelessWidget {
  const _PausedNotice({
    required this.displayPaused,
    required this.monitoringPaused,
    required this.onResume,
    required this.onResumeMonitoring,
  });

  final bool displayPaused;
  final bool monitoringPaused;
  final VoidCallback? onResume;
  final VoidCallback? onResumeMonitoring;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = [
      if (displayPaused)
        'Live updates are paused. Device facts, recovery facts and '
            'detection updates on this page stay as they were.',
      if (monitoringPaused)
        'Monitoring is paused. The app is not checking the data sources.',
      'Incident commands still work.',
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StatusChip(
            label: 'Paused',
            icon: Icons.pause_circle_outline,
            tone: Tone.neutral,
          ),
          const SizedBox(height: 8),
          for (final l in lines) Text(l),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (onResume != null)
                OutlinedButton.icon(
                  onPressed: onResume,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Resume updates'),
                ),
              if (onResumeMonitoring != null)
                OutlinedButton.icon(
                  onPressed: onResumeMonitoring,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Resume monitoring'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
