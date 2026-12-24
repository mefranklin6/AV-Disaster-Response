import 'dart:math' as math;

/// A WGS84 point in decimal degrees.
///
/// The mock servers keep their own tiny geometry type so they do not depend
/// on the app's map packages.
final class GeoPoint {
  /// Creates a point at [lat], [lon].
  const GeoPoint(this.lat, this.lon);

  /// Latitude in decimal degrees.
  final double lat;

  /// Longitude in decimal degrees.
  final double lon;

  /// Returns the point moved [north] metres north and [east] metres east.
  ///
  /// Uses an equirectangular approximation, which is accurate to well under
  /// a metre over the ~1 km span of the fictional campus.
  GeoPoint offsetMetres({double north = 0, double east = 0}) {
    const metresPerDegree = 111320.0;
    final dLat = north / metresPerDegree;
    final dLon = east / (metresPerDegree * math.cos(lat * math.pi / 180));
    return GeoPoint(lat + dLat, lon + dLon);
  }

  /// Great-circle distance to [other] in metres (haversine).
  double distanceTo(GeoPoint other) {
    const earthRadius = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(other.lat - lat);
    final dLon = rad(other.lon - lon);
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat)) *
            math.cos(rad(other.lat)) *
            math.pow(math.sin(dLon / 2), 2);
    return 2 * earthRadius * math.asin(math.sqrt(a));
  }

  /// JSON form: `{"lat": .., "lon": ..}` rounded to 7 decimals.
  Map<String, Object?> toJson() => {
    'lat': double.parse(lat.toStringAsFixed(7)),
    'lon': double.parse(lon.toStringAsFixed(7)),
  };

  @override
  bool operator ==(Object other) =>
      other is GeoPoint && other.lat == lat && other.lon == lon;

  @override
  int get hashCode => Object.hash(lat, lon);

  @override
  String toString() => 'GeoPoint($lat, $lon)';
}
