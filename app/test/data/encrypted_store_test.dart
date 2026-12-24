import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/data/app_paths.dart';
import 'package:av_disaster_response/data/database_key.dart';
import 'package:av_disaster_response/data/encrypted_store.dart';
import 'package:av_disaster_response/data/store_errors.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'store_contract.dart';

// These tests use the real SQLite3 Multiple Ciphers library that the
// workspace build hook bundles (it loads under `flutter test` on Windows).
void main() {
  late Directory dir;
  late MemorySecretStore secrets;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('adr_store_test');
    secrets = MemorySecretStore();
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File dbFile() => File('${dir.path}/adr_local.db');

  runStoreContract(
    'EncryptedLocalStore',
    () => EncryptedLocalStore.open(
      file: dbFile(),
      secrets: secrets,
      background: false,
    ),
  );

  group('encryption', () {
    Future<void> writeSomething() async {
      final store = await EncryptedLocalStore.open(
        file: dbFile(),
        secrets: secrets,
        background: false,
      );
      await store.saveConfig(
        AppConfig(
          campus: Campus(name: 'Tallowmere', center: const GeoPoint(1, 2)),
        ),
      );
      await store.close();
    }

    test('creates a 256-bit key in secure storage on first open', () async {
      await writeSomething();
      final key = await secrets.read(SecretKeys.databaseKey);
      expect(key, isNotNull);
      expect(DatabaseKey.isWellFormed(key!), isTrue);
      expect(key.length, 64);
    });

    test('the file does not start with the plain SQLite header', () async {
      await writeSomething();
      expect(dbFile().lengthSync(), greaterThan(0));
      expect(EncryptedLocalStore.isPlainSqliteFile(dbFile()), isFalse);
      final bytes = dbFile().readAsBytesSync();
      // Checked directly too, not only through the helper under test.
      expect(
        String.fromCharCodes(bytes.take(16)),
        isNot('SQLite format 3\x00'),
      );
      expect(String.fromCharCodes(bytes).contains('Tallowmere'), isFalse);
    });

    test('the file cannot be read without the key', () async {
      await writeSomething();
      final raw = sqlite3.open(dbFile().path);
      addTearDown(raw.close);
      expect(
        () => raw.select('SELECT count(*) FROM sqlite_master'),
        throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', 26)),
      );
    });

    test('a secure storage failure is reported as a store error', () async {
      await expectLater(
        EncryptedLocalStore.open(
          file: dbFile(),
          secrets: _BrokenSecrets(),
          background: false,
        ),
        throwsA(isA<StoreOpenException>()),
      );
      expect(dbFile().existsSync(), isFalse, reason: 'nothing was created');
    });

    test('the file cannot be read with another key', () async {
      await writeSomething();
      await secrets.write(SecretKeys.databaseKey, DatabaseKey.generate());
      await expectLater(
        EncryptedLocalStore.open(
          file: dbFile(),
          secrets: secrets,
          background: false,
        ),
        throwsA(isA<StoreKeyMismatchException>()),
      );
    });

    test('an existing file with no key is refused, not overwritten', () async {
      await writeSomething();
      final before = dbFile().readAsBytesSync();
      await secrets.delete(SecretKeys.databaseKey);
      await expectLater(
        EncryptedLocalStore.open(
          file: dbFile(),
          secrets: secrets,
          background: false,
        ),
        throwsA(isA<StoreKeyMissingException>()),
      );
      expect(await secrets.read(SecretKeys.databaseKey), isNull);
      expect(dbFile().readAsBytesSync(), before);
    });

    test('a plain SQLite file is recognised', () {
      final raw = sqlite3.open(dbFile().path);
      raw.execute('CREATE TABLE t (x)');
      raw.close();
      expect(EncryptedLocalStore.isPlainSqliteFile(dbFile()), isTrue);
    });

    test('a plain SQLite file is refused even with a key', () async {
      final raw = sqlite3.open(dbFile().path);
      raw.execute('CREATE TABLE t (x)');
      raw.close();
      await secrets.write(SecretKeys.databaseKey, DatabaseKey.generate());
      await expectLater(
        EncryptedLocalStore.open(
          file: dbFile(),
          secrets: secrets,
          background: false,
        ),
        throwsA(isA<LocalStoreException>()),
      );
    });

    test('the cipher check passes on the bundled library', () {
      final raw = sqlite3.openInMemory();
      addTearDown(raw.close);
      DatabaseKey.verifyCipherSupport(raw);
    });

    test('data survives a reopen with the same key, in the background '
        'isolate', () async {
      await writeSomething();
      final store = await EncryptedLocalStore.open(
        file: dbFile(),
        secrets: secrets,
      );
      addTearDown(store.close);
      expect((await store.loadConfig())!.campus!.name, 'Tallowmere');
    });
  });

  group('delete all local data', () {
    test(
      'removes the database, side files, key, secrets and OUI files',
      () async {
        final paths = AppPaths(dir);
        final store = await EncryptedLocalStore.open(
          file: paths.databaseFile,
          secrets: secrets,
          background: false,
        );
        await store.saveConfig(AppConfig());
        await secrets.write(SecretKeys.source('gve'), 'password');
        await secrets.write('other.app.entry', 'kept');
        paths.ouiDirectory.createSync();
        File('${paths.ouiDirectory.path}/oui.csv').writeAsStringSync('x');
        File('${paths.databaseFile.path}-journal').writeAsStringSync('x');
        paths.tileCacheDirectory.createSync();
        File('${paths.tileCacheDirectory.path}/0a1b.png')
            .writeAsBytesSync([1, 2, 3]);

        final report = await deleteAllLocalData(
          paths: paths,
          secrets: secrets,
          store: store,
        );

        expect(report.isComplete, isTrue);
        expect(report.deleted, contains('Saved map tiles'));
        expect(paths.tileCacheDirectory.existsSync(), isFalse);
        expect(paths.databaseFile.existsSync(), isFalse);
        expect(
          File('${paths.databaseFile.path}-journal').existsSync(),
          isFalse,
        );
        expect(paths.ouiDirectory.existsSync(), isFalse);
        expect(secrets.refs, {'other.app.entry'});

        // A fresh start works afterwards.
        final fresh = await EncryptedLocalStore.open(
          file: paths.databaseFile,
          secrets: secrets,
          background: false,
        );
        addTearDown(fresh.close);
        expect(await fresh.loadConfig(), isNull);
      },
    );
  });
}

final class _BrokenSecrets implements SecretStore {
  static const _error = SecretStoreException('Could not read.');

  @override
  Future<String?> read(String secretRef) async => throw _error;

  @override
  Future<void> write(String ref, String value) async => throw _error;

  @override
  Future<void> delete(String ref) async => throw _error;

  @override
  Future<bool> contains(String ref) async => throw _error;

  @override
  Future<void> deleteAllOwned() async => throw _error;
}
