import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'codec.dart';

/// A WGS 84 latitude and longitude in decimal degrees.
///
/// adr_core keeps its own point type so the domain logic does not depend on
/// a map package; the app converts to `latlong2` at the UI edge.
@immutable
final class GeoPoint {
  /// Creates a point. See [isValid] for the accepted ranges.
  const GeoPoint(this.lat, this.lon);

  /// Decodes `{"lat": .., "lon": ..}`.
  factory GeoPoint.fromJson(Object? json) {
    final map = asJsonMap(json, 'point');
    return GeoPoint(readDouble(map, 'lat'), readDouble(map, 'lon'));
  }

  /// Mean earth radius in metres (IUGG), used by [distanceTo].
  static const double earthRadiusMeters = 6371008.8;

  /// Latitude in degrees, -90 to 90.
  final double lat;

  /// Longitude in degrees, -180 to 180.
  final double lon;

  /// Whether both coordinates are finite and in range.
  bool get isValid =>
      lat.isFinite &&
      lon.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lon >= -180 &&
      lon <= 180;

  /// Great-circle (haversine) distance to [other] in metres.
  double distanceTo(GeoPoint other) {
    double rad(double deg) => deg * math.pi / 180;
    final dLat = rad(other.lat - lat);
    final dLon = rad(other.lon - lon);
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat)) *
            math.cos(rad(other.lat)) *
            math.pow(math.sin(dLon / 2), 2);
    return 2 * earthRadiusMeters * math.asin(math.min(1, math.sqrt(a)));
  }

  /// Encodes as `{"lat": .., "lon": ..}`.
  JsonMap toJson() => {'lat': lat, 'lon': lon};

  @override
  bool operator ==(Object other) =>
      other is GeoPoint && other.lat == lat && other.lon == lon;

  @override
  int get hashCode => Object.hash(lat, lon);

  @override
  String toString() => 'GeoPoint($lat, $lon)';
}

/// A labelled point on the campus, such as the AV shop or a staging area.
@immutable
final class NamedPlace {
  /// Creates a place.
  const NamedPlace({
    required this.id,
    required this.label,
    required this.point,
  });

  /// Decodes a place written by [toJson].
  factory NamedPlace.fromJson(Object? json) {
    final map = asJsonMap(json, 'place');
    return NamedPlace(
      id: readString(map, 'id'),
      label: readString(map, 'label'),
      point: GeoPoint.fromJson(map['point']),
    );
  }

  /// Stable identifier, referenced by technician start points.
  final String id;

  /// Name shown to the commander, such as "AV shop".
  final String label;

  /// Where the place is.
  final GeoPoint point;

  /// Returns a copy with the given fields replaced.
  NamedPlace copyWith({String? id, String? label, GeoPoint? point}) =>
      NamedPlace(
        id: id ?? this.id,
        label: label ?? this.label,
        point: point ?? this.point,
      );

  /// Encodes this place as JSON.
  JsonMap toJson() => {'id': id, 'label': label, 'point': point.toJson()};

  @override
  bool operator ==(Object other) =>
      other is NamedPlace &&
      other.id == id &&
      other.label == label &&
      other.point == point;

  @override
  int get hashCode => Object.hash(id, label, point);

  @override
  String toString() => 'NamedPlace($id, $label)';
}
