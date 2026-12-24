import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/scan_state.dart';
import '../../../state/schedule_state.dart';
import '../../../state/status_state.dart';
import '../../shell/destinations.dart';
import '../../theme/motion.dart';
import '../../widgets/announcer.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/heading.dart';
import '../../widgets/master_detail.dart';
import '../../widgets/screen_body.dart';
import '../../widgets/time_text.dart';
import 'devices_tab.dart';
import 'review_actions.dart';
import 'review_tab.dart';
import 'rooms_model.dart';
import 'rooms_tab.dart';

/// The Rooms & devices page: rooms with their priority and device states,
/// every device with the source records merged into it, and the review
/// queue for matching and duplicate questions.
///
/// It reads [StatusState], [ScheduleState], [AppConfigState] and, for MAC
/// vendors, [ScanState]. Without them (a shell with no app data) it shows
/// an empty state.
class RoomsScreen extends StatelessWidget {
  /// Creates the page.
  const RoomsScreen({super.key, this.headingFocusNode, this.reviewActions});

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// How review items are resolved; defaults to [StateReviewActions].
  final ReviewActions? reviewActions;

  /// The page title, its level 1 heading.
  static const String title = 'Rooms & devices';

  @override
  Widget build(BuildContext context) {
    final status = context.watch<StatusState?>();
    final schedule = context.watch<ScheduleState?>();
    final config = context.watch<AppConfigState?>();
    final scan = context.watch<ScanState?>();
    if (status == null || schedule == null || config == null) {
      return ScreenBody(
        title: title,
        headingFocusNode: headingFocusNode,
        children: const [
          EmptyState(
            icon: Icons.meeting_room_outlined,
            title: 'No room or device data',
            text: 'Room and device data is not available in this window.',
          ),
        ],
      );
    }
    final index = RoomsIndex(
      config: config.config,
      status: status,
      schedule: schedule,
      oui: scan?.oui,
    );
    return RoomsView(
      index: index,
      config: config,
      actions:
          reviewActions ?? StateReviewActions(status: status, config: config),
      headingFocusNode: headingFocusNode,
    );
  }
}

/// The page body once the data is there.
class RoomsView extends StatefulWidget {
  /// Creates the body.
  const RoomsView({
    super.key,
    required this.index,
    required this.config,
    required this.actions,
    this.headingFocusNode,
  });

  /// The data.
  final RoomsIndex index;

  /// Saves room edits.
  final AppConfigState config;

  /// Resolves review items.
  final ReviewActions actions;

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  @override
  State<RoomsView> createState() => _RoomsViewState();
}

class _RoomsViewState extends State<RoomsView> with TickerProviderStateMixin {
  /// The index of the Review queue tab.
  static const int _reviewTab = 2;

  TabController? _tabs;
  bool? _reduced;

  RoomFilter _roomFilter = const RoomFilter();
  DeviceFilter _deviceFilter = const DeviceFilter();
  ReviewFilter _reviewFilter = const ReviewFilter();
  Set<String> _selection = {};
  String? _roomId;
  String? _deviceId;

  final _roomSearch = TextEditingController();
  final _deviceSearch = TextEditingController();
  final _reviewSearch = TextEditingController();
  final Map<String, FocusNode> _roomFocus = {};
  final Map<String, FocusNode> _deviceFocus = {};
  final ReviewRun _reviewRun = ReviewRun();
  Timer? _searchTimer;
  int? _handledSerial;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = Motion.of(context).reduced;
    if (_reduced == reduced && _tabs != null) return;
    _reduced = reduced;
    final old = _tabs;
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: old?.index ?? 0,
      animationDuration: Motion.of(context).short,
    )..addListener(_onTab);
    old?.removeListener(_onTab);
    old?.dispose();
  }

  void _onTab() {
    final tabs = _tabs;
    if (tabs != null && !tabs.indexIsChanging) setState(() {});
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _reviewRun.dispose();
    _tabs?.removeListener(_onTab);
    _tabs?.dispose();
    _roomSearch.dispose();
    _deviceSearch.dispose();
    _reviewSearch.dispose();
    for (final n in [..._roomFocus.values, ..._deviceFocus.values]) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _roomNode(String id) =>
      _roomFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'room $id'));

  FocusNode _deviceNode(String id) =>
      _deviceFocus.putIfAbsent(id, () => FocusNode(debugLabel: 'device $id'));

  void _openRoom(String id) {
    setState(() => _roomId = id);
    Announcer.announceNow(
      context,
      'Showing ${widget.index.roomLabel(id)} details',
    );
  }

  void _closeRoom() {
    final id = _roomId;
    setState(() => _roomId = null);
    _refocus(id == null ? null : _roomFocus[id]);
  }

  void _openDevice(String id) {
    setState(() => _deviceId = id);
    final name = widget.index.status.deviceById(id)?.displayName ?? 'device';
    Announcer.announceNow(context, 'Showing $name details');
  }

  void _closeDevice() {
    final id = _deviceId;
    setState(() => _deviceId = null);
    _refocus(id == null ? null : _deviceFocus[id]);
  }

  /// Moves focus to [node] after this frame and scrolls it into view: in
  /// the single-pane layout the list was rebuilt while the detail showed,
  /// and requestFocus alone does not scroll (WCAG 2.4.11).
  void _refocus(FocusNode? node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = node?.context;
      if (!mounted || node == null || target == null) return;
      node.requestFocus();
      Scrollable.ensureVisible(target, alignment: 0.5);
    });
  }

  /// Speaks how many items a search leaves, once typing pauses, so a
  /// screen reader user hears the result without a word per keystroke
  /// (WCAG 4.1.3). The count is the commander's own action, not live data.
  void _announceSearch(String Function() message) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) Announcer.announceNow(context, message());
    });
  }

  void _setRoomFilter(RoomFilter f) {
    final old = _roomFilter;
    // Only typing: the drop-downs and Clear filters announce at once.
    final searched =
        f.query != old.query &&
        f.buildingId == old.buildingId &&
        f.state == old.state &&
        f.priority == old.priority;
    setState(() => _roomFilter = f);
    if (!searched) return;
    _announceSearch(() {
      final index = widget.index;
      final n = index
          .roomRows()
          .where((r) => _roomFilter.accepts(r, index))
          .length;
      return '${plural(n, 'room')} shown';
    });
  }

  void _setDeviceFilter(DeviceFilter f) {
    final old = _deviceFilter;
    final searched =
        f.query != old.query &&
        f.state == old.state &&
        f.sourceId == old.sourceId &&
        f.buildingId == old.buildingId &&
        f.unassignedOnly == old.unassignedOnly &&
        f.showRetired == old.showRetired;
    setState(() => _deviceFilter = f);
    if (!searched) return;
    _announceSearch(() {
      final index = widget.index;
      final n = index.status.devices
          .where((d) => _deviceFilter.accepts(d, index))
          .length;
      return '${plural(n, 'device')} shown';
    });
  }

  void _setReviewFilter(ReviewFilter f) {
    final searched =
        f.query != _reviewFilter.query && f.kind == _reviewFilter.kind;
    setState(() => _reviewFilter = f);
    if (!searched) return;
    _announceSearch(() {
      final index = widget.index;
      final n = reviewEntries(index.status)
          .where((e) => _reviewFilter.accepts(e, index))
          .length;
      return '${plural(n, 'item')} shown';
    });
  }

  void _showDevice(String id, {bool focus = true}) {
    setState(() {
      _deviceId = id;
      _deviceFilter = const DeviceFilter();
      _deviceSearch.clear();
    });
    _tabs?.animateTo(1);
    if (focus) _refocus(_deviceNode(id));
  }

  void _showRoom(String id, {bool focus = true}) {
    setState(() {
      _roomId = id;
      _roomFilter = const RoomFilter();
      _roomSearch.clear();
    });
    _tabs?.animateTo(0);
    if (focus) _refocus(_roomNode(id));
  }

  /// Handles a request from another page ([ShellNavigation.goTo]) to show
  /// a device, a room, a building's rooms or the whole review queue
  /// ([NavigationSection.review], with its filters cleared). Focus stays on
  /// the page heading, where the shell puts it; the request is announced.
  void _takeTarget(ShellNavigation? nav) {
    final target = nav?.targetFor(AppDestination.rooms);
    if (target == null || target.serial == _handledSerial) return;
    _handledSerial = target.serial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      nav!.takeTarget(AppDestination.rooms);
      final index = widget.index;
      final device = target.deviceId;
      final room = target.roomId;
      final building = target.buildingId;
      if (target.section == NavigationSection.review) {
        // The whole queue, so what is shown matches the count announced
        // (and the count on the Status board).
        setState(() {
          _reviewFilter = const ReviewFilter();
          _reviewSearch.clear();
        });
        _tabs?.animateTo(_reviewTab);
        Announcer.announceNow(
          context,
          'Showing the review queue, '
          '${plural(index.status.reviewCount, 'item')}',
        );
      } else if (device != null && index.status.deviceById(device) != null) {
        _showDevice(device, focus: false);
        _openDevice(device);
      } else if (room != null && index.rooms.containsKey(room)) {
        _showRoom(room, focus: false);
        _openRoom(room);
      } else if (building != null && index.buildings.containsKey(building)) {
        setState(() {
          _roomId = null;
          _roomFilter = RoomFilter(buildingId: building);
          _roomSearch.clear();
        });
        _tabs?.animateTo(0);
        final count = index.config.rooms
            .where((r) => r.buildingId == building)
            .length;
        Announcer.announceNow(
          context,
          'Showing ${plural(count, 'room')} in '
          '${index.buildings[building]!.name}',
        );
      }
    });
  }

  Future<void> _editRoom(String roomId) async {
    final room = widget.index.rooms[roomId];
    if (room == null) return;
    await showEditRoomDialog(
      context,
      room: room,
      title: 'Edit ${widget.index.roomLabel(roomId)}',
      onSave: (updated) => widget.config.edit(
        (c) => c.copyWith(
          rooms: [for (final r in c.rooms) r.id == updated.id ? updated : r],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _takeTarget(context.watch<ShellNavigation?>());
    final index = widget.index;
    final tabs = _tabs!;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final reviewCount = index.status.reviewCount;
    final tracked = index.status.activeDevices.length;
    final tabHeight = 24 * scale + 24;
    // Focus moves through the page in groups: the heading and tabs, then
    // the list, then the detail. Without the groups, rows scrolled under
    // the tabs would be visited between the tabs (WCAG 2.4.3).
    return FocusTraversalGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusTraversalGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
                  child: Heading(
                    RoomsScreen.title,
                    focusNode: widget.headingFocusNode,
                  ),
                ),
                TabBar(
                  controller: tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(
                      height: tabHeight,
                      text: 'Rooms (${index.config.rooms.length})',
                    ),
                    Tab(height: tabHeight, text: 'Devices ($tracked)'),
                    Tab(height: tabHeight, text: 'Review queue ($reviewCount)'),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: FocusTraversalGroup(child: _body(tabs.index))),
        ],
      ),
    );
  }

  Widget _body(int tab) {
    final index = widget.index;
    switch (tab) {
      case 0:
        final roomId = _roomId;
        return MasterDetail(
          key: const ValueKey('rooms'),
          masterWidth: 0.55,
          backLabel: 'Back to rooms',
          onCloseDetail: _closeRoom,
          emptyDetail: const EmptyState(
            icon: Icons.meeting_room_outlined,
            text: 'Open a room to see its devices, priority and schedule.',
          ),
          master: _Section(
            title: 'Rooms',
            child: RoomsMaster(
              index: index,
              filter: _roomFilter,
              searchController: _roomSearch,
              onFilterChanged: _setRoomFilter,
              onOpen: _openRoom,
              focusNodeFor: _roomNode,
              selectedRoomId: roomId,
            ),
          ),
          detail: roomId == null
              ? null
              : FocusTraversalGroup(
                  child: RoomDetail(
                    key: ValueKey('room $roomId'),
                    index: index,
                    roomId: roomId,
                    onEdit: () => _editRoom(roomId),
                    onShowDevice: _showDevice,
                  ),
                ),
        );
      case 1:
        final deviceId = _deviceId;
        return MasterDetail(
          key: const ValueKey('devices'),
          masterWidth: 0.55,
          backLabel: 'Back to devices',
          onCloseDetail: _closeDevice,
          emptyDetail: const EmptyState(
            icon: Icons.devices_other,
            text:
                'Open a device to see the source records merged into it and '
                'to set its room.',
          ),
          master: _Section(
            title: 'Devices',
            child: DevicesMaster(
              index: index,
              filter: _deviceFilter,
              searchController: _deviceSearch,
              onFilterChanged: _setDeviceFilter,
              onOpen: _openDevice,
              focusNodeFor: _deviceNode,
              selectedDeviceId: deviceId,
            ),
          ),
          detail: deviceId == null
              ? null
              : FocusTraversalGroup(
                  child: DeviceDetail(
                    key: ValueKey('device $deviceId'),
                    index: index,
                    deviceId: deviceId,
                    onShowRoom: _showRoom,
                  ),
                ),
        );
      default:
        return _Section(
          key: const ValueKey('review'),
          title: 'Review queue',
          child: ReviewQueue(
            index: index,
            actions: widget.actions,
            filter: _reviewFilter,
            searchController: _reviewSearch,
            onFilterChanged: _setReviewFilter,
            selection: _selection,
            // A bulk action can end after the page has closed.
            onSelectionChanged: (s) {
              if (mounted) setState(() => _selection = s);
            },
            run: _reviewRun,
            onAnnounce: (text) {
              if (mounted) Announcer.announceNow(context, text);
            },
          ),
        );
    }
  }
}

/// A tab's pane with its level 2 heading above the scrolling content.
class _Section extends StatelessWidget {
  const _Section({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Heading(title, level: 2),
        ),
        Expanded(child: FocusTraversalGroup(child: child)),
      ],
    );
  }
}
