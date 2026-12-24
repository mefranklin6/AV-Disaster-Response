import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// One cached tile's bookkeeping. The tile address itself is not kept:
/// [key] is its SHA-256, so an address that carries a key is not written
/// to disk in plain text.
@immutable
class TileCacheEntry {
  /// Creates an entry.
  const TileCacheEntry({
    required this.key,
    required this.size,
    required this.lastUsed,
    required this.staleAt,
    this.etag,
    this.lastModified,
  });

  /// Decodes an entry written by [toJson], or returns null when it is
  /// damaged.
  static TileCacheEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['k'];
    final size = json['s'];
    final used = json['u'];
    final stale = json['x'];
    final etag = json['e'];
    final modified = json['m'];
    if (key is! String || size is! int || used is! int || stale is! int) {
      return null;
    }
    return TileCacheEntry(
      key: key,
      size: size,
      lastUsed: DateTime.fromMillisecondsSinceEpoch(used, isUtc: true),
      staleAt: DateTime.fromMillisecondsSinceEpoch(stale, isUtc: true),
      etag: etag is String ? etag : null,
      lastModified: modified is String ? modified : null,
    );
  }

  /// SHA-256 of the tile address, in hex.
  final String key;

  /// Size of the image in bytes.
  final int size;

  /// When the tile was last shown or stored (UTC).
  final DateTime lastUsed;

  /// When the tile must be checked with the server again (UTC).
  final DateTime staleAt;

  /// The server's `ETag`, for `If-None-Match`.
  final String? etag;

  /// The server's `Last-Modified`, for `If-Modified-Since`.
  final String? lastModified;

  /// Whether the tile must be checked with the server at [now].
  bool isStaleAt(DateTime now) => !now.toUtc().isBefore(staleAt);

  /// Returns a copy with the given fields replaced.
  TileCacheEntry copyWith({
    int? size,
    DateTime? lastUsed,
    DateTime? staleAt,
    String? etag,
    String? lastModified,
  }) => TileCacheEntry(
    key: key,
    size: size ?? this.size,
    lastUsed: lastUsed ?? this.lastUsed,
    staleAt: staleAt ?? this.staleAt,
    etag: etag ?? this.etag,
    lastModified: lastModified ?? this.lastModified,
  );

  /// Encodes the entry compactly for the index file.
  Map<String, Object?> toJson() => {
    'k': key,
    's': size,
    'u': lastUsed.millisecondsSinceEpoch,
    'x': staleAt.millisecondsSinceEpoch,
    'e': ?etag,
    'm': ?lastModified,
  };
}

/// A cached tile: its image bytes and bookkeeping.
@immutable
class CachedTile {
  /// Creates a cached tile.
  const CachedTile(this.bytes, this.entry);

  /// The image as downloaded.
  final Uint8List bytes;

  /// The bookkeeping.
  final TileCacheEntry entry;
}

/// The cache key for a tile address.
String tileCacheKey(String url) => sha256.convert(utf8.encode(url)).toString();

/// Least-recently-used bookkeeping for cached tiles, with a size cap.
///
/// Entries are kept oldest first; using or storing a tile moves it to the
/// end. When the total passes the cap, the oldest entries go until the
/// total is at [evictTo] of the cap, so the cache does not evict on every
/// new tile.
class LruTileIndex {
  /// Creates an empty index.
  LruTileIndex();

  /// Rebuilds an index from [entries] in any order, oldest use first.
  factory LruTileIndex.fromEntries(Iterable<TileCacheEntry> entries) {
    final sorted = entries.toList()
      ..sort((a, b) => a.lastUsed.compareTo(b.lastUsed));
    final index = LruTileIndex();
    for (final e in sorted) {
      index.put(e);
    }
    return index;
  }

  /// Decodes an index written by [toJson]; damaged entries are skipped.
  factory LruTileIndex.fromJson(Object? json) {
    final list = json is Map ? json['entries'] : null;
    return LruTileIndex.fromEntries([
      if (list is List)
        for (final item in list) ?TileCacheEntry.fromJson(item),
    ]);
  }

  /// The share of the cap the cache shrinks to when it is over the cap.
  static const double evictTo = 0.9;

  final LinkedHashMap<String, TileCacheEntry> _entries = LinkedHashMap();
  int _total = 0;

  /// The bytes of every tile in the index.
  int get totalBytes => _total;

  /// The number of tiles.
  int get length => _entries.length;

  /// The entries, least recently used first.
  Iterable<TileCacheEntry> get entries => _entries.values;

  /// The entry for [key], without counting it as a use.
  TileCacheEntry? operator [](String key) => _entries[key];

  /// Adds or replaces [entry] as the most recently used.
  void put(TileCacheEntry entry) {
    remove(entry.key);
    _entries[entry.key] = entry;
    _total += entry.size;
  }

  /// Marks [key] as used at [now]. Returns the updated entry, or null.
  TileCacheEntry? touch(String key, DateTime now) {
    final e = _entries.remove(key);
    if (e == null) return null;
    final used = e.copyWith(lastUsed: now.toUtc());
    _entries[key] = used;
    return used;
  }

  /// Removes [key]. Returns its entry, or null.
  TileCacheEntry? remove(String key) {
    final e = _entries.remove(key);
    if (e != null) _total -= e.size;
    return e;
  }

  /// Removes the least recently used entries until the total is at most
  /// [evictTo] of [maxBytes], and returns their keys oldest first. Returns
  /// nothing while the total is within [maxBytes].
  List<String> evict(int maxBytes) {
    if (_total <= maxBytes) return const [];
    final goal = (maxBytes * evictTo).floor();
    final removed = <String>[];
    while (_total > goal && _entries.isNotEmpty) {
      final oldest = _entries.keys.first;
      remove(oldest);
      removed.add(oldest);
    }
    return removed;
  }

  /// Removes everything.
  void clear() {
    _entries.clear();
    _total = 0;
  }

  /// Encodes the index.
  Map<String, Object?> toJson() => {
    'version': 1,
    'entries': [for (final e in _entries.values) e.toJson()],
  };
}

/// Stores downloaded tiles so the map works offline and does not ask the
/// tile server again for tiles it already has.
abstract interface class TileCache {
  /// The size cap in bytes.
  int get maxBytes;

  /// The cached tile for [url], counting it as a use, or null.
  Future<CachedTile?> get(String url);

  /// Stores [bytes] for [url] with its freshness. Without [bytes] (the
  /// server answered "not modified") only the freshness of an existing
  /// tile is updated.
  Future<void> put(
    String url, {
    Uint8List? bytes,
    required DateTime staleAt,
    String? etag,
    String? lastModified,
  });

  /// Forgets the tile for [url], if there is one.
  Future<void> remove(String url);

  /// The bytes in use.
  Future<int> sizeBytes();

  /// Deletes every cached tile.
  Future<void> clear();

  /// Writes any pending bookkeeping.
  Future<void> flush();
}

/// The LRU logic shared by [MemoryTileCache] and [DiskTileCache].
abstract class _LruTileCache implements TileCache {
  _LruTileCache({required this.maxBytes, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  @override
  final int maxBytes;
  final DateTime Function() _now;
  LruTileIndex _index = LruTileIndex();

  Future<void> get _ready;
  Future<Uint8List?> _read(String key);
  Future<void> _write(String key, Uint8List bytes);
  Future<void> _delete(String key);
  void _changed() {}

  @override
  Future<CachedTile?> get(String url) async {
    await _ready;
    final key = tileCacheKey(url);
    final entry = _index.touch(key, _now());
    if (entry == null) return null;
    final bytes = await _read(key);
    if (bytes == null) {
      _index.remove(key);
      _changed();
      return null;
    }
    return CachedTile(bytes, entry);
  }

  @override
  Future<void> put(
    String url, {
    Uint8List? bytes,
    required DateTime staleAt,
    String? etag,
    String? lastModified,
  }) async {
    await _ready;
    final key = tileCacheKey(url);
    final now = _now().toUtc();
    if (bytes == null) {
      final existing = _index[key];
      if (existing == null) return;
      _index.put(
        existing.copyWith(
          lastUsed: now,
          staleAt: staleAt.toUtc(),
          etag: etag,
          lastModified: lastModified,
        ),
      );
      _changed();
      return;
    }
    // A tile bigger than a tenth of the cap is not worth keeping.
    if (bytes.length > maxBytes ~/ 10) return;
    await _write(key, bytes);
    _index.put(
      TileCacheEntry(
        key: key,
        size: bytes.length,
        lastUsed: now,
        staleAt: staleAt.toUtc(),
        etag: etag,
        lastModified: lastModified,
      ),
    );
    for (final old in _index.evict(maxBytes)) {
      await _delete(old);
    }
    _changed();
  }

  @override
  Future<void> remove(String url) async {
    await _ready;
    final key = tileCacheKey(url);
    if (_index.remove(key) == null) return;
    await _delete(key);
    _changed();
  }

  @override
  Future<int> sizeBytes() async {
    await _ready;
    return _index.totalBytes;
  }
}

/// A [TileCache] in memory, for demo mode and tests: nothing is written to
/// disk.
class MemoryTileCache extends _LruTileCache {
  /// Creates a cache capped at [maxBytes] (50 MB by default).
  MemoryTileCache({super.maxBytes = 50 * 1024 * 1024, super.now});

  final Map<String, Uint8List> _bytes = {};

  /// The LRU bookkeeping, for tests.
  @visibleForTesting
  LruTileIndex get index => _index;

  @override
  Future<void> get _ready => Future.value();

  @override
  Future<Uint8List?> _read(String key) async => _bytes[key];

  @override
  Future<void> _write(String key, Uint8List bytes) async => _bytes[key] = bytes;

  @override
  Future<void> _delete(String key) async => _bytes.remove(key);

  @override
  Future<void> clear() async {
    _bytes.clear();
    _index.clear();
  }

  @override
  Future<void> flush() async {}
}

/// A [TileCache] in a folder under the app support directory.
///
/// Each tile is a file named by the SHA-256 of its address; `index.json`
/// keeps sizes, last use and freshness. The index is written after every
/// [flushEvery] changes, on [flush], and never on a timer. A missing or
/// damaged index is rebuilt from the files (each then counts as stale, so
/// it is checked with the server before it is trusted again).
class DiskTileCache extends _LruTileCache {
  /// Creates a cache in [directory] capped at [maxBytes] (200 MB by
  /// default).
  DiskTileCache(
    this.directory, {
    super.maxBytes = 200 * 1024 * 1024,
    super.now,
    this.flushEvery = 25,
  });

  /// The cache folder.
  final Directory directory;

  /// How many changes go between index writes.
  final int flushEvery;

  late final Future<void> _loaded = _load();
  int _pending = 0;
  Future<void> _writing = Future.value();

  Directory get _tiles => Directory(p.join(directory.path, 'tiles'));
  File get _indexFile => File(p.join(directory.path, 'index.json'));
  File _tileFile(String key) => File(p.join(_tiles.path, '$key.tile'));

  /// The LRU bookkeeping, for tests.
  @visibleForTesting
  LruTileIndex get index => _index;

  @override
  Future<void> get _ready => _loaded;

  Future<void> _load() async {
    try {
      await _tiles.create(recursive: true);
    } on FileSystemException {
      return;
    }
    LruTileIndex? saved;
    try {
      if (await _indexFile.exists()) {
        saved = LruTileIndex.fromJson(
          jsonDecode(await _indexFile.readAsString()),
        );
      }
    } on Object {
      saved = null;
    }
    // Reconcile with the files on disk: drop entries whose file is gone,
    // and adopt files the index does not know as stale.
    final files = <String, File>{};
    try {
      await for (final f in _tiles.list()) {
        if (f is File && f.path.endsWith('.tile')) {
          files[p.basenameWithoutExtension(f.path)] = f;
        }
      }
    } on FileSystemException {
      // An unreadable folder: start empty.
    }
    final entries = <TileCacheEntry>[];
    for (final MapEntry(:key, value: file) in files.entries) {
      final known = saved?[key];
      if (known != null) {
        entries.add(known);
        continue;
      }
      try {
        final stat = await file.stat();
        entries.add(
          TileCacheEntry(
            key: key,
            size: stat.size,
            lastUsed: stat.modified.toUtc(),
            staleAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          ),
        );
      } on FileSystemException {
        // Skip a file that vanished.
      }
    }
    _index = LruTileIndex.fromEntries(entries);
    for (final old in _index.evict(maxBytes)) {
      await _delete(old);
    }
  }

  @override
  Future<Uint8List?> _read(String key) async {
    try {
      return await _tileFile(key).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> _write(String key, Uint8List bytes) async {
    final file = _tileFile(key);
    final temp = File('${file.path}.part');
    await temp.writeAsBytes(bytes, flush: false);
    await temp.rename(file.path);
  }

  @override
  Future<void> _delete(String key) async {
    try {
      await _tileFile(key).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  @override
  void _changed() {
    if (++_pending >= flushEvery) unawaited(flush());
  }

  @override
  Future<void> flush() {
    _pending = 0;
    return _writing = _writing.then((_) async {
      await _loaded;
      try {
        final temp = File('${_indexFile.path}.part');
        await temp.writeAsString(jsonEncode(_index.toJson()));
        await temp.rename(_indexFile.path);
      } on FileSystemException {
        // The next flush tries again; the files are still usable.
      }
    });
  }

  @override
  Future<void> clear() async {
    await _loaded;
    _index.clear();
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
      await _tiles.create(recursive: true);
    } on FileSystemException {
      // Leave what could not be removed; the index is empty either way.
    }
    await flush();
  }
}
