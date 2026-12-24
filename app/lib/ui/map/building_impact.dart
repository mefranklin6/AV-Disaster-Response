import 'package:adr_core/adr_core.dart';
import 'package:flutter_map/flutter_map.dart' show StrokePattern;
import 'package:material_ui/material_ui.dart';

import '../widgets/map_legend.dart';
import '../widgets/status_chip.dart';
import '../widgets/time_text.dart';

/// How badly a building is hit: counts from the status board and the most
/// urgent priority among its affected rooms.
@immutable
class BuildingImpact {
  /// Creates an impact. [offline] is at most [total].
  const BuildingImpact({
    required this.offline,
    required this.total,
    this.topPriority,
  });

  /// Devices offline in the building.
  final int offline;

  /// Devices tracked in the building (retired devices left out).
  final int total;

  /// The most urgent priority among rooms with devices offline, or null
  /// when no room is affected or there is no schedule.
  final Priority? topPriority;

  /// The level the map and the list show.
  ImpactLevel get level {
    if (total <= 0) return ImpactLevel.noDevices;
    if (offline <= 0) return ImpactLevel.none;
    if (offline >= total) return ImpactLevel.all;
    return ImpactLevel.some;
  }

  /// "12 of 14 devices offline", "No devices offline" or "No devices
  /// tracked".
  String get countText => switch (level) {
    ImpactLevel.noDevices => 'No devices tracked',
    ImpactLevel.none => 'None of ${plural(total, 'device')} offline',
    _ => '$offline of ${plural(total, 'device')} offline',
  };

  /// The marker's short count: "12 offline".
  String get shortText => switch (level) {
    ImpactLevel.noDevices => 'No devices',
    _ => '$offline offline',
  };

  @override
  bool operator ==(Object other) =>
      other is BuildingImpact &&
      other.offline == offline &&
      other.total == total &&
      other.topPriority == topPriority;

  @override
  int get hashCode => Object.hash(offline, total, topPriority);

  @override
  String toString() => 'BuildingImpact($offline/$total, $topPriority)';
}

/// The impact levels, most severe first.
enum ImpactLevel {
  /// Every device in the building is offline.
  all,

  /// Some devices are offline.
  some,

  /// Devices are tracked and none is offline.
  none,

  /// No devices are tracked in the building.
  noDevices,
}

/// The word, icon and tone for an [ImpactLevel]. Shared by the map markers,
/// the legend and the building list.
StatusSpec impactSpec(ImpactLevel level) => switch (level) {
  ImpactLevel.all => const StatusSpec(
    'All offline',
    Icons.cancel_outlined,
    Tone.alert,
  ),
  ImpactLevel.some => const StatusSpec(
    'Some offline',
    Icons.remove_circle_outline,
    Tone.attention,
  ),
  ImpactLevel.none => const StatusSpec(
    'None offline',
    Icons.check_circle_outline,
    Tone.good,
  ),
  ImpactLevel.noDevices => const StatusSpec(
    'No devices',
    Icons.help_outline,
    Tone.neutral,
  ),
};

/// The spec for a building with no impact data (such as in the setup
/// wizard): a neutral outline with the building's name.
const StatusSpec plainBuildingSpec = StatusSpec(
  'Building',
  Icons.apartment,
  Tone.neutral,
);

// ignore: prefer_const_constructors (asserts read the list's length)
final StrokePattern _dashed = StrokePattern.dashed(segments: const [10, 6]);

/// The outline pattern for [level], so the map does not rely on colour
/// alone: solid for all offline, dashed for some, dotted for none.
StrokePattern impactPattern(ImpactLevel? level) => switch (level) {
  ImpactLevel.all => const StrokePattern.solid(),
  ImpactLevel.some => _dashed,
  ImpactLevel.none => const StrokePattern.dotted(spacingFactor: 2),
  ImpactLevel.noDevices || null => const StrokePattern.solid(),
};

/// In words, the outline pattern for [level].
String impactPatternText(ImpactLevel level) => switch (level) {
  ImpactLevel.all => 'Solid outline.',
  ImpactLevel.some => 'Dashed outline.',
  ImpactLevel.none => 'Dotted outline.',
  ImpactLevel.noDevices => 'Thin grey outline.',
};

/// The legend for building impact, in the order a commander scans it.
List<LegendEntry> impactLegendEntries() => [
  for (final level in ImpactLevel.values)
    LegendEntry.spec(
      impactSpec(level),
      description: '${_legendText(level)} ${impactPatternText(level)}',
    ),
];

String _legendText(ImpactLevel level) => switch (level) {
  ImpactLevel.all => 'Every tracked device in the building is offline.',
  ImpactLevel.some => 'Some devices in the building are offline.',
  ImpactLevel.none => 'No tracked device in the building is offline.',
  ImpactLevel.noDevices => 'No devices are tracked in the building.',
};

/// An extra point on the map, such as the AV shop or a technician.
@immutable
class MapMarkerData {
  /// Creates a marker.
  const MapMarkerData({
    required this.id,
    required this.point,
    required this.label,
    required this.icon,
  });

  /// Stable identifier.
  final String id;

  /// Where the marker sits.
  final GeoPoint point;

  /// The visible and spoken label, such as "AV shop".
  final String label;

  /// The marker icon.
  final IconData icon;

  @override
  bool operator ==(Object other) =>
      other is MapMarkerData &&
      other.id == id &&
      other.point == point &&
      other.label == label &&
      other.icon == icon;

  @override
  int get hashCode => Object.hash(id, point, label, icon);
}

/// The short name shown on the map: the acronym, else the name.
String buildingShortName(Building b) {
  final acronym = b.acronym?.trim();
  return acronym == null || acronym.isEmpty ? b.name : acronym;
}

/// "Science Hall (SCI)", or just the name when there is no acronym.
String buildingDisplayName(Building b) {
  final acronym = b.acronym?.trim();
  return acronym == null || acronym.isEmpty || acronym == b.name
      ? b.name
      : '${b.name} ($acronym)';
}
