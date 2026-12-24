import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

/// A rectangle on the map: the campus area the setup wizard asks for.
@immutable
class CampusArea {
  /// Creates an area from its south-west and north-east corners.
  const CampusArea({required this.southWest, required this.northEast});

  /// An area of [latSpan] by [lonSpan] degrees centred on [center].
  factory CampusArea.around(
    GeoPoint center, {
    double latSpan = 0.01,
    double lonSpan = 0.014,
  }) => CampusArea(
    southWest: GeoPoint(center.lat - latSpan / 2, center.lon - lonSpan / 2),
    northEast: GeoPoint(center.lat + latSpan / 2, center.lon + lonSpan / 2),
  );

  /// The south-west (bottom left) corner.
  final GeoPoint southWest;

  /// The north-east (top right) corner.
  final GeoPoint northEast;

  /// The middle of the area.
  GeoPoint get center => GeoPoint(
    (southWest.lat + northEast.lat) / 2,
    (southWest.lon + northEast.lon) / 2,
  );

  /// North to south, in degrees.
  double get latSpan => northEast.lat - southWest.lat;

  /// West to east, in degrees.
  double get lonSpan => northEast.lon - southWest.lon;

  /// Whether both corners are valid and north-east is above and right of
  /// south-west.
  bool get isValid =>
      southWest.isValid &&
      northEast.isValid &&
      northEast.lat > southWest.lat &&
      northEast.lon > southWest.lon;

  /// Whether [p] lies inside the area (edges included).
  bool contains(GeoPoint p) =>
      p.lat >= southWest.lat &&
      p.lat <= northEast.lat &&
      p.lon >= southWest.lon &&
      p.lon <= northEast.lon;

  @override
  bool operator ==(Object other) =>
      other is CampusArea &&
      other.southWest == southWest &&
      other.northEast == northEast;

  @override
  int get hashCode => Object.hash(southWest, northEast);

  @override
  String toString() => 'CampusArea($southWest, $northEast)';
}
