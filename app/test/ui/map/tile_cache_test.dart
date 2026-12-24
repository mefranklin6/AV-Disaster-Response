import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:av_disaster_response/ui/map/tile_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final DateTime t0 = DateTime.utc(2026, 3, 9, 10);

TileCacheEntry entry(String key, int size, {int minute = 0}) => TileCacheEntry(
  key: key,
  size: size,
  lastUsed: t0.add(Duration(minutes: minute)),
  staleAt: t0.add(const Duration(days: 7)),
);

Uint8List bytes(int n, [int fill = 1]) =>
    Uint8List.fromList(List.filled(n, fill));

void main() {
  group('LruTileIndex', () {
    test('keeps entries oldest first and counts bytes', () {
      final index = LruTileIndex()
        ..put(entry('a', 10))
        ..put(entry('b', 20))
        ..put(entry('c', 30));
      expect(index.totalBytes, 60);
      expect(index.length, 3);
      expect(index.entries.map((e) => e.key), ['a', 'b', 'c']);
    });

    test('a use moves an entry to the newest end', () {
      final index = LruTileIndex()
        ..put(entry('a', 10))
        ..put(entry('b', 20))
        ..put(entry('c', 30));
      final used = index.touch('a', t0.add(const Duration(hours: 1)));
      expect(used!.lastUsed, t0.add(const Duration(hours: 1)));
      expect(index.entries.map((e) => e.key), ['b', 'c', 'a']);
      expect(index.touch('missing', t0), isNull);
    });

    test('replacing an entry updates the total', () {
      final index = LruTileIndex()
        ..put(entry('a', 10))
        ..put(entry('a', 25));
      expect(index.totalBytes, 25);
      expect(index.length, 1);
    });

    test('evicts nothing while within the cap', () {
      final index = LruTileIndex()
        ..put(entry('a', 50))
        ..put(entry('b', 50));
      expect(index.evict(100), isEmpty);
      expect(index.totalBytes, 100);
    });

    test('evicts least recently used down to 90% of the cap', () {
      final index = LruTileIndex();
      for (var i = 0; i < 12; i++) {
        index.put(entry('t$i', 10, minute: i));
      }
      index.touch('t0', t0.add(const Duration(hours: 1)));
      // 120 bytes over a cap of 100: shrink to 90 or less, oldest first,
      // skipping t0 because it was just used.
      final removed = index.evict(100);
      expect(removed, ['t1', 't2', 't3']);
      expect(index.totalBytes, 90);
      expect(index['t0'], isNotNull);
    });

    test('round-trips through JSON and skips damaged entries', () {
      final index = LruTileIndex()
        ..put(entry('a', 10, minute: 1))
        ..put(entry('b', 20, minute: 2));
      final json = jsonDecode(jsonEncode(index.toJson())) as Map;
      (json['entries'] as List).add({'k': 'bad'});
      final back = LruTileIndex.fromJson(json);
      expect(back.entries.map((e) => e.key), ['a', 'b']);
      expect(back.totalBytes, 30);
      expect(LruTileIndex.fromJson('nonsense').length, 0);
    });

    test('rebuilds in last-use order', () {
      final index = LruTileIndex.fromEntries([
        entry('late', 1, minute: 9),
        entry('early', 1, minute: 1),
      ]);
      expect(index.entries.map((e) => e.key), ['early', 'late']);
    });
  });

  test('the cache key hides the tile address', () {
    final key = tileCacheKey('https://tiles.example.org/1/2/3.png?key=abc');
    expect(key, hasLength(64));
    expect(key, isNot(contains('abc')));
  });

  group('MemoryTileCache', () {
    test('stores, returns and evicts by size', () async {
      var now = t0;
      final cache = MemoryTileCache(maxBytes: 1000, now: () => now);
      final stale = t0.add(const Duration(days: 1));
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(minutes: 1));
        await cache.put('u$i', bytes: bytes(100), staleAt: stale);
      }
      expect(await cache.sizeBytes(), 1000);
      // Use u0 so it is kept.
      expect((await cache.get('u0'))!.bytes, hasLength(100));
      await cache.put('u10', bytes: bytes(100), staleAt: stale);
      expect(await cache.sizeBytes(), lessThanOrEqualTo(900));
      expect(await cache.get('u0'), isNotNull);
      expect(await cache.get('u1'), isNull, reason: 'oldest unused tile');
      expect(await cache.get('u10'), isNotNull);
    });

    test('skips a tile larger than a tenth of the cap', () async {
      final cache = MemoryTileCache(maxBytes: 1000);
      await cache.put('big', bytes: bytes(101), staleAt: t0);
      expect(await cache.get('big'), isNull);
    });

    test('"not modified" refreshes freshness and keeps the bytes', () async {
      final cache = MemoryTileCache(maxBytes: 1000, now: () => t0);
      await cache.put('u', bytes: bytes(10, 7), staleAt: t0, etag: '"v1"');
      final later = t0.add(const Duration(days: 2));
      await cache.put('u', staleAt: later);
      final tile = (await cache.get('u'))!;
      expect(tile.bytes.first, 7);
      expect(tile.entry.staleAt, later);
      expect(tile.entry.etag, '"v1"');
      // Without a cached copy, "not modified" stores nothing.
      await cache.put('other', staleAt: later);
      expect(await cache.get('other'), isNull);
    });

    test('clear deletes everything', () async {
      final cache = MemoryTileCache(maxBytes: 1000);
      await cache.put('u', bytes: bytes(10), staleAt: t0);
      await cache.clear();
      expect(await cache.sizeBytes(), 0);
      expect(await cache.get('u'), isNull);
    });
  });

  group('DiskTileCache', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('adr-tile-cache-test');
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('keeps tiles and their freshness across restarts', () async {
      final stale = t0.add(const Duration(days: 3));
      final first = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      await first.put(
        'https://t/1/2/3.png',
        bytes: bytes(50, 3),
        staleAt: stale,
      );
      await first.flush();

      final second = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      final tile = (await second.get('https://t/1/2/3.png'))!;
      expect(tile.bytes, bytes(50, 3));
      expect(tile.entry.staleAt, stale);
      expect(await second.sizeBytes(), 50);
      // Files are named by hash: the address is not on disk.
      final names = [
        for (final f in Directory(p.join(dir.path, 'tiles')).listSync())
          p.basename(f.path),
      ];
      expect(names.single, '${tileCacheKey('https://t/1/2/3.png')}.tile');
      final index = File(p.join(dir.path, 'index.json')).readAsStringSync();
      expect(index, isNot(contains('https://t')));
    });

    test('evicts files over the cap', () async {
      var now = t0;
      final cache = DiskTileCache(dir, maxBytes: 1000, now: () => now);
      for (var i = 0; i < 12; i++) {
        now = now.add(const Duration(minutes: 1));
        await cache.put('u$i', bytes: bytes(100), staleAt: t0);
      }
      expect(await cache.sizeBytes(), lessThanOrEqualTo(1000));
      final files = Directory(p.join(dir.path, 'tiles')).listSync();
      expect(files.length, cache.index.length);
      expect(await cache.get('u0'), isNull);
      expect(await cache.get('u11'), isNotNull);
    });

    test('a lost index is rebuilt from the files, as stale', () async {
      final cache = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      await cache.put(
        'u',
        bytes: bytes(10),
        staleAt: t0.add(const Duration(days: 9)),
      );
      await cache.flush();
      File(p.join(dir.path, 'index.json')).writeAsStringSync('{broken');

      final again = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      final tile = (await again.get('u'))!;
      expect(tile.bytes, hasLength(10));
      expect(tile.entry.isStaleAt(t0), isTrue);
    });

    test('remove deletes one tile and its file', () async {
      final cache = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      await cache.put('u', bytes: bytes(10), staleAt: t0);
      await cache.put('v', bytes: bytes(20), staleAt: t0);
      await cache.remove('u');
      await cache.remove('not there');
      expect(await cache.get('u'), isNull);
      expect(await cache.sizeBytes(), 20);
      expect(Directory(p.join(dir.path, 'tiles')).listSync(), hasLength(1));
    });

    test('clear removes the files', () async {
      final cache = DiskTileCache(dir, maxBytes: 10000, now: () => t0);
      await cache.put('u', bytes: bytes(10), staleAt: t0);
      await cache.clear();
      expect(await cache.sizeBytes(), 0);
      expect(Directory(p.join(dir.path, 'tiles')).listSync(), isEmpty);
    });
  });
}
