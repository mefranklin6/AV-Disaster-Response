import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:adr_core/adr_core.dart' show adrUserAgent;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;

import 'tile_cache.dart';
import 'tile_freshness.dart';
import 'tile_settings.dart' show isOsmTileServer;

/// How the tile server has been answering lately.
enum TileStatus {
  /// No tile asked for yet.
  waiting,

  /// Tiles are arriving from the server or a fresh cache.
  ok,

  /// The server cannot be reached; saved tiles are shown.
  fromCache,

  /// The server cannot be reached and there is no saved tile.
  unavailable,
}

/// The latest tile outcome, for the map's short note. It changes (and
/// notifies) only when the status changes.
///
/// While the server cannot be reached, a missing tile
/// ([TileStatus.unavailable]) outranks a saved one
/// ([TileStatus.fromCache]), so the note does not flip between the two as
/// tiles load. Only an answer from the server ([TileStatus.ok]) clears a
/// failure.
class TileLoadHealth extends ChangeNotifier {
  TileStatus _status = TileStatus.waiting;

  /// The latest outcome.
  TileStatus get status => _status;

  /// Records an outcome.
  void report(TileStatus status) {
    if (status == TileStatus.fromCache && _status == TileStatus.unavailable) {
      return;
    }
    if (status == _status) return;
    _status = status;
    notifyListeners();
  }

  /// Records a tile served from a fresh cache copy. It says nothing about
  /// the server, so it only moves [TileStatus.waiting] to
  /// [TileStatus.ok].
  void reportFreshCopy() {
    if (_status == TileStatus.waiting) report(TileStatus.ok);
  }

  /// Back to [TileStatus.waiting], such as after the tile address changed.
  void reset() => report(TileStatus.waiting);
}

/// A tile could not be loaded from the server or the cache.
class TileUnavailableException implements Exception {
  /// Creates the exception.
  const TileUnavailableException(this.reason);

  /// What went wrong, without the tile address.
  final String reason;

  @override
  String toString() => 'Map tile unavailable: $reason';
}

/// Fetches tile images: from the cache while fresh, else from the server
/// (with `If-None-Match` / `If-Modified-Since` when a stale copy exists),
/// and from a stale copy when the server cannot be reached.
///
/// Only the tiles the map asks for are fetched: nothing is downloaded
/// ahead (OpenStreetMap tile policy). At most [maxConcurrent] requests run
/// at once. Every request carries [userAgent].
class TileFetcher {
  /// Creates a fetcher.
  TileFetcher({
    required this.client,
    required this.cache,
    required this.health,
    this.userAgent = adrUserAgent,
    this.maxConcurrent = 4,
    this.timeout = const Duration(seconds: 20),
    this.staleWhenOffline = _staleAllowed,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static bool _staleAllowed(String url) => !isOsmTileServer(url);

  /// Whether a saved tile from [url] may be shown after its cache lifetime
  /// when the server cannot be reached. By default not for the
  /// OpenStreetMap Foundation's servers, whose tile policy forbids offline
  /// use; the map then shows building outlines only.
  final bool Function(String url) staleWhenOffline;

  /// The HTTP client. Requests are GET only.
  final http.Client client;

  /// Where tiles are kept.
  final TileCache cache;

  /// Receives each outcome.
  final TileLoadHealth health;

  /// The identifying User-Agent the tile policy asks for.
  final String userAgent;

  /// The most requests in flight.
  final int maxConcurrent;

  /// How long one request may take.
  final Duration timeout;

  final DateTime Function() _now;
  int _running = 0;
  final Queue<Completer<void>> _queue = Queue();

  Future<void> _acquire() async {
    if (_running < maxConcurrent) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _queue.add(c);
    await c.future;
  }

  void _release() {
    if (_queue.isNotEmpty) {
      _queue.removeFirst().complete();
    } else {
      _running--;
    }
  }

  /// The image bytes for [url].
  ///
  /// Throws [TileUnavailableException] when neither the server nor the
  /// cache has the tile.
  Future<Uint8List> fetch(String url) async {
    CachedTile? cached;
    try {
      cached = await cache.get(url);
    } on Object {
      cached = null;
    }
    final now = _now();
    if (cached != null && !cached.entry.isStaleAt(now)) {
      health.reportFreshCopy();
      return cached.bytes;
    }

    // A stale copy that may not be shown offline is still used for a
    // conditional request.
    final fallback = cached != null && staleWhenOffline(url) ? cached : null;

    await _acquire();
    http.Response response;
    try {
      // Redirects are not followed: one could move the request to plain
      // http or to another host. A 3xx answer counts as unavailable.
      final request = http.Request('GET', Uri.parse(url))
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent;
      if (cached?.entry.etag case final etag?) {
        request.headers['If-None-Match'] = etag;
      }
      if (cached?.entry.lastModified case final modified?) {
        request.headers['If-Modified-Since'] = modified;
      }
      response = await http.Response.fromStream(
        await client.send(request).timeout(timeout),
      ).timeout(timeout);
    } on Object {
      return _offline(fallback, 'The tile server could not be reached.');
    } finally {
      _release();
    }

    final freshness = TileFreshness.fromHeaders(response.headers, _now());
    if (response.statusCode == 304 && cached != null) {
      if (freshness.store) {
        await _put(
          url,
          null,
          freshness,
          response.headers['etag'] ?? cached.entry.etag,
          response.headers['last-modified'] ?? cached.entry.lastModified,
        );
      }
      health.report(TileStatus.ok);
      return cached.bytes;
    }
    if (response.statusCode == 200 && !_isImage(response)) {
      // Such as a network sign-in page answering for the tile server: never
      // keep it, and keep showing the saved tile if there is one.
      return _offline(fallback, 'The tile server did not send an image.');
    }
    if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
      if (freshness.store) {
        await _put(
          url,
          response.bodyBytes,
          freshness,
          response.headers['etag'],
          response.headers['last-modified'],
        );
      }
      health.report(TileStatus.ok);
      return response.bodyBytes;
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      return _offline(
        fallback,
        'The tile server redirected the request (status '
        '${response.statusCode}). Redirects are not followed.',
      );
    }
    return _offline(
      fallback,
      'The tile server answered with status ${response.statusCode}.',
    );
  }

  static bool _isImage(http.Response response) {
    final type = response.headers['content-type']?.trim().toLowerCase();
    return type == null ||
        type.isEmpty ||
        type.startsWith('image/') ||
        type.startsWith('application/octet-stream');
  }

  /// Forgets the saved copy of [url], such as when it cannot be decoded.
  Future<void> discard(String url) async {
    try {
      await cache.remove(url);
    } on Object {
      // Nothing more to do; it is replaced when the tile is next fetched.
    }
  }

  Future<void> _put(
    String url,
    Uint8List? bytes,
    TileFreshness freshness,
    String? etag,
    String? lastModified,
  ) async {
    try {
      await cache.put(
        url,
        bytes: bytes,
        staleAt: freshness.staleAt,
        etag: etag,
        lastModified: lastModified,
      );
    } on Object {
      // A full or locked disk: the tile still shows, uncached.
    }
  }

  Uint8List _offline(CachedTile? cached, String reason) {
    if (cached != null) {
      health.report(TileStatus.fromCache);
      return cached.bytes;
    }
    health.report(TileStatus.unavailable);
    throw TileUnavailableException(reason);
  }
}

/// A flutter_map [TileProvider] over a [TileFetcher].
///
/// It may be shared by several maps: [dispose] does nothing, because the
/// map kit owns the fetcher and its HTTP client.
class CachedTileProvider extends TileProvider {
  /// Creates a provider.
  CachedTileProvider(this.fetcher)
    : super(headers: {'User-Agent': fetcher.userAgent});

  /// Fetches and caches the tiles.
  final TileFetcher fetcher;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      CachedTileImage(getTileUrl(coordinates, options), fetcher);

  @override
  void dispose() {}
}

/// The image for one tile.
@immutable
class CachedTileImage extends ImageProvider<CachedTileImage> {
  /// Creates the image for [url].
  const CachedTileImage(this.url, this.fetcher);

  /// The tile address.
  final String url;

  /// Fetches the bytes.
  final TileFetcher fetcher;

  @override
  Future<CachedTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    CachedTileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(key, decode),
    scale: 1,
    debugLabel: 'map tile',
  );

  Future<ui.Codec> _load(
    CachedTileImage key,
    ImageDecoderCallback decode,
  ) async {
    Uint8List bytes;
    try {
      bytes = await fetcher.fetch(url);
    } on TileUnavailableException {
      // Draw nothing: the map's plain background and building outlines
      // show through, and the map's note says tiles are missing. Failing
      // the image instead would log an error for every tile while offline.
      // The image cache forgets the blank, so the tile is asked for again
      // the next time the map needs it.
      _forget(key);
      bytes = blankTilePng;
    }
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } on Object {
      // A damaged or non-image tile: drop it from the tile cache too, so
      // it is downloaded again rather than failing until it goes stale.
      _forget(key);
      await fetcher.discard(url);
      return decode(await ui.ImmutableBuffer.fromUint8List(blankTilePng));
    }
  }

  static void _forget(CachedTileImage key) =>
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));

  @override
  bool operator ==(Object other) =>
      other is CachedTileImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// A 1x1 transparent PNG, drawn in place of a tile that cannot be loaded.
final Uint8List blankTilePng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
