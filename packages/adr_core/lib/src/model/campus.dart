import 'package:meta/meta.dart';

import 'codec.dart';
import 'geo.dart';

/// The campus the app is set up for: its name, the map's home view and the
/// places technicians start from.
@immutable
final class Campus {
  /// Creates a campus.
  Campus({
    required this.name,
    required this.center,
    this.defaultZoom = 16,
    List<NamedPlace> shopLocations = const [],
  }) : shopLocations = List.unmodifiable(shopLocations);

  /// Decodes a campus written by [toJson].
  factory Campus.fromJson(Object? json) {
    final map = asJsonMap(json, 'campus');
    return Campus(
      name: readString(map, 'name'),
      center: GeoPoint.fromJson(map['center']),
      defaultZoom: readDoubleOr(map, 'defaultZoom', 16),
      shopLocations: readList(map, 'shopLocations', NamedPlace.fromJson),
    );
  }

  /// Display name, such as "Example State University".
  final String name;

  /// Where the map opens.
  final GeoPoint center;

  /// The map's opening zoom level.
  final double defaultZoom;

  /// Places technicians can start from. The first is the default shop.
  final List<NamedPlace> shopLocations;

  /// The default start place for technicians, or `null` when none is set.
  NamedPlace? get defaultShop =>
      shopLocations.isEmpty ? null : shopLocations.first;

  /// The shop location with [id], or `null`.
  NamedPlace? placeById(String id) {
    for (final place in shopLocations) {
      if (place.id == id) return place;
    }
    return null;
  }

  /// Returns a copy with the given fields replaced.
  Campus copyWith({
    String? name,
    GeoPoint? center,
    double? defaultZoom,
    List<NamedPlace>? shopLocations,
  }) => Campus(
    name: name ?? this.name,
    center: center ?? this.center,
    defaultZoom: defaultZoom ?? this.defaultZoom,
    shopLocations: shopLocations ?? this.shopLocations,
  );

  /// Encodes this campus as JSON.
  JsonMap toJson() => {
    'name': name,
    'center': center.toJson(),
    'defaultZoom': defaultZoom,
    'shopLocations': [for (final place in shopLocations) place.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is Campus &&
      other.name == name &&
      other.center == center &&
      other.defaultZoom == defaultZoom &&
      deepEquality.equals(other.shopLocations, shopLocations);

  @override
  int get hashCode =>
      Object.hash(name, center, defaultZoom, deepEquality.hash(shopLocations));

  @override
  String toString() => 'Campus($name)';
}

/// A campus building, with its outline for the map and the names that
/// sources use for it.
@immutable
final class Building {
  /// Creates a building.
  Building({
    required this.id,
    required this.name,
    this.acronym,
    List<String> aliases = const [],
    List<GeoPoint> outline = const [],
    this.entrance,
    this.osmId,
  }) : aliases = List.unmodifiable(aliases),
       outline = List.unmodifiable(outline);

  /// Decodes a building written by [toJson].
  factory Building.fromJson(Object? json) {
    final map = asJsonMap(json, 'building');
    final entrance = map['entrance'];
    return Building(
      id: readString(map, 'id'),
      name: readString(map, 'name'),
      acronym: readOptString(map, 'acronym'),
      aliases: readStringList(map, 'aliases'),
      outline: readList(map, 'outline', GeoPoint.fromJson),
      entrance: entrance == null ? null : GeoPoint.fromJson(entrance),
      osmId: readOptString(map, 'osmId'),
    );
  }

  /// Stable identifier.
  final String id;

  /// Full name, such as "Science Hall".
  final String name;

  /// Short code used in room and host names, such as "SCI".
  final String? acronym;

  /// Other spellings that sources use for this building.
  final List<String> aliases;

  /// Footprint polygon. The ring may be open or closed.
  final List<GeoPoint> outline;

  /// The entrance technicians walk to; the travel model measures between
  /// entrances.
  final GeoPoint? entrance;

  /// OpenStreetMap element the outline was imported from, such as
  /// `way/123456`.
  final String? osmId;

  /// The centre of the footprint.
  ///
  /// It uses the polygon centroid of [outline], falls back to the mean of
  /// its vertices when the polygon has no area, then to [entrance]. Returns
  /// `null` when the building has neither. Coordinates are treated as
  /// planar, which is accurate at building scale.
  GeoPoint? get centroid {
    final ring = _openRing(outline);
    if (ring.length >= 3) {
      final x0 = ring.first.lon;
      final y0 = ring.first.lat;
      var area2 = 0.0;
      var cx = 0.0;
      var cy = 0.0;
      for (var i = 0; i < ring.length; i++) {
        final a = ring[i];
        final b = ring[(i + 1) % ring.length];
        final ax = a.lon - x0, ay = a.lat - y0;
        final bx = b.lon - x0, by = b.lat - y0;
        final cross = ax * by - bx * ay;
        area2 += cross;
        cx += (ax + bx) * cross;
        cy += (ay + by) * cross;
      }
      if (area2.abs() > 1e-18) {
        return GeoPoint(y0 + cy / (3 * area2), x0 + cx / (3 * area2));
      }
    }
    if (ring.isNotEmpty) {
      final lat = ring.fold(0.0, (sum, p) => sum + p.lat) / ring.length;
      final lon = ring.fold(0.0, (sum, p) => sum + p.lon) / ring.length;
      return GeoPoint(lat, lon);
    }
    return entrance;
  }

  /// The point the travel model uses: [entrance], else [centroid].
  GeoPoint? get travelPoint => entrance ?? centroid;

  static List<GeoPoint> _openRing(List<GeoPoint> points) =>
      points.length > 1 && points.first == points.last
      ? points.sublist(0, points.length - 1)
      : points;

  /// Returns a copy with the given fields replaced. Set [clearEntrance] to
  /// remove the entrance.
  Building copyWith({
    String? id,
    String? name,
    String? acronym,
    List<String>? aliases,
    List<GeoPoint>? outline,
    GeoPoint? entrance,
    bool clearEntrance = false,
    String? osmId,
  }) => Building(
    id: id ?? this.id,
    name: name ?? this.name,
    acronym: acronym ?? this.acronym,
    aliases: aliases ?? this.aliases,
    outline: outline ?? this.outline,
    entrance: clearEntrance ? null : entrance ?? this.entrance,
    osmId: osmId ?? this.osmId,
  );

  /// Encodes this building as JSON.
  JsonMap toJson() => {
    'id': id,
    'name': name,
    'acronym': ?acronym,
    'aliases': [...aliases],
    'outline': [for (final point in outline) point.toJson()],
    'entrance': ?entrance?.toJson(),
    'osmId': ?osmId,
  };

  @override
  bool operator ==(Object other) =>
      other is Building &&
      other.id == id &&
      other.name == name &&
      other.acronym == acronym &&
      deepEquality.equals(other.aliases, aliases) &&
      deepEquality.equals(other.outline, outline) &&
      other.entrance == entrance &&
      other.osmId == osmId;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    acronym,
    deepEquality.hash(aliases),
    deepEquality.hash(outline),
    entrance,
    osmId,
  );

  @override
  String toString() => 'Building($id, $name)';
}
