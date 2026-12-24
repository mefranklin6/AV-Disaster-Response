import 'package:material_ui/material_ui.dart';

/// The shell's navigation destinations, in rail order.
enum AppDestination {
  /// Source health, offline devices and buildings ranked by impact.
  status('Status', Icons.dashboard_outlined, Icons.dashboard),

  /// Buildings by impact on the campus map.
  map('Map', Icons.map_outlined, Icons.map),

  /// Search, filters, merged identities and the review queue.
  rooms('Rooms & devices', Icons.meeting_room_outlined, Icons.meeting_room),

  /// Subnets, scans and the network baseline.
  network('Network', Icons.lan_outlined, Icons.lan),

  /// The open incident: plan board, run sheets, messages, timeline.
  incident('Incident', Icons.emergency_outlined, Icons.emergency),

  /// Past incidents and after-action reports.
  history('History', Icons.history, Icons.history),

  /// Priority rules, thresholds, polling, accessibility and data.
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const AppDestination(this.label, this.icon, this.selectedIcon);

  /// The visible name, also used in the page title.
  final String label;

  /// The rail icon when not selected.
  final IconData icon;

  /// The rail icon when selected.
  final IconData selectedIcon;
}

/// The application name, used in the window and page titles.
const String appName = 'AV Disaster Response';

/// The title for a page: "Status - AV Disaster Response" (WCAG 2.4.2).
String pageTitle(String page) => '$page - $appName';

/// A request to show something specific on a destination: a room, a
/// building, a device, an incident or a named section of the page.
///
/// Pages read it with [ShellNavigation.targetFor] or
/// [ShellNavigation.takeTarget] and select the item. [serial] grows with
/// every request, so a page can tell a repeated request for the same room
/// from one it has already handled.
@immutable
class NavigationTarget {
  /// Creates a target.
  const NavigationTarget({
    required this.destination,
    required this.serial,
    this.roomId,
    this.buildingId,
    this.deviceId,
    this.incidentId,
    this.section,
  });

  /// The page the request is for.
  final AppDestination destination;

  /// Grows by one with every [ShellNavigation.goTo] call.
  final int serial;

  /// The room to show, or null.
  final String? roomId;

  /// The building to show, or null.
  final String? buildingId;

  /// The device to show, or null.
  final String? deviceId;

  /// The incident to show (History), or null.
  final String? incidentId;

  /// A part of the page to open, such as a tab, or null. Each page names
  /// its own sections; Rooms & devices knows [NavigationSection.review].
  final String? section;

  /// Whether the request names nothing beyond the page.
  bool get isEmpty =>
      roomId == null &&
      buildingId == null &&
      deviceId == null &&
      incidentId == null &&
      section == null;

  @override
  String toString() =>
      'NavigationTarget(${destination.name} #$serial'
      '${roomId == null ? '' : ' room $roomId'}'
      '${buildingId == null ? '' : ' building $buildingId'}'
      '${deviceId == null ? '' : ' device $deviceId'}'
      '${incidentId == null ? '' : ' incident $incidentId'}'
      '${section == null ? '' : ' section $section'})';
}

/// Section names for [NavigationTarget.section].
abstract final class NavigationSection {
  /// The Review queue tab of Rooms & devices.
  static const String review = 'review';
}

/// Which destination the shell shows, and what to show there.
///
/// Every page and dialog can read it with
/// `context.read<ShellNavigation>()`:
/// * [go] shows a page.
/// * [goTo] shows a page and asks it to select a room, building, device or
///   incident, or to open a [NavigationTarget.section]. The page reads the
///   request with [targetFor] (or [takeTarget], which also clears it).
///
/// After a change of page the shell moves keyboard focus to the new page's
/// level 1 heading ([headingFocusNode]), so screen readers announce it and
/// Tab continues from the top of the page (WCAG 2.4.3). A page that
/// selects a requested item may move focus on to it afterwards.
class ShellNavigation extends ChangeNotifier {
  /// Creates the navigation state, starting at [initial].
  ShellNavigation([AppDestination initial = AppDestination.status])
    : _current = initial;

  AppDestination _current;
  NavigationTarget? _target;
  int _serial = 0;
  final Map<AppDestination, FocusNode> _headings = {};
  bool _disposed = false;

  /// The destination shown.
  AppDestination get current => _current;

  /// The latest request with details, or null.
  NavigationTarget? get target => _target;

  /// Shows [destination].
  void go(AppDestination destination) => goTo(destination);

  /// Shows [destination] and, when given, asks it to select [roomId],
  /// [buildingId], [deviceId] or [incidentId], or to open [section]
  /// (see [NavigationSection]).
  void goTo(
    AppDestination destination, {
    String? roomId,
    String? buildingId,
    String? deviceId,
    String? incidentId,
    String? section,
  }) {
    if (_disposed) return;
    final request = NavigationTarget(
      destination: destination,
      serial: ++_serial,
      roomId: roomId,
      buildingId: buildingId,
      deviceId: deviceId,
      incidentId: incidentId,
      section: section,
    );
    if (_current == destination && request.isEmpty) return;
    _current = destination;
    _target = request.isEmpty ? null : request;
    notifyListeners();
  }

  /// The request for [destination] not yet taken, or null.
  NavigationTarget? targetFor(AppDestination destination) {
    final t = _target;
    return t != null && t.destination == destination ? t : null;
  }

  /// Returns the request for [destination] and clears it, so it is handled
  /// once. Does not notify listeners.
  NavigationTarget? takeTarget(AppDestination destination) {
    final t = targetFor(destination);
    if (t != null) _target = null;
    return t;
  }

  /// The focus node for [destination]'s level 1 heading. The shell passes
  /// it to the page (`headingFocusNode`) and focuses it after navigation.
  FocusNode headingFocusNode(AppDestination destination) =>
      _headings.putIfAbsent(
        destination,
        () => FocusNode(debugLabel: '${destination.label} heading'),
      );

  @override
  void dispose() {
    _disposed = true;
    for (final node in _headings.values) {
      node.dispose();
    }
    super.dispose();
  }
}
