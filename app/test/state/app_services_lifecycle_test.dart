import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/app_paths.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/ui/map/map_tiles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/fakes.dart';

/// Services over memory, with files under a temporary folder. Not
/// started: nothing polls.
Future<(AppServices, AppPaths, MemorySecretStore)> _open({
  LocalStore? store,
}) async {
  final dir = Directory.systemTemp.createTempSync('adr_services_test');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final paths = AppPaths(dir);
  store ??= MemoryLocalStore();
  await store.saveConfig(testCampus());
  final secrets = MemorySecretStore();
  await secrets.write(SecretKeys.source('gve'), 'password');
  final app = await AppServices.forTesting(
    store: store,
    secrets: secrets,
    registry: fakeRegistry(),
    ouiDirectory: paths.ouiDirectory,
    paths: paths,
  );
  return (app, paths, secrets);
}

/// Whether [tiles] closed its HTTP client. A closed client refuses before
/// any connection is made.
Future<bool> _clientClosed(MapTiles tiles) async {
  try {
    await tiles.fetcher.client.get(Uri.parse('http://127.0.0.1:9/'));
  } on http.ClientException catch (e) {
    return e.message.contains('closed');
  } on Object {
    return false;
  }
  return false;
}

/// A store that cannot be closed, as a database Windows keeps locked.
/// Only what opening and stopping the services use is implemented.
final class _CloseFailsStore implements LocalStore {
  final MemoryLocalStore _inner = MemoryLocalStore();

  @override
  Future<AppConfig?> loadConfig() => _inner.loadConfig();

  @override
  Future<void> saveConfig(AppConfig config) => _inner.saveConfig(config);

  @override
  Future<void> close() async =>
      throw const FileSystemException('The database is in use.');

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Collects errors the services report instead of printing them.
List<Object> _collectReportedErrors() {
  final errors = <Object>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details.exception);
  addTearDown(() => FlutterError.onError = previous);
  return errors;
}

void main() {
  test('delete all local data removes saved map tiles, stops the tile kit '
      'and marks the app shut down', () async {
    final (app, paths, secrets) = await _open();
    final tiles = app.mapTiles;
    paths.tileCacheDirectory.createSync(recursive: true);
    File('${paths.tileCacheDirectory.path}/ab12.png').writeAsBytesSync([1]);
    var notified = 0;
    app.shutDown.addListener(() => notified++);
    expect(app.isShutDown, isFalse);

    final report = await app.deleteAllLocalData();

    expect(report.deleted, contains('Saved map tiles'));
    expect(paths.tileCacheDirectory.existsSync(), isFalse);
    expect(await secrets.read(SecretKeys.source('gve')), isNull);
    expect(await _clientClosed(tiles), isTrue);
    expect(app.isShutDown, isTrue);
    expect(app.shutDown.value, isTrue);
    expect(notified, 1);

    // Display preferences saved while the app waits for a restart go
    // nowhere and do not fail.
    await app.uiPrefsStore.save({'theme': 'dark'});
    expect(await app.uiPrefsStore.load(), isNull);

    await app.dispose();
  });

  test('dispose closes the tile kit it built', () async {
    final (app, _, _) = await _open();
    final tiles = app.mapTiles;
    expect(app.mapTiles, same(tiles));
    await app.dispose();
    expect(await _clientClosed(tiles), isTrue);
    expect(app.isShutDown, isFalse);
  });

  test('dispose without maps builds no tile kit', () async {
    final (app, paths, _) = await _open();
    await app.dispose();
    expect(paths.tileCacheDirectory.existsSync(), isFalse);
  });

  test('a tile kit first asked for after delete all fetches and saves '
      'nothing', () async {
    final (app, paths, _) = await _open();
    await app.deleteAllLocalData();

    final tiles = app.mapTiles;
    expect(tiles.settings.settings.enabled, isFalse);
    await tiles.cache.flush();
    // The deleted folder is not made again.
    expect(paths.tileCacheDirectory.existsSync(), isFalse);

    await app.dispose();
    expect(await _clientClosed(tiles), isTrue);
    expect(paths.tileCacheDirectory.existsSync(), isFalse);
  });

  test('delete all still removes secrets and files when the store cannot '
      'be closed', () async {
    final errors = _collectReportedErrors();
    final (app, paths, secrets) = await _open(store: _CloseFailsStore());
    final tiles = app.mapTiles;
    paths.tileCacheDirectory.createSync(recursive: true);

    final report = await app.deleteAllLocalData();

    expect(report.deleted, contains('Database key and source passwords'));
    expect(await secrets.read(SecretKeys.source('gve')), isNull);
    expect(paths.tileCacheDirectory.existsSync(), isFalse);
    expect(await _clientClosed(tiles), isTrue);
    expect(app.isShutDown, isTrue);
    expect(errors.single, isA<FileSystemException>());

    await app.dispose();
  });

  testWidgets('the maps get the tile kit the services own', (tester) async {
    // Built outside the fake clock: the disk cache does real file work.
    final (app, _, _) = (await tester.runAsync(() async {
      final opened = await _open();
      opened.$1.mapTiles;
      return opened;
    }))!;
    MapTiles? found;
    await tester.pumpWidget(
      MultiProvider(
        providers: app.providers(),
        child: Builder(
          builder: (context) {
            found = MapTiles.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(found, same(app.mapTiles));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(app.dispose);
  });
}
