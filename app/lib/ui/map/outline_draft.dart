import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import 'geo_utils.dart';

/// One corner of a building outline being drawn or typed: the text of its
/// latitude and longitude fields.
class OutlineCorner {
  OutlineCorner._(this.id, GeoPoint? at)
    : lat = TextEditingController(
        text: at == null ? '' : formatCoordinate(at.lat),
      ),
      lon = TextEditingController(
        text: at == null ? '' : formatCoordinate(at.lon),
      );

  /// Stable within its [OutlineDraft], so field errors and widget state
  /// follow the corner when others are removed.
  final int id;

  /// The latitude field's text.
  final TextEditingController lat;

  /// The longitude field's text.
  final TextEditingController lon;

  /// The latitude field's focus, so focus can move to this corner.
  final FocusNode latFocus = FocusNode(debugLabel: 'Corner latitude');

  /// The corner as typed, or null when either field is not a usable
  /// coordinate.
  GeoPoint? get point {
    if (latitudeProblem(lat.text) != null ||
        longitudeProblem(lon.text) != null) {
      return null;
    }
    return GeoPoint(parseCoordinate(lat.text)!, parseCoordinate(lon.text)!);
  }

  /// Puts [p] in both fields.
  void set(GeoPoint p) {
    lat.text = formatCoordinate(p.lat);
    lon.text = formatCoordinate(p.lon);
  }

  void _dispose() {
    lat.dispose();
    lon.dispose();
    latFocus.dispose();
  }
}

/// The corners of an outline being edited, in order around the building.
///
/// Corners removed from the draft are disposed after the next frame, once
/// their fields have left the tree. Call [dispose] when done.
class OutlineDraft {
  final List<OutlineCorner> _corners = [];
  int _nextId = 0;

  /// The corners, in order.
  List<OutlineCorner> get corners => List.unmodifiable(_corners);

  /// How many corners there are.
  int get length => _corners.length;

  /// Whether there are no corners.
  bool get isEmpty => _corners.isEmpty;

  /// The corner with [id], or null.
  OutlineCorner? byId(int? id) =>
      id == null ? null : _corners.where((c) => c.id == id).firstOrNull;

  /// The 0-based position of [corner], or -1.
  int indexOf(OutlineCorner corner) => _corners.indexOf(corner);

  /// Adds a corner after the last, at [at] or with empty fields.
  OutlineCorner add([GeoPoint? at]) {
    final corner = OutlineCorner._(_nextId++, at);
    _corners.add(corner);
    return corner;
  }

  /// Removes [corner].
  void remove(OutlineCorner corner) {
    if (_corners.remove(corner)) _retire([corner]);
  }

  /// Removes every corner.
  void clear() {
    _retire(List.of(_corners));
    _corners.clear();
  }

  /// Replaces the corners with [outline] (open or closed ring).
  void load(List<GeoPoint> outline) {
    clear();
    for (final p in openRing(outline)) {
      add(p);
    }
  }

  /// Every corner as a point, or null when any field is not usable.
  List<GeoPoint>? get points {
    final out = <GeoPoint>[];
    for (final c in _corners) {
      final p = c.point;
      if (p == null) return null;
      out.add(p);
    }
    return out;
  }

  /// The corners whose fields are usable, with their 1-based numbers, for
  /// drawing the draft on the map.
  List<(int, GeoPoint)> get drawable => [
    for (var i = 0; i < _corners.length; i++)
      if (_corners[i].point case final p?) (i + 1, p),
  ];

  /// Disposes every corner.
  void dispose() {
    for (final c in _corners) {
      c._dispose();
    }
    _corners.clear();
  }

  static void _retire(List<OutlineCorner> corners) {
    if (corners.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in corners) {
        c._dispose();
      }
    });
  }
}
