import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../secrets/secret_store.dart';
import 'store_errors.dart';

/// The local database's encryption key: 256 random bits, kept hex encoded
/// in secure storage under [SecretKeys.databaseKey], and how to apply it.
abstract final class DatabaseKey {
  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

  /// The cipher pinned for every connection, so a change of default in a
  /// later SQLite3 Multiple Ciphers release cannot make old files
  /// unreadable. ChaCha20-Poly1305 is that library's default.
  static const String cipher = 'chacha20';

  /// A new random key, hex encoded.
  static String generate([Random? random]) {
    final r = random ?? Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 32; i++) {
      buffer.write(r.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Whether [key] has the shape [generate] produces.
  static bool isWellFormed(String key) => _hex64.hasMatch(key);

  /// Reads the key, creating and storing one when there is none.
  ///
  /// When there is no key but [databaseExists] is true, the database can
  /// never be read again; this throws [StoreKeyMissingException] instead
  /// of creating a key that would not open it.
  static Future<String> obtain(
    SecretStore secrets, {
    required bool databaseExists,
  }) async {
    final stored = await secrets.read(SecretKeys.databaseKey);
    if (stored != null) {
      if (!isWellFormed(stored)) {
        throw const StoreKeyMismatchException(
          'The stored database key is damaged, so the local data cannot be '
          'read. Delete all local data to start over.',
        );
      }
      return stored;
    }
    if (databaseExists) {
      throw const StoreKeyMissingException(
        'The local database exists but its key is missing from secure '
        'storage, so it cannot be read. Delete all local data to start over.',
      );
    }
    final key = generate();
    await secrets.write(SecretKeys.databaseKey, key);
    // Read it back: a store that silently drops writes must not leave a
    // database nobody can open.
    if (await secrets.read(SecretKeys.databaseKey) != key) {
      throw const StoreOpenException(
        'Secure storage did not keep the new database key.',
      );
    }
    return key;
  }

  /// Applies [hexKey] to a freshly opened connection, before any other
  /// statement, and checks that encryption is active.
  ///
  /// It performs the following:
  /// 1. `PRAGMA cipher = 'chacha20'` must answer with that cipher. A SQLite
  ///    library without cipher support (Dart could have loaded a system
  ///    SQLite) answers nothing, because unknown pragmas are ignored.
  /// 2. `PRAGMA hexkey` must answer `ok`, for the same reason.
  /// 3. Reading `sqlite_master` must work; `SQLITE_NOTADB` means the key does
  ///    not open the file.
  /// 4. `sqlite3mc_version()` must exist. It can only be checked after the
  ///    key, because preparing any statement reads the encrypted schema.
  ///
  /// Throws [StoreNotEncryptedException] or [StoreKeyMismatchException].
  /// [hexKey] must be [isWellFormed]; it is only ever placed in the pragma
  /// for that reason.
  static void apply(Database db, String hexKey) {
    if (!isWellFormed(hexKey)) {
      throw ArgumentError('The database key is not well formed.');
    }
    if (!_answers(db.select("PRAGMA cipher = '$cipher'"), cipher)) {
      throw _notEncrypted;
    }
    if (!_answers(db.select("PRAGMA hexkey = '$hexKey'"), 'ok')) {
      throw _notEncrypted;
    }
    try {
      db.select('SELECT count(*) FROM sqlite_master');
    } on SqliteException catch (e) {
      // SQLITE_NOTADB (26): wrong key or not an encrypted database.
      if (e.resultCode == 26) {
        throw const StoreKeyMismatchException(
          'The database key does not open the local database. The file may '
          'be damaged or from another installation. Delete all local data '
          'to start over.',
        );
      }
      rethrow;
    }
    verifyCipherSupport(db);
  }

  static bool _answers(ResultSet rows, String expected) =>
      rows.isNotEmpty && rows.first.values.first == expected;

  static const StoreNotEncryptedException _notEncrypted =
      StoreNotEncryptedException(
        'The SQLite library this app loaded cannot encrypt. The app will not '
        'store data unencrypted. Reinstall the app.',
      );

  /// Throws [StoreNotEncryptedException] unless the connection runs SQLite3
  /// Multiple Ciphers with a cipher selected. On an encrypted file, call it
  /// only after the key is applied.
  static void verifyCipherSupport(Database db) {
    try {
      db.select('SELECT sqlite3mc_version()');
    } on SqliteException {
      throw _notEncrypted;
    }
    final rows = db.select('PRAGMA cipher');
    final value = rows.isEmpty ? null : rows.first.values.first;
    if (value is! String || value.isEmpty) throw _notEncrypted;
  }
}
