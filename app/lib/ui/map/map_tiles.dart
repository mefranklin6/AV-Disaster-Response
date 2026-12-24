import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../state/app_services.dart';
import 'cached_tile_provider.dart';
import 'tile_cache.dart';
import 'tile_settings.dart';

/// Everything the maps need for background tiles: the settings, the
/// cache, the fetcher and its health. One instance is shared by every map
/// in the app, so the cache and the request limit are shared too.
///
/// Maps find it with [MapTiles.of]: a [MapTilesScope] above them, else a
/// `Provider<MapTiles>`, else [AppServices.mapTiles] (settings in the local
/// store's preferences, cache in `tile_cache` under the app support
/// directory, or in memory in demo mode), else an in-memory instance.
class MapTiles {
  /// Creates the tile kit. Call [MapTileSettingsStore.load] on [settings]
  /// (done by [forServices]) to read saved settings.
  MapTiles({
    required this.settings,
    required TileCache cache,
    http.Client? client,
  }) : _ownsClient = client == null,
       fetcher = TileFetcher(
         client: client ?? http.Client(),
         cache: cache,
         health: TileLoadHealth(),
       ) {
    provider = CachedTileProvider(fetcher);
    settings.addListener(_onSettings);
    _last = settings.settings;
  }

  /// A kit over memory only: settings are not saved and tiles are cached
  /// in memory.
  factory MapTiles.memory({
    MapTileSettings initial = const MapTileSettings(),
    http.Client? client,
  }) => MapTiles(
    settings: MapTileSettingsStore(initial: initial),
    cache: MemoryTileCache(),
    client: client,
  );

  /// The kit for [app]: settings in its local store and, outside demo
  /// mode, tiles cached on disk under the app support directory.
  factory MapTiles.forServices(AppServices app) {
    final root = app.paths?.root;
    final tiles = MapTiles(
      settings: MapTileSettingsStore.local(app.store),
      cache: root == null || app.demoMode
          ? MemoryTileCache()
          : DiskTileCache(Directory(p.join(root.path, cacheFolderName))),
    );
    tiles.settings.load();
    return tiles;
  }

  /// The folder under the app support directory that holds cached tiles.
  static const String cacheFolderName = 'tile_cache';

  static MapTiles? _fallback;

  /// The tile kit for [context]. See [MapTiles].
  static MapTiles of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<MapTilesScope>()
        ?.tiles;
    if (scope != null) return scope;
    final provided = _read<MapTiles>(context);
    if (provided != null) return provided;
    final app = _read<AppServices>(context);
    // The services build, own and close their kit.
    if (app != null) return app.mapTiles;
    return _fallback ??= MapTiles.memory();
  }

  static T? _read<T>(BuildContext context) {
    try {
      return Provider.of<T>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// Tile address, credit and on/off.
  final MapTileSettingsStore settings;

  /// Fetches and caches tiles; also gives [health].
  final TileFetcher fetcher;

  /// The flutter_map tile provider over [fetcher].
  late final CachedTileProvider provider;

  final bool _ownsClient;
  MapTileSettings? _last;

  /// The latest tile outcome.
  TileLoadHealth get health => fetcher.health;

  /// The tile cache.
  TileCache get cache => fetcher.cache;

  void _onSettings() {
    final next = settings.settings;
    if (_last?.urlTemplate != next.urlTemplate ||
        _last?.enabled != next.enabled) {
      health.reset();
    }
    _last = next;
  }

  /// Writes pending cache bookkeeping and releases the HTTP client.
  Future<void> dispose() async {
    settings.removeListener(_onSettings);
    await cache.flush();
    if (_ownsClient) fetcher.client.close();
  }
}

/// Gives the maps below it a specific [MapTiles], such as in tests.
class MapTilesScope extends InheritedWidget {
  /// Creates the scope.
  const MapTilesScope({super.key, required this.tiles, required super.child});

  /// The kit to use.
  final MapTiles tiles;

  @override
  bool updateShouldNotify(MapTilesScope oldWidget) => tiles != oldWidget.tiles;
}
