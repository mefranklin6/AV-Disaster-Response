import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/ui/map/tile_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tile address validation', () {
    test('accepts the OpenStreetMap default and common templates', () {
      expect(tileUrlTemplateProblem(MapTileSettings.osmUrlTemplate), isNull);
      expect(
        tileUrlTemplateProblem(
          'https://{s}.tiles.example.org/{z}/{x}/{y}{r}.png',
        ),
        isNull,
      );
      expect(
        tileUrlTemplateProblem(
          'https://tiles.example.org/{z}/{x}/{y}.png?style=light&lang=en',
        ),
        isNull,
      );
    });

    test('refuses keys and tokens: secrets never go in settings', () {
      for (final query in [
        'key=abc',
        'apikey=abc',
        'api_key=abc',
        'access_token=abc',
        'accessToken=abc',
        'token=abc',
        'style=x&subscription-key=abc',
      ]) {
        final problem = tileUrlTemplateProblem(
          'https://tiles.example.org/{z}/{x}/{y}.png?$query',
        );
        expect(problem, startsWith('Remove "'), reason: query);
        expect(problem, isNot(contains('abc')), reason: query);
      }
      expect(
        attributionUrlProblem('https://example.org/credits?token=abc'),
        startsWith('Remove "token" from the link.'),
      );
      for (final name in ['style', 'lang', 'monkey', 'keyboard', 'x']) {
        expect(looksLikeCredential(name), isFalse, reason: name);
      }
      // Saved settings that carry a key read as the defaults.
      expect(
        MapTileSettings.fromJson({
          'urlTemplate': 'https://t.example.org/{z}/{x}/{y}.png?apikey=abc',
          'attribution': '© Example',
        }),
        const MapTileSettings(),
      );
    });

    test('requires https', () {
      expect(
        tileUrlTemplateProblem('http://tiles.example.org/{z}/{x}/{y}.png'),
        'Use an address that starts with https://.',
      );
      expect(
        tileUrlTemplateProblem('ftp://tiles.example.org/{z}/{x}/{y}.png'),
        'Use an address that starts with https://.',
      );
    });

    test('requires {z}, {x} and {y}', () {
      expect(
        tileUrlTemplateProblem('https://tiles.example.org/{z}/{x}.png'),
        startsWith('Add {y}.'),
      );
      expect(
        tileUrlTemplateProblem('https://tiles.example.org/tile.png'),
        startsWith('Add {z}, {x}, {y}.'),
      );
    });

    test('rejects other problems in plain words', () {
      expect(tileUrlTemplateProblem(''), 'Enter a tile address.');
      expect(
        tileUrlTemplateProblem(' https://t.example.org/{z}/{x}/{y}.png'),
        'Remove the spaces before or after the address.',
      );
      expect(
        tileUrlTemplateProblem('https://t.example.org/{z}/{x}/{y} .png'),
        'Remove the spaces in the address.',
      );
      expect(
        tileUrlTemplateProblem('https://t.example.org/{z}/{x}/{y}/{apikey}'),
        startsWith('Unknown placeholder {apikey}.'),
      );
      expect(
        tileUrlTemplateProblem('https://user:pw@t.example.org/{z}/{x}/{y}.png'),
        'Remove the user name and password from the address.',
      );
      expect(
        tileUrlTemplateProblem('https:///{z}/{x}/{y}.png'),
        startsWith('Add the server name'),
      );
      expect(
        tileUrlTemplateProblem('https://t.example.org/{z/{x}/{y}.png'),
        isNotNull,
      );
    });

    test('credit and its link', () {
      expect(attributionProblem(''), startsWith('Enter the credit'));
      expect(attributionProblem('x' * 201), contains('200'));
      expect(attributionProblem('© Example'), isNull);
      expect(attributionUrlProblem(''), isNull);
      expect(attributionUrlProblem('https://example.org/credits'), isNull);
      expect(
        attributionUrlProblem('http://example.org/credits'),
        'Use an address that starts with https://.',
      );
      expect(
        attributionUrlProblem('not a link'),
        'This is not a valid web address.',
      );
    });
  });

  group('OpenStreetMap credit', () {
    test('OpenStreetMap tiles keep a credit naming OpenStreetMap', () {
      const renamed = MapTileSettings(attribution: 'Map data');
      expect(
        renamed.validate()['attribution'],
        'OpenStreetMap tiles need the credit "© OpenStreetMap contributors".',
      );
      expect(
        const MapTileSettings(
          attribution: 'Tiles © OpenStreetMap contributors, CC-BY-SA',
        ).validate(),
        isEmpty,
      );
      // Another server may use its own credit.
      expect(
        const MapTileSettings(
          urlTemplate: 'https://tiles.example.org/{z}/{x}/{y}.png',
          attribution: '© Example',
        ).validate(),
        isEmpty,
      );
      // A saved OpenStreetMap address with another credit reads as the
      // defaults.
      expect(
        MapTileSettings.fromJson({
          'urlTemplate': MapTileSettings.osmUrlTemplate,
          'attribution': 'Map data',
        }),
        const MapTileSettings(),
      );
      expect(isOsmTileServer(MapTileSettings.osmUrlTemplate), isTrue);
      expect(
        isOsmTileServer('https://a.tile.openstreetmap.org/{z}/{x}/{y}.png'),
        isTrue,
      );
      expect(
        isOsmTileServer('https://tiles.example.org/{z}/{x}/{y}.png'),
        isFalse,
      );
    });
  });

  group('MapTileSettings', () {
    test('defaults to OpenStreetMap with its credit and link', () {
      const s = MapTileSettings();
      expect(s.isOsmDefault, isTrue);
      expect(s.enabled, isTrue);
      expect(s.attribution, '© OpenStreetMap contributors');
      expect(s.attributionUrl, 'https://www.openstreetmap.org/copyright');
    });

    test('damaged saved settings read as the defaults', () {
      expect(
        MapTileSettings.fromJson({
          'urlTemplate': 'http://insecure.example.org/{z}/{x}/{y}.png',
          'attribution': 'x',
        }),
        const MapTileSettings(),
      );
      expect(MapTileSettings.fromJson(null), const MapTileSettings());
      expect(
        MapTileSettings.fromJson({'enabled': false}),
        const MapTileSettings(enabled: false),
      );
    });

    test('round-trips', () {
      const s = MapTileSettings(
        urlTemplate: 'https://tiles.example.org/{z}/{x}/{y}.png',
        attribution: '© Example',
        attributionUrl: null,
        enabled: false,
      );
      expect(MapTileSettings.fromJson(s.toJson()), s);
    });
  });

  group('MapTileSettingsStore', () {
    test('saves valid settings in the local store preferences', () async {
      final store = MemoryLocalStore();
      final settings = MapTileSettingsStore.local(store);
      const next = MapTileSettings(
        urlTemplate: 'https://tiles.example.org/{z}/{x}/{y}.png',
        attribution: '© Example',
      );
      expect(await settings.save(next), isEmpty);
      expect(settings.settings, next);
      expect(
        await store.loadPreferences(MapTileSettingsStore.prefsKey),
        next.toJson(),
      );

      final reopened = MapTileSettingsStore.local(store);
      await reopened.load();
      expect(reopened.settings, next);
    });

    test('refuses invalid settings and keeps the old ones', () async {
      final store = MemoryLocalStore();
      final settings = MapTileSettingsStore.local(store);
      final problems = await settings.save(
        const MapTileSettings(
          urlTemplate: 'http://tiles.example.org/{z}/{x}/{y}.png',
        ),
      );
      expect(problems.keys, ['urlTemplate']);
      expect(settings.settings, const MapTileSettings());
      expect(
        await store.loadPreferences(MapTileSettingsStore.prefsKey),
        isNull,
      );
    });

    test('a failed save keeps the settings for the session', () async {
      final settings = MapTileSettingsStore(
        load: () async => null,
        save: (_) async => throw StateError('disk full'),
      );
      const next = MapTileSettings(enabled: false);
      expect(await settings.save(next), isEmpty);
      expect(settings.settings, next);
      expect(settings.lastError, contains('could not be saved'));
      expect(settings.lastError, isNot(contains('disk full')));
    });
  });
}
