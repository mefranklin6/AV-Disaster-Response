import 'dart:math' as math;

import 'package:adr_core/adr_core.dart' hide BuildingImpact;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/schedule_state.dart';
import '../../../state/status_state.dart';
import '../../map/building_impact.dart';
import '../../map/campus_map_view.dart';
import '../../map/tile_settings_dialog.dart';
import '../../shell/destinations.dart';
import '../../theme/motion.dart';
import '../../widgets/announcer.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/heading.dart';
import '../../widgets/map_legend.dart';
import '../../widgets/screen_body.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';
import 'building_list.dart';
import 'map_impact.dart';

/// The Map page: buildings coloured by impact on the campus map, and the
/// same buildings as a list with counts, impact and top priority, most
/// affected first. Selecting a building, on the map or in the list, shows
/// its affected rooms with their priorities and offline devices.
///
/// The list is the text equivalent of the map (WCAG 1.1.1). The map takes
/// arrow keys to move and plus and minus to zoom. Counts follow the status
/// board, so "Pause updates" freezes them too.
///
/// It reads [AppConfigState], [StatusState] and [ScheduleState], and
/// answers [ShellNavigation.goTo] requests that name a building.
class MapScreen extends StatefulWidget {
  /// Creates the page.
  const MapScreen({super.key, this.headingFocusNode});

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// The page title, its level 1 heading.
  static const String title = 'Map';

  /// The narrowest page, at 100% text, that shows the map and the list
  /// side by side.
  static const double sideBySideWidth = 1000;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  String? _selected;
  int _handledSerial = -1;
  bool _wide = false;
  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, FocusNode> _rowFocus = {};
  final ScrollController _panelScroll = ScrollController();

  @override
  void dispose() {
    for (final node in _rowFocus.values) {
      node.dispose();
    }
    _panelScroll.dispose();
    super.dispose();
  }

  GlobalKey _rowKey(String id) =>
      _rowKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'building $id'));

  FocusNode _focusOf(String id) =>
      _rowFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'building $id'));

  void _select(String? id) {
    if (id == _selected) return;
    setState(() => _selected = id);
  }

  /// A building clicked on the map: select it, say so, and bring its row
  /// into view in the side panel.
  void _selectFromMap(String id, List<MapBuildingRow> rows) {
    final row = rows.where((r) => r.id == id).firstOrNull;
    if (row == null) return;
    if (_selected != id) setState(() => _selected = id);
    Announcer.announceNow(context, 'Selected ${row.summary}');
    if (_wide) _reveal(id, focus: false);
  }

  /// Scrolls the building's row into view and, when [focus], moves focus
  /// to it. Side by side, only the building panel scrolls, so the map
  /// stays where it is. On a narrow page the list may not be built yet:
  /// [page] (the page's scroll view) then moves down until it is.
  void _reveal(
    String id, {
    required bool focus,
    ScrollableState? page,
    int attempts = 40,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[id]?.currentContext;
      final box = ctx?.findRenderObject();
      if (ctx == null || box == null) {
        final position = page?.position;
        if (position == null ||
            attempts <= 0 ||
            position.pixels >= position.maxScrollExtent) {
          return;
        }
        position.jumpTo(
          math.min(
            position.pixels + position.viewportDimension * 0.8,
            position.maxScrollExtent,
          ),
        );
        _reveal(id, focus: focus, page: page, attempts: attempts - 1);
        return;
      }
      final duration = Motion.isReduced(context)
          ? Duration.zero
          : const Duration(milliseconds: 200);
      if (_wide && _panelScroll.hasClients) {
        _panelScroll.position.ensureVisible(
          box,
          alignment: 0.05,
          duration: duration,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        );
      } else {
        Scrollable.ensureVisible(ctx, alignment: 0.1, duration: duration);
      }
      if (focus) _rowFocus[id]?.requestFocus();
    });
  }

  void _takeTarget(ShellNavigation? nav) {
    final target = nav?.targetFor(AppDestination.map);
    if (target == null || target.serial == _handledSerial) return;
    _handledSerial = target.serial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      nav!.takeTarget(AppDestination.map);
      final id = target.buildingId;
      if (id == null) return;
      setState(() => _selected = id);
      _reveal(id, focus: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final configState = context.watch<AppConfigState?>();
    final status = context.watch<StatusState?>();
    final schedule = context.watch<ScheduleState?>();
    final nav = context.watch<ShellNavigation?>();
    _takeTarget(nav);

    final config = configState?.config;
    final buildings = config?.buildings ?? const <Building>[];
    final actions = [
      OutlinedButton.icon(
        onPressed: () => showMapTilesDialog(context),
        icon: const Icon(Icons.layers_outlined),
        label: const Text('Map tiles'),
      ),
    ];
    if (buildings.isEmpty) {
      return ScreenBody(
        title: MapScreen.title,
        headingFocusNode: widget.headingFocusNode,
        actions: actions,
        children: const [
          EmptyState(
            icon: Icons.map_outlined,
            title: 'No buildings yet',
            text:
                'Add buildings in the setup wizard: import them from '
                'OpenStreetMap or add them by hand. The map and the building '
                'list show here once there are buildings.',
          ),
        ],
      );
    }

    final hasData = status?.snapshot != null;
    final rows = mapBuildingRows(
      buildings: buildings,
      rooms: config?.rooms ?? const [],
      devices: status?.activeDevices ?? const [],
      stateOf: status?.stateOf ?? (_) => DeviceState.unknown,
      priorityOf: schedule?.priorityFor,
    );
    final selected = rows.where((r) => r.id == _selected).firstOrNull;
    final campus = config?.campus;
    final hasPoints = buildings.any((b) => b.centroid != null);
    final onOpenRooms = nav == null
        ? null
        : (String id) => nav.goTo(AppDestination.rooms, buildingId: id);

    final map = CampusMapView(
      buildings: buildings,
      impact: hasData ? impactById(rows) : const {},
      selectedBuildingId: selected?.id,
      onBuildingTap: (id) => _selectFromMap(id, rows),
      center: hasPoints ? null : campus?.center,
      zoom: hasPoints ? null : campus?.defaultZoom,
      extraMarkers: [
        for (final place in campus?.shopLocations ?? const <NamedPlace>[])
          MapMarkerData(
            id: 'place-${place.id}',
            point: place.point,
            label: place.label,
            icon: Icons.home_repair_service_outlined,
          ),
      ],
    );

    final list = MapBuildingList(
      rows: rows,
      selectedId: selected?.id,
      onSelect: (id) => _select(id),
      onOpenRooms: onOpenRooms,
      rowKeyOf: _rowKey,
      focusNodeOf: _focusOf,
    );

    final legend = MapLegend(
      title: 'Map legend',
      entries: [
        ...impactLegendEntries(),
        if (campus?.shopLocations.isNotEmpty ?? false)
          const LegendEntry(
            icon: Icons.home_repair_service_outlined,
            label: 'AV shop',
            tone: Tone.info,
            description: 'Where technicians start.',
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final wide =
            constraints.maxWidth >=
                MapScreen.sideBySideWidth * math.max(1.0, scale) &&
            constraints.maxHeight >= 560;
        _wide = wide;
        final mapHeight = wide
            ? (constraints.maxHeight - 260).clamp(360.0, 720.0)
            : math.min(420.0, math.max(300.0, constraints.maxHeight - 160));
        final summary = _SummaryText(
          rows: rows,
          hasData: hasData,
          withoutBuilding: hasData
              ? status!.summary.withoutBuilding.offline
              : 0,
        );
        final mapSection = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Heading('Campus map', level: 2),
            const SizedBox(height: 4),
            Text(
              'Choose a building on the map or in the building list to see '
              'its affected rooms.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
            ),
            const SizedBox(height: 8),
            SizedBox(height: mapHeight, child: map),
            if (!wide && selected != null) ...[
              const SizedBox(height: 8),
              _SelectedStrip(
                row: selected,
                onShowRooms: (from) => _reveal(
                  selected.id,
                  focus: true,
                  page: Scrollable.maybeOf(from),
                ),
              ),
            ],
            const SizedBox(height: 16),
            legend,
          ],
        );
        final listHeader = [
          const Heading('Buildings by impact', level: 2),
          const SizedBox(height: 4),
          Text(
            'Most offline devices first. Top priority is the most urgent '
            'class priority among rooms with offline devices.',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
          ),
          const SizedBox(height: 8),
        ];
        if (!wide) {
          // Built in full, so Shift+Tab can return to controls scrolled
          // out of view and the building list rows always exist.
          return ScreenBody(
            title: MapScreen.title,
            headingFocusNode: widget.headingFocusNode,
            actions: actions,
            lazy: false,
            children: [
              summary,
              const SizedBox(height: 16),
              mapSection,
              const SizedBox(height: 24),
              ...listHeader,
              list,
            ],
          );
        }
        return ScreenBody(
          title: MapScreen.title,
          headingFocusNode: widget.headingFocusNode,
          actions: actions,
          maxWidth: 1600,
          // Side by side the page is short: the building list scrolls in
          // its own panel. (Built in full, the page would clip the map's
          // zoom buttons while scrolled, which fails the target size check.)
          children: [
            summary,
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: mapSection),
                const SizedBox(width: 16),
                SizedBox(
                  width: math.min(440, constraints.maxWidth * 0.36),
                  height: mapHeight + 72,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Scrollbar(
                      controller: _panelScroll,
                      child: ListView(
                        controller: _panelScroll,
                        padding: const EdgeInsets.all(12),
                        children: [...listHeader, list],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One or two sentences on how many buildings and devices are affected.
class _SummaryText extends StatelessWidget {
  const _SummaryText({
    required this.rows,
    required this.hasData,
    required this.withoutBuilding,
  });

  final List<MapBuildingRow> rows;
  final bool hasData;
  final int withoutBuilding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String text;
    if (!hasData) {
      text =
          'No device data yet. The map shows ${plural(rows.length, 'building')} '
          'without counts.';
    } else {
      final hit = rows.where((r) => r.impact.offline > 0).length;
      final offline = rows.fold(0, (n, r) => n + r.impact.offline);
      final total = rows.fold(0, (n, r) => n + r.impact.total);
      text = [
        if (hit == 0)
          'No building has devices offline '
              '(${plural(rows.length, 'building')}, '
              '${plural(total, 'tracked device')}).'
        else
          '$hit of ${plural(rows.length, 'building')} '
              '${hit == 1 ? 'has' : 'have'} devices offline. $offline of '
              '${plural(total, 'tracked device')} are offline.',
        if (withoutBuilding > 0)
          '${plural(withoutBuilding, 'offline device')} '
              '${withoutBuilding == 1 ? 'has' : 'have'} no building; see '
              'Rooms & devices.',
      ].join(' ');
    }
    return Text(
      text,
      style: Theme.of(context).textTheme.bodyLarge
          ?.copyWith(color: cs.onSurface),
    );
  }
}

/// Under the map on narrow pages: the selected building in words, with a
/// button that moves to its rooms in the list below.
class _SelectedStrip extends StatelessWidget {
  const _SelectedStrip({required this.row, required this.onShowRooms});

  final MapBuildingRow row;

  /// Called with the strip's context, to find the page's scroll view.
  final ValueChanged<BuildContext> onShowRooms;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.primary, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Selected: ${row.name}. ${row.countText}',
              style: TextStyle(color: cs.onSurface),
            ),
            TextButton.icon(
              onPressed: () => onShowRooms(context),
              icon: const Icon(Icons.arrow_downward),
              label: Text(
                'Show its rooms',
                semanticsLabel: 'Show the rooms of ${row.building.name}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
