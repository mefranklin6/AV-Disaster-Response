import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// A latitude/longitude box the commander draws on the setup map.
@immutable
final class GeoBounds {
  /// Creates a box.
  const GeoBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  /// The box around [points].
  factory GeoBounds.around(Iterable<GeoPoint> points) {
    var s = 90.0, w = 180.0, n = -90.0, e = -180.0;
    for (final p in points) {
      if (p.lat < s) s = p.lat;
      if (p.lat > n) n = p.lat;
      if (p.lon < w) w = p.lon;
      if (p.lon > e) e = p.lon;
    }
    return GeoBounds(south: s, west: w, north: n, east: e);
  }

  /// Southern latitude.
  final double south;

  /// Western longitude.
  final double west;

  /// Northern latitude.
  final double north;

  /// Eastern longitude.
  final double east;

  /// The largest side allowed, in degrees (about 11 km north to south). A
  /// campus fits; a city does not, which keeps the request polite.
  static const double maxSpanDegrees = 0.1;

  /// What is wrong with the box, or `null` when it can be imported.
  String? get problem {
    final values = [south, west, north, east];
    if (values.any((v) => !v.isFinite)) return 'The area is not valid.';
    if (south < -90 || north > 90 || west < -180 || east > 180) {
      return 'The area is outside the map.';
    }
    if (south >= north || west >= east) {
      return 'Draw the area from one corner to the opposite corner.';
    }
    if (north - south > maxSpanDegrees || east - west > maxSpanDegrees) {
      return 'The area is larger than a campus. Draw a smaller area.';
    }
    return null;
  }

  /// The Overpass bounding box filter, `(south,west,north,east)`.
  String get overpassFilter => '($south,$west,$north,$east)';

  @override
  String toString() => 'GeoBounds$overpassFilter';
}

/// The buildings an import found.
@immutable
final class OsmImportResult {
  /// Creates a result.
  OsmImportResult({
    required List<Building> buildings,
    required this.skippedUnnamed,
    required this.skippedNoOutline,
  }) : buildings = List.unmodifiable(buildings);

  /// Buildings with a name or `ref`, sorted by name.
  final List<Building> buildings;

  /// Buildings without a name or `ref`, left out.
  final int skippedUnnamed;

  /// Buildings without a usable outline, left out.
  final int skippedNoOutline;
}

/// Reads building outlines, names and `ref` codes from OpenStreetMap
/// through the Overpass API. Used once, in setup, for an area the
/// commander draws.
///
/// The request is a single `GET` with the query in the `data` parameter,
/// sent through adr_sources' [ReadOnlyHttpClient] with an identifying
/// User-Agent. Overpass needs no account, so nothing secret is sent. The
/// endpoint is listed in `docs/security/network-calls.md`.
final class OverpassClient {
  /// Creates a client. [inner] replaces the HTTP client (tests).
  OverpassClient({
    http.Client? inner,
    Uri? endpoint,
    this.userAgent = '$adrUserAgent (campus building import)',
    this.timeout = const Duration(seconds: 90),
  }) : endpoint = endpoint ?? defaultEndpoint,
       _client = ReadOnlyHttpClient(
         inner: inner,
         userAgent: userAgent,
         timeout: timeout,
         sourceId: 'overpass',
       );

  /// The main public Overpass instance.
  static final Uri defaultEndpoint = Uri.parse(
    'https://overpass-api.de/api/interpreter',
  );

  /// The interpreter URL.
  final Uri endpoint;

  /// The User-Agent sent.
  final String userAgent;

  /// How long to wait for the answer.
  final Duration timeout;

  final ReadOnlyHttpClient _client;

  /// The Overpass QL query for buildings in [bounds], with geometry.
  static String queryFor(GeoBounds bounds) {
    final box = bounds.overpassFilter;
    return '[out:json][timeout:60];'
        '(way["building"]$box;relation["building"]["type"="multipolygon"]$box;);'
        'out geom;';
  }

  /// The URL that asks for the buildings in [bounds].
  Uri urlFor(GeoBounds bounds) => endpoint.replace(
    queryParameters: {...endpoint.queryParameters, 'data': queryFor(bounds)},
  );

  /// Fetches the buildings in [bounds].
  ///
  /// Throws [ArgumentError] when the box has a [GeoBounds.problem], and a
  /// `SourceException` when Overpass cannot be reached or answers with
  /// something unreadable.
  Future<OsmImportResult> fetchBuildings(GeoBounds bounds) async {
    final problem = bounds.problem;
    if (problem != null) throw ArgumentError(problem);
    final json = await getJsonObject(
      _client,
      urlFor(bounds),
      sourceId: 'overpass',
      timeout: timeout,
    );
    return OsmBuildingParser.parse(json);
  }

  /// Releases the HTTP client.
  void close() => _client.close();
}

/// Turns an Overpass `out geom` answer into [Building]s.
abstract final class OsmBuildingParser {
  /// Parses [json]. Ways and multipolygon relations tagged `building` with
  /// a `name` or `ref` become buildings; `ref` becomes the acronym, and
  /// `short_name`, `alt_name` and `old_name` (split on `;`) become aliases.
  /// A relation's outline is its largest closed outer ring. IDs are made
  /// from the `ref` or name, made unique.
  static OsmImportResult parse(Map<String, Object?> json) {
    final elements = json['elements'];
    if (elements is! List) {
      throw SourceProtocolException(
        'The Overpass answer has no elements.',
        sourceId: 'overpass',
      );
    }
    final buildings = <Building>[];
    final used = <String>{};
    var unnamed = 0;
    var noOutline = 0;
    for (final raw in elements) {
      if (raw is! Map) continue;
      final type = raw['type'];
      final id = raw['id'];
      final tags = raw['tags'];
      if ((type != 'way' && type != 'relation') || id is! num) continue;
      if (tags is! Map || tags['building'] == null) continue;
      final name = _text(tags['name']);
      final ref = _text(tags['ref']);
      if (name == null && ref == null) {
        unnamed++;
        continue;
      }
      final outline = type == 'way'
          ? _points(raw['geometry'])
          : _relationOutline(raw['members']);
      if (outline.length < 3) {
        noOutline++;
        continue;
      }
      final aliases = <String>{
        for (final key in const ['short_name', 'alt_name', 'old_name'])
          ...?_text(tags[key])?.split(';').map((s) => s.trim()),
      }..removeWhere((a) => a.isEmpty || a == name || a == ref);
      buildings.add(
        Building(
          id: _uniqueId(ref ?? name!, used),
          name: name ?? ref!,
          acronym: ref,
          aliases: aliases.toList()..sort(),
          outline: outline,
          osmId: '$type/${id.toInt()}',
        ),
      );
    }
    buildings.sort((a, b) => a.name.compareTo(b.name));
    return OsmImportResult(
      buildings: buildings,
      skippedUnnamed: unnamed,
      skippedNoOutline: noOutline,
    );
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final cleaned = PlainText.clean(value, singleLine: true);
    return cleaned.isEmpty ? null : cleaned;
  }

  static List<GeoPoint> _points(Object? geometry) {
    if (geometry is! List) return const [];
    return [
      for (final p in geometry)
        if (p is Map && p['lat'] is num && p['lon'] is num)
          GeoPoint((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()),
    ];
  }

  /// Joins the outer member ways into closed rings and returns the one
  /// with the most points.
  static List<GeoPoint> _relationOutline(Object? members) {
    if (members is! List) return const [];
    final pieces = <List<GeoPoint>>[
      for (final m in members)
        if (m is Map && m['type'] == 'way' && (m['role'] ?? 'outer') == 'outer')
          _points(m['geometry']),
    ]..removeWhere((p) => p.length < 2);
    final rings = <List<GeoPoint>>[];
    while (pieces.isNotEmpty) {
      final ring = [...pieces.removeAt(0)];
      var grew = true;
      while (ring.first != ring.last && grew) {
        grew = false;
        for (var i = 0; i < pieces.length; i++) {
          final piece = pieces[i];
          if (piece.first == ring.last) {
            ring.addAll(piece.skip(1));
          } else if (piece.last == ring.last) {
            ring.addAll(piece.reversed.skip(1));
          } else {
            continue;
          }
          pieces.removeAt(i);
          grew = true;
          break;
        }
      }
      rings.add(ring);
    }
    if (rings.isEmpty) return const [];
    rings.sort((a, b) => b.length.compareTo(a.length));
    return rings.first;
  }

  static final RegExp _unsafe = RegExp(r'[^a-z0-9]+');

  static String _uniqueId(String text, Set<String> used) {
    var base = text.toLowerCase().replaceAll(_unsafe, '-');
    base = base.replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) base = 'building';
    var id = base;
    for (var n = 2; !used.add(id); n++) {
      id = '$base-$n';
    }
    return id;
  }
}
