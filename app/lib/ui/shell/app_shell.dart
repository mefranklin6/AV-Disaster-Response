// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/change_feed.dart';
import '../../state/app_services.dart';
import '../../state/incident_command_state.dart';
import '../../state/status_state.dart';
import '../screens/history/history_screen.dart';
import '../screens/incident/incident_screen.dart';
import '../screens/map/map_screen.dart';
import '../screens/network/network_screen.dart';
import '../screens/rooms/rooms_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/status/status_screen.dart';
import '../startup/startup_controller.dart';
import '../widgets/announcer.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/status_chip.dart';
import 'destinations.dart';
import 'shell_models.dart';
import 'shut_down_panel.dart';
import 'status_bar.dart';
import 'window_caption.dart';

/// Builds the page for one destination. The page's level 1 heading
/// should use `context.read<ShellNavigation>().headingFocusNode(...)`, so
/// the shell can move focus to it after navigation.
typedef DestinationBuilder = Widget Function(BuildContext context);

/// The page for [destination], with [headingFocusNode] on its level 1
/// heading.
Widget defaultPage(
  AppDestination destination, {
  FocusNode? headingFocusNode,
}) => switch (destination) {
  AppDestination.status => StatusScreen(headingFocusNode: headingFocusNode),
  AppDestination.map => MapScreen(headingFocusNode: headingFocusNode),
  AppDestination.rooms => RoomsScreen(headingFocusNode: headingFocusNode),
  AppDestination.network => NetworkScreen(headingFocusNode: headingFocusNode),
  AppDestination.incident => IncidentScreen(headingFocusNode: headingFocusNode),
  AppDestination.history => HistoryScreen(headingFocusNode: headingFocusNode),
  AppDestination.settings => SettingsScreen(headingFocusNode: headingFocusNode),
};

/// The status bar's summary of [incident], or null when it is not open.
///
/// "Since" is when the incident entered its current state. Rooms affected
/// are the rooms with work recorded plus the rooms of the incident's
/// affected [devices].
OpenIncidentSummary? incidentSummaryOf(
  Incident? incident, {
  Iterable<Device> devices = const [],
}) {
  if (incident == null || !incident.isOpen) return null;
  var since = incident.openedAt;
  for (final entry in incident.timeline) {
    if (entry.kind == TimelineKind.stateChange && entry.at.isAfter(since)) {
      since = entry.at;
    }
  }
  final rooms = <String>{...incident.roomWork.keys};
  for (final device in devices) {
    final room = device.roomId;
    if (room != null && incident.affectedDeviceIds.contains(device.id)) {
      rooms.add(room);
    }
  }
  return OpenIncidentSummary(
    state: incident.state,
    since: since,
    roomsAffected: rooms.length,
  );
}

/// The text of the demo mode banner.
const String demoBannerText = 'Demo mode - fake campus data from this PC';

/// The desktop layout: a navigation rail with labels always visible, the
/// status bar on top of every page, and the selected page.
///
/// It performs the following:
/// 1. Shows the status bar from [status]: freshness, pause and resume
///    (WCAG 2.2.2), and the open incident. The incident banner follows
///    `IncidentCommandState` when one is provided, so it stays current
///    while the board is paused; otherwise it reads [status].
/// 2. In [demoMode], shows a banner on every page saying the data is fake.
/// 3. Keeps the nearest [AnnouncerHost] and the status bar's live regions
///    silent while updates are paused.
/// 4. Announces batched live changes, such as "3 devices went offline.",
///    on every page: it follows [StatusState.changeSummaries] (from
///    [status] when it is a [StatusState], otherwise from the provider)
///    and hands each summary to the [Announcer] (WCAG 4.1.3). Pages do not
///    announce these themselves, so nothing is spoken twice. Changes of
///    freshness ("Updates: Reconnecting…") and of the incident banner
///    ("Incident opened: active.") go to the [Announcer] too: the status
///    bar marks them as live regions, but Flutter's Windows bridge does
///    not pass live regions on to screen readers.
/// 5. Names the page: "*Page* - AV Disaster Response" in the page title
///    and the Windows caption (WCAG 2.4.2), through [PageTitle].
/// 6. After a change of page, moves keyboard focus to the new page's
///    level 1 heading (WCAG 2.4.3), from
///    [ShellNavigation.headingFocusNode].
/// 7. Once the services shut down after "Delete all local data"
///    ([AppServices.shutDown]) and the app has not started again, covers
///    the window with a [ShutDownPanel] offering Restart and Quit. The
///    pages stay mounted underneath, hidden from focus and screen readers.
///
/// Focus order follows reading order: the rail, the status bar, the demo
/// banner, then the page. The rail and the rest are separate focus
/// traversal groups, so Tab finishes the rail before it enters the page
/// and Shift+Tab retraces Tab exactly. Pages stay mounted once visited, so
/// their scroll position and input survive switching back and forth;
/// hidden pages are excluded from focus and from the accessibility tree.
class AppShell extends StatefulWidget {
  /// Creates the shell.
  const AppShell({
    super.key,
    required this.status,
    this.navigation,
    this.pages = const {},
    this.onOpenIncident,
    this.demoMode = false,
    this.onLeaveDemo,
  });

  /// Freshness, pause and the open incident.
  final ShellStatusModel status;

  /// The navigation state. The shell creates its own when null.
  final ShellNavigation? navigation;

  /// Pages that replace the defaults, by destination.
  final Map<AppDestination, DestinationBuilder> pages;

  /// Called by "Open incident". By default it shows the Incident page.
  final VoidCallback? onOpenIncident;

  /// Whether the app runs on the fake campus of the mock servers.
  final bool demoMode;

  /// Called by "Leave demo mode" in the demo banner; no button when null.
  final VoidCallback? onLeaveDemo;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final ShellNavigation _navigation =
      widget.navigation ?? ShellNavigation();
  final Set<AppDestination> _visited = {};
  // Set in initState: a lazy initialiser would first run inside
  // _onNavigation, after the change, and hide it.
  late AppDestination _shown;
  Announcer? _announcer;
  // What the status bar last showed, for announcing changes; null before
  // the first build.
  FreshnessState? _spokenFreshness;
  IncidentState? _spokenIncident;
  bool _incidentSeen = false;
  StatusState? _changesOf;
  StreamSubscription<ChangeSummary>? _changes;

  @override
  void initState() {
    super.initState();
    _shown = _navigation.current;
    widget.status.addListener(_syncAnnouncer);
    _navigation.addListener(_onNavigation);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _announcer = Announcer.maybeOf(context);
    _syncAnnouncer();
    _followChanges();
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) {
      oldWidget.status.removeListener(_syncAnnouncer);
      widget.status.addListener(_syncAnnouncer);
      _syncAnnouncer();
      _followChanges();
    }
  }

  /// Subscribes to the live change summaries of the board's state.
  void _followChanges() {
    final status = switch (widget.status) {
      final StatusState s => s,
      _ => Provider.of<StatusState?>(context, listen: false),
    };
    if (identical(status, _changesOf)) return;
    unawaited(_changes?.cancel());
    _changesOf = status;
    _changes = status?.changeSummaries.listen(_onChanges);
  }

  /// Queues one batched summary for screen readers. The announcer drops
  /// it while updates are paused or announcements are off.
  void _onChanges(ChangeSummary summary) {
    if (!mounted || summary.isEmpty) return;
    if (_changesOf?.paused ?? false) return;
    final text = summary.text;
    if (text.isNotEmpty) _announcer?.announce(text);
  }

  /// Keeps batched announcements silent while updates are paused.
  void _syncAnnouncer() {
    final announcer = _announcer;
    if (announcer == null) return;
    final paused = widget.status.paused;
    if (announcer.paused != paused) announcer.paused = paused;
  }

  /// Queues an announcement when the freshness or the open incident's state
  /// differs from what was last shown. Nothing is said for the first
  /// state, or for pausing, which the commander just did. The announcer
  /// drops it while updates are paused.
  void _noteStatusBar(FreshnessState freshness, IncidentState? incident) {
    final messages = <String>[];
    final lastFreshness = _spokenFreshness;
    if (lastFreshness != null &&
        freshness != lastFreshness &&
        freshness != FreshnessState.paused &&
        lastFreshness != FreshnessState.paused) {
      messages.add('Updates: ${freshnessSpec(freshness).label}');
    }
    if (freshness != FreshnessState.paused ||
        lastFreshness == null ||
        lastFreshness == FreshnessState.paused) {
      _spokenFreshness = freshness;
    }
    if (_incidentSeen && incident != _spokenIncident) {
      final label = incident == null
          ? null
          : incidentStateSpec(incident).label.toLowerCase();
      messages.add(switch ((_spokenIncident, label)) {
        (_, null) => 'Incident closed.',
        (null, final l?) => 'Incident opened: $l.',
        (_, final l?) => 'Incident is now $l.',
      });
    }
    _spokenIncident = incident;
    _incidentSeen = true;
    if (messages.isEmpty) return;
    final announcer = _announcer;
    if (announcer == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final m in messages) {
        announcer.announce(m);
      }
    });
  }

  /// Moves focus to the new page's heading once it is built and visible.
  void _onNavigation() {
    final current = _navigation.current;
    if (current == _shown) return;
    _shown = current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _navigation.current != current) return;
      final node = _navigation.headingFocusNode(current);
      if (node.context != null) node.requestFocus();
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    widget.status.removeListener(_syncAnnouncer);
    _navigation.removeListener(_onNavigation);
    if (widget.navigation == null) _navigation.dispose();
    super.dispose();
  }

  Widget _page(BuildContext context, AppDestination d) =>
      widget.pages[d]?.call(context) ??
      defaultPage(d, headingFocusNode: _navigation.headingFocusNode(d));

  @override
  Widget build(BuildContext context) {
    final shell = _shell(context);
    final services = context.read<AppServices?>();
    if (services == null) return shell;
    return ValueListenableBuilder<bool>(
      valueListenable: services.shutDown,
      child: shell,
      builder: (context, down, shell) {
        // Always a stack, so the pages keep their state (such as the
        // settings page finishing its report) when the panel appears.
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: down,
              child: ExcludeSemantics(excluding: down, child: shell!),
            ),
            if (down)
              PageTitle(
                page: 'Restart needed',
                child: ShutDownPanel(
                  onRestart: switch (context.read<StartupController?>()) {
                    final startup? => startup.restart,
                    null => null,
                  },
                  onQuit: services.desktop.quit,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _shell(BuildContext context) {
    final incidents = context.watch<IncidentCommandState?>();
    return ChangeNotifierProvider<ShellNavigation>.value(
      value: _navigation,
      child: ListenableBuilder(
        listenable: Listenable.merge([_navigation, widget.status]),
        builder: (context, _) {
          final current = _navigation.current;
          _visited.add(current);
          final status = widget.status;
          final cs = Theme.of(context).colorScheme;
          final incident = incidents == null
              ? status.openIncident
              : incidentSummaryOf(
                  incidents.current,
                  devices: status is StatusState
                      ? status.devices
                      : const <Device>[],
                );
          _noteStatusBar(
            status.paused ? FreshnessState.paused : status.freshness,
            incident?.state,
          );
          return PageTitle(
            page: current.label,
            child: Scaffold(
              body: SafeArea(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Two traversal groups, so Tab finishes the rail
                    // before the page, whatever the vertical positions.
                    FocusTraversalGroup(
                      child: _Rail(
                        selected: current,
                        onSelected: _navigation.go,
                      ),
                    ),
                    VerticalDivider(width: 1, color: cs.outlineVariant),
                    Expanded(
                      child: FocusTraversalGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            StatusBar(
                              freshness: status.freshness,
                              lastUpdated: status.lastUpdated,
                              paused: status.paused,
                              onPause: status.pause,
                              onResume: status.resume,
                              incident: incident,
                              // Silent while paused: nothing on screen
                              // speaks up until the commander resumes.
                              liveRegions:
                                  Announcer.liveUpdatesOf(context) &&
                                  !status.paused,
                              onOpenIncident:
                                  widget.onOpenIncident ??
                                  () => _navigation.go(AppDestination.incident),
                            ),
                            if (widget.demoMode)
                              DemoBanner(onLeave: widget.onLeaveDemo),
                            Expanded(
                              child: IndexedStack(
                                index: current.index,
                                sizing: StackFit.expand,
                                children: [
                                  for (final d in AppDestination.values)
                                    _visited.contains(d)
                                        ? ExcludeFocus(
                                            excluding: d != current,
                                            child: KeyedSubtree(
                                              key: ValueKey(d),
                                              child: _page(context, d),
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The banner shown on every page in demo mode: an icon and
/// [demoBannerText], with "Leave demo mode" when [onLeave] is set. The
/// button asks for confirmation first.
class DemoBanner extends StatelessWidget {
  /// Creates the banner.
  const DemoBanner({super.key, this.onLeave});

  /// Called by "Leave demo mode" once confirmed; no button when null.
  final VoidCallback? onLeave;

  Future<void> _confirmLeave(BuildContext context, VoidCallback leave) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Leave demo mode?',
      message:
          'The fake campus and anything done in demo mode are not kept. The '
          'app opens the data saved on this computer.',
      confirmLabel: 'Leave demo mode',
    );
    if (ok) leave();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, Tone.info);
    final leave = onLeave;
    return Container(
      key: const ValueKey('demo-banner'),
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: toneBorder(cs, Tone.info))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            container: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.science_outlined, color: fg),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    demoBannerText,
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          if (leave != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: fg,
                side: BorderSide(color: fg),
              ),
              onPressed: () => _confirmLeave(context, leave),
              child: const Text('Leave demo mode'),
            ),
        ],
      ),
    );
  }
}

/// The navigation rail. It scrolls when the window is short or the text is
/// large, so no destination is ever cut off.
class _Rail extends StatelessWidget {
  const _Rail({required this.selected, required this.onSelected});

  final AppDestination selected;
  final ValueChanged<AppDestination> onSelected;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Main navigation',
      child: NavigationRail(
        selectedIndex: selected.index,
        onDestinationSelected: (i) => onSelected(AppDestination.values[i]),
        labelType: NavigationRailLabelType.all,
        scrollable: true,
        minWidth: 88,
        destinations: [
          for (final d in AppDestination.values)
            NavigationRailDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selectedIcon),
              // Long labels wrap instead of widening the rail, so the page
              // keeps most of a narrow window at 200% text.
              label: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 112 * scale),
                child: Text(d.label, textAlign: TextAlign.center),
              ),
            ),
        ],
      ),
    );
  }
}
