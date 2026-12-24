import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/incident_command_state.dart';
import '../../../state/status_state.dart';
import '../../shell/destinations.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/screen_body.dart';
import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'export_dialog.dart';
import 'history_actions.dart';
import 'history_format.dart';
import 'incident_detail.dart';

/// The History page: every stored incident in a sortable table, newest
/// first, with open ones flagged, and one incident's detail with its
/// after-action export and delete.
///
/// It reads [IncidentCommandState.history]. While the commander has paused
/// updates (`StatusState.paused`, WCAG 2.2.2) the table keeps showing what
/// it showed. The detail replaces the table, with a "Back to all
/// incidents" button that returns focus to the row that opened it.
class HistoryScreen extends StatefulWidget {
  /// Creates the page.
  const HistoryScreen({super.key, this.headingFocusNode});

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String? _selectedId;
  final Set<String> _deleted = {};
  final Map<String, FocusNode> _rowFocus = {};
  final FocusNode _backFocus = FocusNode(debugLabel: 'history back');
  final FocusNode _ownHeadingFocus = FocusNode(debugLabel: 'history heading');
  List<Incident>? _shown;
  Future<Plan?>? _plan;
  String? _notice;
  String? _detailError;
  String? _listNotice;

  FocusNode get _headingFocus => widget.headingFocusNode ?? _ownHeadingFocus;

  FocusNode _focusFor(String id) =>
      _rowFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'history $id'));

  @override
  void dispose() {
    for (final node in _rowFocus.values) {
      node.dispose();
    }
    _backFocus.dispose();
    _ownHeadingFocus.dispose();
    super.dispose();
  }

  /// Moves focus to [node] after the next frame, or to the page heading
  /// when [node] is not on screen then (its row was removed or not built),
  /// so focus is never lost (WCAG 2.4.3).
  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = node.context != null ? node : _headingFocus;
      final targetContext = target.context;
      if (targetContext == null) return;
      target.requestFocus();
      Scrollable.ensureVisible(targetContext, alignment: 0.1);
    });
  }

  Future<Plan?> _loadPlan(Incident incident) async {
    final state = context.read<IncidentCommandState?>();
    final plans = await state?.loadPlans(incident.id);
    return plans?.current;
  }

  void _open(Incident incident) {
    setState(() {
      _selectedId = incident.id;
      _plan = _loadPlan(incident);
      _notice = null;
      _detailError = null;
      _listNotice = null;
    });
    _focusAfterFrame(_backFocus);
  }

  void _back() {
    final id = _selectedId;
    setState(() {
      _selectedId = null;
      _plan = null;
      _notice = null;
      _detailError = null;
    });
    if (id != null) _focusAfterFrame(_focusFor(id));
  }

  Future<void> _export(Incident incident) async {
    final state = context.read<IncidentCommandState?>();
    if (state == null) return;
    final saver = context.read<AfterActionSaver?>() ?? const AfterActionSaver();
    final path = await showExportDialog(
      context,
      incident: incident,
      state: state,
      saver: saver,
    );
    if (path == null || !mounted) return;
    final message = 'Report saved as ${HistoryFormat.baseName(path)}.';
    setState(() {
      _notice = message;
      _detailError = null;
    });
    Announcer.announceNow(context, message);
  }

  Future<void> _delete(Incident incident, IncidentDeleter deleter) async {
    final opened = HistoryFormat.dateTime(
      incident.openedAt,
      TimeText.of(context),
    );
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete this incident?',
      message:
          'The incident opened $opened, with its timeline, room outcomes '
          'and plans, will be deleted from this computer. Export the '
          'after-action report first if you need it. This cannot be '
          'undone.',
      confirmLabel: 'Delete incident',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await deleter.deleteIncident(incident.id);
    } on Object {
      if (!mounted) return;
      setState(() {
        _notice = null;
        _detailError = 'The incident was not deleted. Try again.';
      });
      return;
    }
    if (!mounted) return;
    final message = 'Incident opened $opened deleted.';
    setState(() {
      _deleted.add(incident.id);
      _selectedId = null;
      _plan = null;
      _notice = null;
      _detailError = null;
      _listNotice = message;
    });
    _rowFocus.remove(incident.id)?.dispose();
    Announcer.announceNow(context, message);
    _focusAfterFrame(_headingFocus);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState?>();
    final config = context.watch<AppConfigState?>()?.config;
    final status = context.watch<StatusState?>();
    final navigation = context.read<ShellNavigation?>();
    final deleter =
        context.read<IncidentDeleter?>() ??
        (state == null ? null : _StateDeleter(state));
    final retention = config?.settings.retention ?? const RetentionSettings();
    final now = clock.now();

    // Keep what is shown while updates are paused (WCAG 2.2.2).
    final paused = status?.paused ?? false;
    if (!paused || _shown == null) _shown = state?.history ?? const [];
    final history = [
      for (final i in _shown!)
        if (!_deleted.contains(i.id)) i,
    ];
    String? roomOfDevice(String id) => status?.deviceById(id)?.roomId;

    final selected = history.firstWhereOrNull((i) => i.id == _selectedId);
    if (_selectedId != null && selected == null) {
      // The incident shown was removed (deleted elsewhere or past
      // retention): show the table and move focus off the removed
      // detail.
      _selectedId = null;
      _plan = null;
      _notice = null;
      _detailError = null;
      _focusAfterFrame(_headingFocus);
    }
    final children = <Widget>[
      _RetentionNote(
        text: HistoryFormat.retentionNote(retention),
        onOpenSettings: navigation == null
            ? null
            : () => navigation.go(AppDestination.settings),
      ),
      const SizedBox(height: 16),
    ];

    if (selected != null) {
      children.add(
        IncidentDetail(
          incident: selected,
          config: config,
          now: now,
          plan: _plan ?? Future.value(),
          onBack: _back,
          backFocusNode: _backFocus,
          onExport: () => _export(selected),
          onDelete: deleter == null ? null : () => _delete(selected, deleter),
          onOpenIncidentScreen: navigation == null
              ? null
              : () => navigation.go(AppDestination.incident),
          notice: _notice,
          error: _detailError,
          roomOfDevice: roomOfDevice,
        ),
      );
    } else {
      if (_listNotice case final notice?) {
        children.addAll([Text(notice), const SizedBox(height: 16)]);
      }
      if (history.isEmpty) {
        children.add(
          const EmptyState(
            icon: Icons.history,
            title: 'No past incidents',
            text:
                'Incidents are listed here once one is declared or a '
                'suggestion is confirmed.',
          ),
        );
      } else {
        children.add(
          _HistoryTable(
            incidents: history,
            now: now,
            focusFor: _focusFor,
            onOpen: _open,
            roomOfDevice: roomOfDevice,
          ),
        );
      }
    }

    return ScreenBody(
      title: 'History',
      headingFocusNode: _headingFocus,
      children: children,
    );
  }
}

/// How long closed incidents are kept, with a way to Settings.
class _RetentionNote extends StatelessWidget {
  const _RetentionNote({required this.text, required this.onOpenSettings});

  final String text;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(Icons.info_outline, color: cs.onSurface),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
        if (onOpenSettings != null)
          TextButton.icon(
            onPressed: onOpenSettings,
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Open Settings'),
          ),
      ],
    );
  }
}

/// Every incident, newest first; the Opened cell opens the detail.
class _HistoryTable extends StatelessWidget {
  const _HistoryTable({
    required this.incidents,
    required this.now,
    required this.focusFor,
    required this.onOpen,
    required this.roomOfDevice,
  });

  final List<Incident> incidents;
  final DateTime now;
  final FocusNode Function(String id) focusFor;
  final void Function(Incident) onOpen;
  final String? Function(String deviceId) roomOfDevice;

  @override
  Widget build(BuildContext context) {
    final time = TimeText.of(context);
    final open = incidents.where((i) => i.isOpen).length;
    final summary = open == 0
        ? '${plural(incidents.length, 'incident')}.'
        : '${plural(incidents.length, 'incident')}, $open still open.';
    int rooms(Incident i) =>
        HistoryFormat.affectedRooms(i, roomOfDevice: roomOfDevice).length;
    final farFuture = DateTime.utc(9999);

    return SectionCard(
      title: 'Past incidents',
      children: [
        Text(summary),
        const SizedBox(height: 4),
        const Text('Select an opening time to see the incident.'),
        const SizedBox(height: 8),
        SortableTable<Incident>(
          rows: incidents,
          rowKey: (i) => i.id,
          initialSortColumn: 0,
          initialAscending: false,
          columns: [
            TableColumnSpec(
              label: 'Opened',
              compare: (a, b) => a.openedAt.compareTo(b.openedAt),
              cell: (i) {
                final text = HistoryFormat.dateTime(i.openedAt, time);
                return TextButton(
                  focusNode: focusFor(i.id),
                  onPressed: () => onOpen(i),
                  child: Text(text, semanticsLabel: '$text, show details'),
                );
              },
            ),
            TableColumnSpec(
              label: 'State',
              compare: (a, b) => a.state.index.compareTo(b.state.index),
              cell: (i) => StatusChip.incident(i.state),
            ),
            TableColumnSpec(
              label: 'Closed',
              compare: (a, b) =>
                  (a.closedAt ?? farFuture).compareTo(b.closedAt ?? farFuture),
              cell: (i) => Text(
                i.closedAt == null
                    ? 'Still open'
                    : HistoryFormat.dateTime(i.closedAt!, time),
              ),
            ),
            TableColumnSpec(
              label: 'Duration',
              compare: (a, b) => HistoryFormat.lengthOf(
                a,
                now,
              ).compareTo(HistoryFormat.lengthOf(b, now)),
              cell: (i) => Text(HistoryFormat.durationText(i, now)),
            ),
            TableColumnSpec(
              label: 'Kind',
              compare: (a, b) =>
                  HistoryFormat.kind(a.kind)
                      .compareTo(HistoryFormat.kind(b.kind)),
              cell: (i) => Text(HistoryFormat.kind(i.kind)),
            ),
            TableColumnSpec(
              label: 'Rooms affected',
              numeric: true,
              compare: (a, b) => rooms(a).compareTo(rooms(b)),
              cell: (i) => Text('${rooms(i)}'),
            ),
            TableColumnSpec(
              label: 'Done',
              numeric: true,
              compare: (a, b) => HistoryFormat.roomsIn(
                a,
                RoomWorkState.done,
              ).compareTo(HistoryFormat.roomsIn(b, RoomWorkState.done)),
              cell: (i) =>
                  Text('${HistoryFormat.roomsIn(i, RoomWorkState.done)}'),
            ),
            TableColumnSpec(
              label: 'Blocked',
              numeric: true,
              compare: (a, b) => HistoryFormat.roomsIn(
                a,
                RoomWorkState.blocked,
              ).compareTo(HistoryFormat.roomsIn(b, RoomWorkState.blocked)),
              cell: (i) =>
                  Text('${HistoryFormat.roomsIn(i, RoomWorkState.blocked)}'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Deletes through [IncidentCommandState], which rethrows failures so the
/// screen can say the incident was not deleted.
final class _StateDeleter implements IncidentDeleter {
  _StateDeleter(this._state);

  final IncidentCommandState _state;

  @override
  Future<void> deleteIncident(String incidentId) =>
      _state.deleteIncident(incidentId);
}
