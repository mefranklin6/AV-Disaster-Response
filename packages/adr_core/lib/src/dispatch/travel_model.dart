import '../model/campus.dart';
import '../model/geo.dart';
import '../model/settings/travel_settings.dart';

/// Walking times between campus buildings and points, in minutes.
///
/// It works offline and performs the following:
/// 1. Between two buildings, a [TravelSettings.pairOverrides] entry wins.
/// 2. Otherwise it takes the straight-line (haversine) distance between the
///    buildings' travel points (entrance, else footprint centre), times
///    [TravelSettings.detourFactor], divided by
///    [TravelSettings.walkingSpeedMps].
/// 3. The same building is zero minutes apart.
/// 4. Inside a building, consecutive rooms are
///    [TravelSettings.perRoomMinutes] apart.
///
/// A building with no entrance or outline has no location; walks to or from
/// it take [unknownLocationMinutes]. The same fallback covers a walk that
/// cannot be measured, such as from an invalid point or with a walking speed
/// of zero, so every result is a finite number of minutes, zero or more.
/// Negative or non-finite pair overrides are ignored.
final class TravelModel {
  /// Creates a model over [buildings] with [settings].
  TravelModel(
    this.settings,
    Iterable<Building> buildings, {
    double unknownLocationMinutes = 10,
  }) : unknownLocationMinutes = _finiteOr(unknownLocationMinutes, 10),
       _points = {
         for (final building in buildings)
           if (building.travelPoint case final point? when point.isValid)
             building.id: point,
       };

  /// The walking-time settings.
  final TravelSettings settings;

  /// Minutes assumed for a walk to or from a building whose location is not
  /// set.
  final double unknownLocationMinutes;

  final Map<String, GeoPoint> _points;
  final Map<(String, String), double> _cache = {};

  /// The point walks to [buildingId] are measured to, or `null` when the
  /// building has no location.
  GeoPoint? pointOf(String buildingId) => _points[buildingId];

  /// Whether [buildingId] has a location the model can measure from.
  bool hasLocation(String buildingId) => _points.containsKey(buildingId);

  /// Walking minutes between two points, or [unknownLocationMinutes] when
  /// either point is invalid or the settings give no finite time.
  double minutesBetweenPoints(GeoPoint from, GeoPoint to) {
    if (!from.isValid || !to.isValid) return unknownLocationMinutes;
    return _finiteOr(
      settings.walkingMinutes(from.distanceTo(to)),
      unknownLocationMinutes,
    );
  }

  static double _finiteOr(double value, double fallback) =>
      value.isFinite && value >= 0 ? value : fallback;

  double? _override(String from, String to) {
    final minutes = settings.overrideMinutes(from, to);
    return minutes != null && minutes.isFinite && minutes >= 0 ? minutes : null;
  }

  /// Walking minutes from building [from] to building [to].
  double minutesBetween(String from, String to) {
    if (from == to) return 0;
    return _cache.putIfAbsent((from, to), () {
      final measured = _override(from, to);
      if (measured != null) return measured;
      final a = _points[from];
      final b = _points[to];
      if (a == null || b == null) return unknownLocationMinutes;
      return minutesBetweenPoints(a, b);
    });
  }

  /// Walking minutes from [point] to building [to].
  double minutesFromPoint(GeoPoint point, String to) {
    final b = _points[to];
    return b == null ? unknownLocationMinutes : minutesBetweenPoints(point, b);
  }

  /// Walking minutes for someone at [point], or inside [fromBuildingId] when
  /// it is set, to reach building [to].
  ///
  /// When [fromBuildingId] has no location and no override covers the walk,
  /// it measures from [point] instead.
  double minutesFrom({
    required GeoPoint point,
    String? fromBuildingId,
    required String to,
  }) {
    if (fromBuildingId == null) return minutesFromPoint(point, to);
    if (fromBuildingId == to) return 0;
    if (!hasLocation(fromBuildingId) && _override(fromBuildingId, to) == null) {
      return minutesFromPoint(point, to);
    }
    return minutesBetween(fromBuildingId, to);
  }

  /// Minutes spent moving between [roomCount] rooms visited in a row inside
  /// one building.
  /// A negative or non-finite `perRoomMinutes` counts as zero.
  double inBuildingMinutes(int roomCount) =>
      roomCount <= 1 ? 0 : perRoomMinutes * (roomCount - 1);

  /// [TravelSettings.perRoomMinutes], or zero when it is negative or not
  /// finite.
  double get perRoomMinutes => _finiteOr(settings.perRoomMinutes, 0);
}
