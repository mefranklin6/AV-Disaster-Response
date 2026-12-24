import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../app.dart' show AppRoutes;
import '../../../state/app_config_state.dart';
import '../../../state/incident_command_state.dart';
import '../../../state/schedule_state.dart';
import '../../../state/status_state.dart';
import '../../shell/destinations.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/screen_body.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'baseline_line_section.dart';
import 'board_notices.dart';
import 'building_impact_section.dart';
import 'source_health_section.dart';
import 'status_text.dart';
import 'suggestion_panel.dart';
import 'totals_section.dart';

/// The status board, the home page: what is down, where, and what the
/// sources say, at a glance.
///
/// It performs the following:
/// 1. Says when updates or monitoring are paused, with resume buttons.
/// 2. Shows a detection suggestion with its facts and patterns, to
///    declare or dismiss.
/// 3. Totals: devices by state against every tracked device, in plain
///    sentences. A failing source's devices read Unknown, never Offline.
/// 4. Network baseline: how many baseline hosts are not answering ping,
///    or that no baseline is saved or ping monitoring is off, with a link
///    to the Network page.
/// 5. One card per source: status in words, last good data, data age and
///    its safe message.
/// 6. Buildings ranked by impact in a sortable table.
/// 7. How many items wait in the review queue, with a link that opens
///    the Review queue tab of Rooms & devices.
///
/// "Declare incident" is always available under the heading; with an
/// incident open it becomes "Open incident".
///
/// The board reads [StatusState], which freezes while updates are paused;
/// this screen only renders it. Live changes are announced by the shell,
/// on every page, so this screen does not announce them itself.
class StatusScreen extends StatefulWidget {
  /// Creates the page.
  const StatusScreen({super.key, this.headingFocusNode, this.now});

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// Supplies the current time for data ages; the zone's clock when null.
  /// For tests.
  final DateTime Function()? now;

  @override
  State<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<StatusScreen> {
  /// On "Declare incident" or "Open incident", so focus has somewhere to
  /// go when the button that had it disappears.
  final FocusNode _primaryFocus = FocusNode(debugLabel: 'Status primary');

  /// What went wrong when this screen last declared an incident by hand.
  /// Kept here, not read from [IncidentCommandState.lastError], so an
  /// error from another screen is not shown as this button's error.
  String? _declareError;

  /// What went wrong when this screen last confirmed the suggestion.
  String? _suggestionError;

  @override
  void dispose() {
    _primaryFocus.dispose();
    super.dispose();
  }

  /// After the next frame, moves focus to the board's first action (or the
  /// heading) when the control that had it has gone, so Tab carries on
  /// from the top of the board instead of the start of the window.
  void _keepFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus;
      if (focused != null &&
          focused is! FocusScopeNode &&
          focused.context != null) {
        return;
      }
      if (_primaryFocus.context != null) {
        _primaryFocus.requestFocus();
      } else if (widget.headingFocusNode?.context != null) {
        widget.headingFocusNode!.requestFocus();
      }
    });
  }

  void _setError(void Function() change) {
    if (mounted) setState(change);
  }

  DateTime _now() => widget.now?.call() ?? clock.now();

  void _go(AppDestination destination) =>
      Provider.of<ShellNavigation?>(context, listen: false)?.go(destination);

  Future<void> _declare(
    StatusState status,
    IncidentCommandState incident,
  ) async {
    final offline = status.summary.overall.offline;
    final ok = await showConfirmDialog(
      context,
      title: 'Declare an incident?',
      message:
          '${offline == 0 ? 'No devices are offline now.' : '${plural(offline, 'device')} ${offline == 1 ? 'is' : 'are'} offline now.'} '
          'The incident starts with every device that is offline when you '
          'declare it.'
          '${status.paused ? ' Updates are paused on this screen; the incident uses the newest data.' : ''}',
      confirmLabel: 'Declare incident',
    );
    if (!ok || !mounted) return;
    _setError(() => _declareError = null);
    try {
      await incident.declare();
    } on Object {
      final message = incident.lastError ?? 'The incident could not be opened.';
      _setError(() => _declareError = message);
      if (mounted) Announcer.announceNow(context, message);
      _keepFocus();
      return;
    }
    if (!mounted) return;
    Announcer.announceNow(context, 'Incident declared.');
    _go(AppDestination.incident);
  }

  Future<void> _confirmSuggestion(IncidentCommandState incident) async {
    _setError(() => _suggestionError = null);
    try {
      final opened = await incident.confirmSuggestion();
      if (opened == null || !mounted) return;
    } on Object {
      final message = incident.lastError ?? 'The incident could not be opened.';
      _setError(() => _suggestionError = message);
      if (mounted) Announcer.announceNow(context, message);
      _keepFocus();
      return;
    }
    Announcer.announceNow(context, 'Incident declared.');
    _go(AppDestination.incident);
  }

  void _dismissSuggestion(IncidentCommandState incident) {
    _setError(() => _suggestionError = null);
    incident.dismissSuggestion();
    Announcer.announceNow(context, 'Suggestion dismissed.');
    _keepFocus();
  }

  @override
  Widget build(BuildContext context) {
    // One traversal group, so Tab moves through the whole board in
    // reading order instead of interleaving with the navigation rail.
    return FocusTraversalGroup(child: _board(context));
  }

  Widget _board(BuildContext context) {
    final status = context.watch<StatusState?>();
    final configState = context.watch<AppConfigState?>();
    final incident = context.watch<IncidentCommandState?>();
    final schedule = context.watch<ScheduleState?>();
    final config = configState?.config;

    if (status == null || config == null || !config.isConfigured) {
      return ScreenBody(
        title: AppDestination.status.label,
        headingFocusNode: widget.headingFocusNode,
        children: [
          EmptyState(
            icon: Icons.dashboard_outlined,
            title: 'Not set up yet',
            text:
                'Set up the campus and at least one device source to see '
                'source health, offline devices and buildings ranked by '
                'impact.',
            action: FilledButton(
              onPressed: () => Navigator.of(context).pushNamed(AppRoutes.setup),
              child: const Text('Open setup'),
            ),
          ),
        ],
      );
    }

    final now = _now();
    final time = TimeText.of(context);
    final sources = config.sources;
    final hasDeviceSource = sources.any(
      (s) => s.enabled && s.kind.providesDevices,
    );
    final health = status.allSourceHealth;
    final polling = status.polling;
    final summary = status.summary;
    final snapshot = status.snapshot;

    final down = <DownSource>[
      for (final s in sources)
        if (s.enabled && s.kind.providesDevices)
          if (health[s.id] case final h? when isSourceDown(h.status))
            DownSource(
              label: s.label,
              status: h.status,
              lastSuccess: h.lastSuccess,
              unknownDevices: status.activeDevices
                  .where(
                    (d) =>
                        d.sourceIds.contains(s.id) &&
                        status.stateOf(d.id) == DeviceState.unknown,
                  )
                  .length,
            ),
    ];

    final actions = <Widget>[
      if (incident != null) _declareButton(status, incident),
    ];

    final children = <Widget>[];
    void add(Widget w) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 16));
      children.add(w);
    }

    // Right under the button that failed.
    final declareError = _declareError;
    if (declareError != null && incident != null) {
      add(
        Text(
          declareError,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }

    if (status.paused || status.monitoringPaused) {
      final shownAt = status.lastUpdated;
      add(
        PausedNotice(
          displayPaused: status.paused,
          monitoringPaused: status.monitoringPaused,
          shownAt: shownAt == null ? null : momentText(shownAt, now, time),
          pendingUpdate: status.hasPendingUpdate,
          onResumeUpdates: () {
            status.resume();
            _keepFocus();
          },
          onResumeMonitoring: () {
            status.resumeMonitoring();
            _keepFocus();
          },
        ),
      );
    }

    final suggestion = incident?.suggestion;
    if (incident != null && suggestion != null && !incident.hasOpenIncident) {
      add(
        SuggestionPanel(
          suggestion: suggestion,
          now: now,
          busy: incident.busy,
          error: _suggestionError,
          onDeclare: () => unawaited(_confirmSuggestion(incident)),
          onDismiss: () => _dismissSuggestion(incident),
        ),
      );
    }

    if (!hasDeviceSource) {
      add(
        EmptyState(
          icon: Icons.sensors_off_outlined,
          title: 'No device sources',
          text:
              'No device source is turned on, so no device status can be '
              'shown. Add or turn on a source such as GVE, '
              'AV-System-Metrics, NetDisco or a ping sweep.',
          action: OutlinedButton(
            onPressed: () => _go(AppDestination.settings),
            child: const Text('Open settings'),
          ),
        ),
      );
    } else if (snapshot == null) {
      add(
        const EmptyState(
          icon: Icons.hourglass_empty,
          title: 'No data yet',
          text:
              'The first check of each source has not finished. Devices '
              'appear here when a source answers.',
        ),
      );
    } else {
      add(
        TotalsSection(
          counts: summary.overall,
          down: down,
          withoutBuilding: summary.withoutBuilding,
          now: now,
        ),
      );
    }

    add(
      BaselineLineSection(
        savedBaselines: status.savedBaselineCount,
        checks: status.pingBaselineChecks,
        now: now,
        onOpenNetwork: () => _go(AppDestination.network),
      ),
    );

    if (sources.isNotEmpty) {
      add(
        SourceHealthSection(
          now: now,
          onCheckNow: (id) => unawaited(status.refresh(id)),
          sources: [
            for (final s in sources)
              SourceCardData(
                config: s,
                health: health[s.id] ?? SourceHealth.neverRun(s.id),
                checking: polling.contains(s.id),
              ),
          ],
        ),
      );
    }

    if (hasDeviceSource && snapshot != null) {
      add(
        BuildingImpactSection(
          rows: buildingImpacts(
            devices: status.devices,
            statuses: status.statuses,
            countsByBuilding: status.countsByBuilding,
            buildings: config.buildings,
            priorityOf: schedule == null
                ? null
                : (room) => schedule.priorityFor(room).effectivePriority,
          ),
        ),
      );
      add(
        ReviewQueueSection(
          duplicates: status.dedupeReview.length,
          matches: status.matchReview.length,
          onOpen: () => Provider.of<ShellNavigation?>(
            context,
            listen: false,
          )?.goTo(AppDestination.rooms, section: NavigationSection.review),
        ),
      );
    }

    return ScreenBody(
      title: AppDestination.status.label,
      headingFocusNode: widget.headingFocusNode,
      actions: actions,
      // A few sections, built in full: a lazy list drops controls scrolled
      // out of view, and Shift+Tab could then not return to them (WCAG
      // 2.4.3). The building table has one row per building.
      lazy: false,
      children: children,
    );
  }

  Widget _declareButton(StatusState status, IncidentCommandState incident) {
    if (incident.hasOpenIncident) {
      final state = incident.current!.state;
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          StatusChip.incident(state),
          FilledButton.icon(
            focusNode: _primaryFocus,
            onPressed: () => _go(AppDestination.incident),
            icon: const Icon(Icons.emergency),
            label: const Text('Open incident'),
          ),
        ],
      );
    }
    return FilledButton.icon(
      focusNode: _primaryFocus,
      onPressed: incident.busy
          ? null
          : () => unawaited(_declare(status, incident)),
      icon: const Icon(Icons.emergency_outlined),
      label: const Text('Declare incident'),
    );
  }
}
