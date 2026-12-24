import 'dart:io';
import 'dart:typed_data';

import 'package:adr_core/adr_core.dart' show adrUserAgent;
import 'package:av_disaster_response/ui/map/cached_tile_provider.dart';
import 'package:av_disaster_response/ui/map/tile_cache.dart';
import 'package:av_disaster_response/ui/map/tile_freshness.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final DateTime t0 = DateTime.utc(2026, 3, 9, 10);
const String url = 'https://tiles.example.org/16/100/200.png';

void main() {
  group('TileFreshness', () {
    TileFreshness of(Map<String, String> h) => TileFreshness.fromHeaders(h, t0);

    test('max-age less Age', () {
      final f = of({'cache-control': 'public, max-age=3600', 'age': '600'});
      expect(f.store, isTrue);
      expect(f.staleAt, t0.add(const Duration(seconds: 3000)));
    });

    test('max-age wins over Expires', () {
      final f = of({
        'cache-control': 'max-age=60',
        'expires': HttpDate.format(t0.add(const Duration(days: 1))),
      });
      expect(f.staleAt, t0.add(const Duration(seconds: 60)));
    });

    test('Expires measured against the server Date', () {
      final serverNow = t0.subtract(const Duration(hours: 5));
      final f = of({
        'date': HttpDate.format(serverNow),
        'expires': HttpDate.format(serverNow.add(const Duration(hours: 2))),
      });
      expect(f.staleAt, t0.add(const Duration(hours: 2)));
    });

    test('an invalid or past Expires is already stale', () {
      expect(of({'expires': 'soon'}).staleAt, t0);
      expect(
        of({'expires': HttpDate.format(t0.subtract(const Duration(hours: 1)))})
            .staleAt,
        t0,
      );
    });

    test('no-store is not kept; no-cache is kept but checked', () {
      expect(of({'cache-control': 'no-store'}).store, isFalse);
      final f = of({'cache-control': 'no-cache'});
      expect(f.store, isTrue);
      expect(f.staleAt, t0);
    });

    test('without headers a tile is fresh for a week', () {
      expect(of({}).staleAt, t0.add(const Duration(days: 7)));
    });
  });

  group('TileFetcher', () {
    late List<http.BaseRequest> requests;
    late MemoryTileCache cache;
    late TileLoadHealth health;
    var now = t0;

    TileFetcher fetcher(Future<http.Response> Function(http.Request) handler) =>
        TileFetcher(
          client: MockClient((r) {
            requests.add(r);
            return handler(r);
          }),
          cache: cache,
          health: health,
          now: () => now,
        );

    setUp(() {
      requests = [];
      now = t0;
      cache = MemoryTileCache(now: () => now);
      health = TileLoadHealth();
    });

    test('asks once with the app User-Agent, then serves the cache', () async {
      final f = fetcher(
        (_) async => http.Response.bytes(
          [1, 2, 3],
          200,
          headers: {'cache-control': 'max-age=3600', 'etag': '"v1"'},
        ),
      );
      expect(await f.fetch(url), [1, 2, 3]);
      expect(requests.single.method, 'GET');
      expect(requests.single.headers['User-Agent'], adrUserAgent);
      expect(health.status, TileStatus.ok);

      now = t0.add(const Duration(minutes: 30));
      expect(await f.fetch(url), [1, 2, 3]);
      expect(requests, hasLength(1), reason: 'fresh copy, no request');
    });

    test(
      'checks a stale tile with If-None-Match and keeps it on 304',
      () async {
        await cache.put(
          url,
          bytes: Uint8List.fromList([9]),
          staleAt: t0,
          etag: '"v1"',
          lastModified: 'Mon, 09 Mar 2026 09:00:00 GMT',
        );
        final f = fetcher(
          (_) async =>
              http.Response('', 304, headers: {'cache-control': 'max-age=60'}),
        );
        expect(await f.fetch(url), [9]);
        expect(requests.single.headers['If-None-Match'], '"v1"');
        expect(
          requests.single.headers['If-Modified-Since'],
          'Mon, 09 Mar 2026 09:00:00 GMT',
        );
        final entry = (await cache.get(url))!.entry;
        expect(entry.staleAt, t0.add(const Duration(seconds: 60)));
      },
    );

    test('offline with a saved tile: shows it and says so', () async {
      await cache.put(url, bytes: Uint8List.fromList([5]), staleAt: t0);
      final f = fetcher((_) async => throw const SocketException('offline'));
      expect(await f.fetch(url), [5]);
      expect(health.status, TileStatus.fromCache);
    });

    test('OpenStreetMap tiles are never shown past their lifetime', () async {
      // The OpenStreetMap tile policy forbids offline use.
      const osm = 'https://tile.openstreetmap.org/16/100/200.png';
      await cache.put(
        osm,
        bytes: Uint8List.fromList([5]),
        staleAt: t0,
        etag: '"v1"',
      );
      final f = fetcher((_) async => throw const SocketException('offline'));
      await expectLater(f.fetch(osm), throwsA(isA<TileUnavailableException>()));
      expect(health.status, TileStatus.unavailable);
      // It is still used to ask the server whether it changed.
      expect(requests.single.headers['If-None-Match'], '"v1"');

      // Within its lifetime it shows without a request.
      await cache.put(
        osm,
        bytes: Uint8List.fromList([6]),
        staleAt: t0.add(const Duration(hours: 1)),
      );
      expect(await f.fetch(osm), [6]);
      expect(requests, hasLength(1));
    });

    test('offline without a saved tile: fails and says so', () async {
      final f = fetcher((_) async => throw const SocketException('offline'));
      await expectLater(f.fetch(url), throwsA(isA<TileUnavailableException>()));
      expect(health.status, TileStatus.unavailable);
    });

    test('a server error with no saved tile is unavailable', () async {
      final f = fetcher((_) async => http.Response('busy', 503));
      await expectLater(
        f.fetch(url),
        throwsA(
          isA<TileUnavailableException>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('503'), isNot(contains('tiles.example.org'))),
          ),
        ),
      );
    });

    test('a redirect is not followed and counts as unavailable', () async {
      final f = fetcher(
        (_) async => http.Response(
          '',
          302,
          headers: {'location': 'http://elsewhere.example.org/tile.png'},
        ),
      );
      await expectLater(
        f.fetch(url),
        throwsA(
          isA<TileUnavailableException>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('302'), isNot(contains('elsewhere'))),
          ),
        ),
      );
      expect(requests.single.followRedirects, isFalse);
      expect(health.status, TileStatus.unavailable);
    });

    test('no-store tiles are shown but not saved', () async {
      final f = fetcher(
        (_) async => http.Response.bytes(
          [1],
          200,
          headers: {'cache-control': 'no-store'},
        ),
      );
      expect(await f.fetch(url), [1]);
      expect(await cache.get(url), isNull);
    });

    test(
      'a missing tile outranks a saved one until the server answers',
      () async {
        // The note under the map must not flip between "saved tiles" and
        // "could not be loaded" as tiles load while offline.
        await cache.put(
          '$url?fresh',
          bytes: Uint8List.fromList([1]),
          staleAt: t0.add(const Duration(days: 1)),
        );
        await cache.put(
          '$url?stale',
          bytes: Uint8List.fromList([2]),
          staleAt: t0,
        );
        var online = false;
        final f = fetcher((_) async {
          if (!online) throw const SocketException('offline');
          return http.Response.bytes([3], 200);
        });
        var changes = 0;
        health.addListener(() => changes++);
        await expectLater(
          f.fetch(url),
          throwsA(isA<TileUnavailableException>()),
        );
        expect(health.status, TileStatus.unavailable);
        expect(await f.fetch('$url?stale'), [2]);
        expect(health.status, TileStatus.unavailable);
        expect(await f.fetch('$url?fresh'), [1]);
        expect(
          health.status,
          TileStatus.unavailable,
          reason: 'a fresh copy says nothing about the server',
        );
        expect(changes, 1);
        online = true;
        expect(await f.fetch(url), [3]);
        expect(health.status, TileStatus.ok);
      },
    );

    test('a fresh copy before any request counts as working', () async {
      await cache.put(
        url,
        bytes: Uint8List.fromList([1]),
        staleAt: t0.add(const Duration(days: 1)),
      );
      final f = fetcher((_) async => throw const SocketException('offline'));
      expect(await f.fetch(url), [1]);
      expect(health.status, TileStatus.ok);
      expect(requests, isEmpty);
    });

    test('a web page instead of an image is never saved', () async {
      // Such as a network sign-in page answering for every address.
      final f = fetcher(
        (_) async => http.Response(
          '<html>Sign in</html>',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      );
      await expectLater(f.fetch(url), throwsA(isA<TileUnavailableException>()));
      expect(await cache.get(url), isNull);
      expect(health.status, TileStatus.unavailable);

      // With a saved copy, the saved copy shows.
      await cache.put(url, bytes: Uint8List.fromList([7]), staleAt: t0);
      expect(await f.fetch(url), [7]);
      expect((await cache.get(url))!.bytes, [7]);
    });

    test('image and untyped answers are saved', () async {
      final f = fetcher(
        (r) async => http.Response.bytes(
          [1],
          200,
          headers: r.url.query == 'typed' ? {'content-type': 'image/png'} : {},
        ),
      );
      expect(await f.fetch('$url?typed'), [1]);
      expect(await f.fetch('$url?untyped'), [1]);
      expect(await cache.get('$url?typed'), isNotNull);
      expect(await cache.get('$url?untyped'), isNotNull);
    });

    test('discard forgets a damaged tile', () async {
      await cache.put(url, bytes: Uint8List.fromList([7]), staleAt: t0);
      final f = fetcher((_) async => http.Response.bytes([1], 200));
      await f.discard(url);
      expect(await cache.get(url), isNull);
      expect(await cache.sizeBytes(), 0);
    });

    test('runs at most four requests at once', () async {
      var running = 0;
      var most = 0;
      final f = fetcher((_) async {
        running++;
        if (running > most) most = running;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        running--;
        return http.Response.bytes([1], 200);
      });
      await Future.wait([for (var i = 0; i < 10; i++) f.fetch('$url?$i')]);
      expect(requests, hasLength(10));
      expect(most, lessThanOrEqualTo(4));
    });
  });
}
