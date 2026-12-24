import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';
import 'package:latlong2/latlong.dart';

/// Converts an adr_core point to the map package's point.
LatLng toLatLng(GeoPoint p) => LatLng(p.lat, p.lon);

/// Converts the map package's point to an adr_core point.
GeoPoint toGeoPoint(LatLng p) => GeoPoint(p.latitude, p.longitude);

/// [points] without a closing point equal to the first.
List<GeoPoint> openRing(List<GeoPoint> points) =>
    points.length > 1 && points.first == points.last
    ? points.sublist(0, points.length - 1)
    : points;

/// Whether [p] lies inside the polygon [ring] (ray casting). Coordinates
/// are treated as planar, which is accurate at building scale.
bool pointInPolygon(GeoPoint p, List<GeoPoint> ring) {
  final pts = openRing(ring);
  if (pts.length < 3) return false;
  var inside = false;
  for (var i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    final a = pts[i];
    final b = pts[j];
    final crosses =
        (a.lat > p.lat) != (b.lat > p.lat) &&
        p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon;
    if (crosses) inside = !inside;
  }
  return inside;
}

/// Every point that places [b] on the map: its outline and entrance.
Iterable<GeoPoint> buildingPoints(Building b) sync* {
  yield* b.outline;
  if (b.entrance case final e?) yield e;
}

/// A coordinate written for people and for editing: six decimals
/// (about 10 cm).
String formatCoordinate(double value) {
  final text = value.toStringAsFixed(6);
  // Trim trailing zeros, keeping at least one decimal.
  final trimmed = text.replaceFirst(RegExp(r'0+$'), '');
  return trimmed.endsWith('.') ? '${trimmed}0' : trimmed;
}

/// A point written as "45.001, -120.002".
String formatPoint(GeoPoint p) =>
    '${formatCoordinate(p.lat)}, ${formatCoordinate(p.lon)}';

/// Parses a decimal degree typed by the user, or returns null.
double? parseCoordinate(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final value = double.tryParse(t);
  if (value == null || !value.isFinite) return null;
  return value;
}

/// The problem with a typed latitude, or null when it is usable.
String? latitudeProblem(String text) {
  if (text.trim().isEmpty) return 'Enter a latitude.';
  final v = parseCoordinate(text);
  if (v == null) return 'Enter a number, such as 45.0012.';
  if (v < -90 || v > 90) return 'Latitude must be between -90 and 90.';
  return null;
}

/// The problem with a typed longitude, or null when it is usable.
String? longitudeProblem(String text) {
  if (text.trim().isEmpty) return 'Enter a longitude.';
  final v = parseCoordinate(text);
  if (v == null) return 'Enter a number, such as -120.0034.';
  if (v < -180 || v > 180) return 'Longitude must be between -180 and 180.';
  return null;
}

/// The problem with an outline drawn or typed by hand, given as its
/// corners without a closing corner, or null when it is a usable simple
/// polygon.
///
/// It performs the following checks, in order:
/// 1. At least 3 corners.
/// 2. No two corners at the same place.
/// 3. The corners are not all in a line.
/// 4. The outline does not double back on itself at a corner.
/// 5. No two edges cross or touch, other than neighbours at their shared
///    corner.
///
/// Corners are numbered from 1 in the messages, as the corner list shows
/// them. Coordinates are treated as planar, which is accurate at building
/// scale.
String? outlineProblem(List<GeoPoint> corners) {
  // As listed: a last corner repeating the first counts as a duplicate,
  // since the corner list would show it as one.
  final pts = corners;
  final n = pts.length;
  if (n < 3) return 'An outline needs at least 3 corners.';
  // On a grid of 1e-7 degrees (about 1 cm, finer than the 6 decimals the
  // fields hold), relative to the first corner, so every test below is
  // exact integer arithmetic. Floating-point tolerances miss outlines that
  // are exactly in a line but not along a grid axis.
  final origin = pts.first;
  final xy = [
    for (final p in pts)
      (
        ((p.lon - origin.lon) * 1e7).round(),
        ((p.lat - origin.lat) * 1e7).round(),
      ),
  ];
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      if (xy[i] == xy[j]) {
        return 'Corners ${i + 1} and ${j + 1} are at the same place. Move or '
            'remove one of them.';
      }
    }
  }
  // Duplicates are gone, so the first two corners give the line.
  if ([for (final p in xy) _side(xy[0], xy[1], p)].every((s) => s == 0)) {
    return 'The corners are all in a line. Move a corner so the outline '
        'encloses an area.';
  }
  for (var i = 0; i < n; i++) {
    final prev = xy[(i - 1 + n) % n];
    final here = xy[i];
    final next = xy[(i + 1) % n];
    // In a line with both neighbours on the same side of this corner.
    if (_side(here, prev, next) == 0 && _within(here, prev, next) ||
        _side(here, next, prev) == 0 && _within(here, next, prev)) {
      return 'The outline doubles back on itself at corner ${i + 1}. Move '
          'or remove that corner.';
    }
  }
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      // Neighbouring edges share a corner; that is not a crossing.
      if (j == i + 1 || (i == 0 && j == n - 1)) continue;
      if (_segmentsTouch(xy[i], xy[(i + 1) % n], xy[j], xy[(j + 1) % n])) {
        return 'The outline crosses itself: the edge from corner ${i + 1} '
            'to corner ${(i + 1) % n + 1} crosses the edge from corner '
            '${j + 1} to corner ${(j + 1) % n + 1}. Move or remove corners '
            'so no edges cross.';
      }
    }
  }
  return null;
}

/// A corner on the 1e-7 degree grid: longitude, latitude.
typedef _Xy = (int, int);

/// -1, 0 or 1: which side of the line a-b the point c is on. Exact: with
/// latitude within ±90 and longitude within ±180 degrees each product
/// stays below 2^63.
int _side(_Xy a, _Xy b, _Xy c) =>
    ((b.$1 - a.$1) * (c.$2 - a.$2)).compareTo((b.$2 - a.$2) * (c.$1 - a.$1));

/// Whether c, known to be on the line a-b, lies within the segment a-b.
bool _within(_Xy a, _Xy b, _Xy c) =>
    c.$1 >= math.min(a.$1, b.$1) &&
    c.$1 <= math.max(a.$1, b.$1) &&
    c.$2 >= math.min(a.$2, b.$2) &&
    c.$2 <= math.max(a.$2, b.$2);

/// Whether segment a-b and segment c-d cross or touch.
bool _segmentsTouch(_Xy a, _Xy b, _Xy c, _Xy d) {
  final s1 = _side(a, b, c);
  final s2 = _side(a, b, d);
  final s3 = _side(c, d, a);
  final s4 = _side(c, d, b);
  if (s1 * s2 < 0 && s3 * s4 < 0) return true;
  if (s1 == 0 && _within(a, b, c)) return true;
  if (s2 == 0 && _within(a, b, d)) return true;
  if (s3 == 0 && _within(c, d, a)) return true;
  if (s4 == 0 && _within(c, d, b)) return true;
  return false;
}
