import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/motion.dart';
import 'cached_tile_provider.dart';
import 'geo_utils.dart';
import 'map_links.dart';
import 'map_tiles.dart';
import 'tile_settings.dart';

/// The lowest zoom the maps allow (a region).
const double kitMinZoom = 3;

/// The highest zoom the maps allow (OpenStreetMap tiles stop at 19).
const double kitMaxZoom = 19;

/// How to use a [KitMap] from the keyboard, its default semantic hint.
const String kitMapKeyboardHint =
    'Arrow keys move the map, plus and minus zoom, Home shows the starting '
    'view.';

/// The base map every map in the kit uses: background tiles (or a plain
/// background when tiles are off or failing), the given layers, keyboard
/// pan and zoom, zoom buttons, the tile credit and a short note when tiles
/// are missing.
///
/// Keyboard: when the map has focus, the arrow keys move it, plus and
/// minus zoom, and Home shows the starting view. Tab moves on to the
/// zoom buttons and the credit link; nothing traps focus. The map
/// drawing itself is hidden from screen readers: [semanticLabel] names it
/// and the screen must offer the same information as text.
class KitMap extends StatefulWidget {
  /// Creates the map.
  const KitMap({
    super.key,
    required this.controller,
    required this.initialCenter,
    required this.initialZoom,
    this.initialFit,
    required this.layers,
    required this.semanticLabel,
    this.semanticHint = kitMapKeyboardHint,
    this.onTap,
    this.onReset,
    this.focusNode,
    this.overlay,
  });

  /// Moves and zooms the map.
  final MapController controller;

  /// The opening centre.
  final GeoPoint initialCenter;

  /// The opening zoom.
  final double initialZoom;

  /// When set, the opening view fits these bounds instead.
  final CameraFit? initialFit;

  /// Polygon, marker and other layers drawn over the tiles.
  final List<Widget> layers;

  /// The map's spoken name and summary.
  final String semanticLabel;

  /// How to use the map from the keyboard.
  final String semanticHint;

  /// Called with the point clicked on the map.
  final ValueChanged<GeoPoint>? onTap;

  /// Shows the starting view; defaults to moving to [initialCenter] and
  /// [initialZoom], or [initialFit].
  final VoidCallback? onReset;

  /// The map's focus node, for screens that move focus to it.
  final FocusNode? focusNode;

  /// Extra widgets over the map's top-left corner.
  final Widget? overlay;

  @override
  State<KitMap> createState() => _KitMapState();
}

class _KitMapState extends State<KitMap> {
  late final FocusNode _ownFocus = FocusNode(debugLabel: 'Campus map');
  // flutter_map's own keyboard handling is off; this node keeps its
  // internal Focus out of the tab order.
  final FocusNode _innerFocus = FocusNode(
    debugLabel: 'flutter_map (unused)',
    skipTraversal: true,
    canRequestFocus: false,
  );
  bool _ready = false;

  FocusNode get _focus => widget.focusNode ?? _ownFocus;

  @override
  void dispose() {
    _ownFocus.dispose();
    _innerFocus.dispose();
    super.dispose();
  }

  void _reset() {
    if (!_ready) return;
    if (widget.onReset case final reset?) {
      reset();
      return;
    }
    if (widget.initialFit case final fit?) {
      widget.controller.fitCamera(fit);
    } else {
      widget.controller.move(
        toLatLng(widget.initialCenter),
        widget.initialZoom,
      );
    }
  }

  void _zoom(double by) {
    if (!_ready) return;
    final camera = widget.controller.camera;
    final next = (camera.zoom + by).clamp(kitMinZoom, kitMaxZoom);
    widget.controller.move(camera.center, next.roundToDouble());
  }

  void _pan(double dx, double dy) {
    if (!_ready) return;
    final camera = widget.controller.camera;
    final size = camera.nonRotatedSize;
    final step = Offset(size.width * dx * 0.25, size.height * dy * 0.25);
    final origin = camera.projectAtZoom(camera.center);
    widget.controller.move(camera.unprojectAtZoom(origin + step), camera.zoom);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _pan(-1, 0);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _pan(1, 0);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _pan(0, -1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _pan(0, 1);
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoom(1);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoom(-1);
    } else if (key == LogicalKeyboardKey.home) {
      _reset();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tiles = MapTiles.of(context);
    final reduced = Motion.of(context).reduced;
    return ListenableBuilder(
      listenable: Listenable.merge([tiles.settings, tiles.health]),
      builder: (context, _) {
        final settings = tiles.settings.settings;
        final map = FlutterMap(
          mapController: widget.controller,
          options: MapOptions(
            initialCenter: toLatLng(widget.initialCenter),
            initialZoom: widget.initialZoom,
            initialCameraFit: widget.initialFit,
            minZoom: kitMinZoom,
            maxZoom: kitMaxZoom,
            backgroundColor: cs.surfaceContainerLow,
            interactionOptions: InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              keyboardOptions: KeyboardOptions(
                enableArrowKeysPanning: false,
                performLeapTriggerDuration: null,
                autofocus: false,
                focusNode: _innerFocus,
              ),
            ),
            onMapReady: () => _ready = true,
            onTap: (_, point) {
              _focus.requestFocus();
              widget.onTap?.call(toGeoPoint(point));
            },
          ),
          children: [
            if (settings.enabled)
              TileLayer(
                urlTemplate: settings.urlTemplate,
                tileProvider: tiles.provider,
                subdomains: const ['a', 'b', 'c'],
                maxNativeZoom: kitMaxZoom.toInt(),
                // Only the tiles on screen: no prefetching around the view.
                panBuffer: 0,
                tileDisplay: reduced
                    ? const TileDisplay.instantaneous()
                    : const TileDisplay.fadeIn(),
                evictErrorTileStrategy:
                    EvictErrorTileStrategy.notVisibleRespectMargin,
                errorTileCallback: (_, _, _) {},
              ),
            ...widget.layers,
          ],
        );
        final note = _noteFor(settings, tiles.health.status);
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: cs.outline),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: FocusTraversalGroup(
              // The note sits above the map rather than over it, so at
              // large text sizes it never hides buildings.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (note != null) _MapNote(text: note),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Semantics(
                            container: true,
                            label: widget.semanticLabel,
                            hint: widget.semanticHint,
                            child: Focus(
                              focusNode: _focus,
                              onKeyEvent: _onKey,
                              child: ExcludeSemantics(
                                child: ExcludeFocus(child: map),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 8,
                          top: 8,
                          right: 72,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [?widget.overlay],
                          ),
                        ),
                        Positioned(
                          right: 8,
                          top: 8,
                          child: _ZoomControls(
                            onZoomIn: () => _zoom(1),
                            onZoomOut: () => _zoom(-1),
                            onReset: _reset,
                          ),
                        ),
                        if (settings.enabled)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: _Attribution(settings: settings),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String? _noteFor(MapTileSettings settings, TileStatus status) {
    if (!settings.enabled) {
      return 'Map tiles are off. The map shows building outlines only.';
    }
    return switch (status) {
      TileStatus.unavailable =>
        'Map tiles could not be loaded. Building outlines still show.',
      TileStatus.fromCache =>
        'The tile server cannot be reached. The map shows saved tiles.',
      _ => null,
    };
  }
}

class _MapNote extends StatelessWidget {
  const _MapNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(bottom: BorderSide(color: cs.outline)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: cs.onSurface),
          const SizedBox(width: 6),
          Flexible(
            child: Text(text, style: TextStyle(color: cs.onSurface)),
          ),
        ],
      ),
    );
  }
}

class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onReset,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: cs.outline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onZoomIn,
            tooltip: 'Zoom in',
            icon: const Icon(Icons.add),
          ),
          IconButton(
            onPressed: onZoomOut,
            tooltip: 'Zoom out',
            icon: const Icon(Icons.remove),
          ),
          IconButton(
            onPressed: onReset,
            tooltip: 'Show starting view',
            icon: const Icon(Icons.center_focus_strong_outlined),
          ),
        ],
      ),
    );
  }
}

class _Attribution extends StatelessWidget {
  const _Attribution({required this.settings});

  final MapTileSettings settings;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final link = settings.attributionUrl;
    final text = Text(
      settings.attribution,
      style: TextStyle(color: link == null ? cs.onSurface : null),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.max(160, MediaQuery.sizeOf(context).width * 0.5),
      ),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(8)),
          side: BorderSide(color: cs.outline),
        ),
        child: link == null
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: text,
              )
            : Semantics(
                link: true,
                hint: 'Opens the map credit page in your browser',
                child: TextButton.icon(
                  onPressed: () => MapLinks.open(context, link),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: text,
                ),
              ),
      ),
    );
  }
}

/// The view that shows every point in [points], or null when there are
/// none.
CameraFit? fitPoints(Iterable<GeoPoint> points, {double maxZoom = 18}) {
  final list = [
    for (final p in points)
      if (p.isValid) toLatLng(p),
  ];
  if (list.isEmpty) return null;
  return CameraFit.bounds(
    bounds: LatLngBounds.fromPoints(list),
    padding: const EdgeInsets.all(48),
    maxZoom: maxZoom,
  );
}

/// The centre of [points], or null when there are none.
GeoPoint? centerOf(Iterable<GeoPoint> points) {
  final list = [
    for (final p in points)
      if (p.isValid) p,
  ];
  if (list.isEmpty) return null;
  final b = LatLngBounds.fromPoints([for (final p in list) toLatLng(p)]);
  return toGeoPoint(LatLng((b.north + b.south) / 2, (b.east + b.west) / 2));
}
