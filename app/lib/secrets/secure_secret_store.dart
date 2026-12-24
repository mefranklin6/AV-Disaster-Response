import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secret_store.dart';

/// The app's [SecretStore], over `flutter_secure_storage`.
///
/// ## Where the secrets actually live on Windows
///
/// This was checked against the source of `flutter_secure_storage` 11.2.0
/// and its Windows implementation `flutter_secure_storage_windows` 4.2.2
/// (`lib/src/flutter_secure_storage_windows_ffi.dart`), not taken from the
/// package README, which describes the older design.
///
/// 1. **Not Windows Credential Manager.** With the default
///    `WindowsOptions(useBackwardCompatibility: false)`, which this class
///    uses, every value is kept in **one file**,
///    `flutter_secure_storage.dat`, in the app's support directory
///    (`getApplicationSupportDirectory()`, normally
///    `%APPDATA%\<company>\<product>\`).
/// 2. The file holds a JSON map of all entries. The whole map is encrypted
///    with **DPAPI**, `CryptProtectData` with no extra entropy and no flags,
///    so it is bound to the signed-in Windows user's credentials. Every
///    read decrypts the whole map with `CryptUnprotectData`.
/// 3. What that protects against: another Windows user on the PC, and a
///    copy of the file taken to another machine or account. What it does
///    not protect against: any program running as the same Windows user,
///    which can call `CryptUnprotectData` on the file just as this app does.
///    Credential Manager has the same limit, so the practical protection is
///    the same, but the storage location is different from what the
///    project docs originally said.
/// 4. Credential Manager is only used by the plugin's legacy C++ path
///    (`useBackwardCompatibility: true`): per-key AES-GCM `.secure` files
///    whose AES key sits in Credential Manager under `key_<prefix>`. With
///    that option on, reads migrate legacy values into the DPAPI file and
///    delete them from Credential Manager. This app never turns it on.
///
/// The local database key ([SecretKeys.databaseKey]) is in the same DPAPI
/// file as the source secrets, in the same directory as the encrypted
/// database. Deleting all local data removes both.
///
/// `docs/security/` should state the above; CLAUDE.md rule 3 ("Secrets live
/// only in Windows Credential Manager") does not match the plugin's actual
/// behaviour.
///
/// ## Rules this class keeps
///
/// - Values are never logged, never placed in exception messages and never
///   returned from [toString].
/// - Platform errors are replaced by a [SecretStoreException] with a fixed,
///   safe message, because a platform message could echo a key name.
final class SecureSecretStore implements SecretStore {
  /// Creates a store over [storage], by default the platform storage with
  /// legacy Credential Manager migration turned off.
  SecureSecretStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            wOptions: WindowsOptions(useBackwardCompatibility: false),
          );

  final FlutterSecureStorage _storage;

  Future<T> _guard<T>(String action, Future<T> Function() body) async {
    try {
      return await body();
    } on Object {
      // The platform error is dropped on purpose: it may name the entry.
      throw SecretStoreException(
        'Could not $action the secure storage for the signed-in Windows '
        'user.',
      );
    }
  }

  @override
  Future<String?> read(String secretRef) =>
      _guard('read', () => _storage.read(key: secretRef));

  @override
  Future<void> write(String ref, String value) =>
      _guard('write to', () => _storage.write(key: ref, value: value));

  @override
  Future<void> delete(String ref) =>
      _guard('update', () => _storage.delete(key: ref));

  @override
  Future<bool> contains(String ref) =>
      _guard('read', () => _storage.containsKey(key: ref));

  @override
  Future<void> deleteAllOwned() => _guard('update', () async {
    final all = await _storage.readAll();
    for (final key in all.keys.toList()) {
      if (SecretKeys.isOwned(key)) await _storage.delete(key: key);
    }
  });

  @override
  String toString() => 'SecureSecretStore()';
}
