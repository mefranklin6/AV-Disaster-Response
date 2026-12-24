import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../secrets/secret_store.dart';
import 'local_store.dart';

/// Where the app keeps its files: all under the per-user app support
/// directory (`%APPDATA%\<company>\<product>` on Windows).
final class AppPaths {
  /// Paths under [root].
  AppPaths(this.root);

  /// The paths under the platform's app support directory.
  static Future<AppPaths> resolve() async =>
      AppPaths(await getApplicationSupportDirectory());

  /// The app support directory.
  final Directory root;

  /// The encrypted database.
  File get databaseFile => File(p.join(root.path, 'adr_local.db'));

  /// Downloaded IEEE MAC vendor lists.
  Directory get ouiDirectory => Directory(p.join(root.path, 'oui'));

  /// Saved background map tiles (public map images named by SHA-256, no
  /// addresses). The name must match `MapTiles.cacheFolderName`.
  Directory get tileCacheDirectory =>
      Directory(p.join(root.path, tileCacheFolderName));

  /// The folder name of [tileCacheDirectory].
  static const String tileCacheFolderName = 'tile_cache';

  /// The single-instance lock file.
  File get instanceLock => File(p.join(root.path, 'instance.lock'));

  /// SQLite side files that may sit next to the database.
  List<File> get databaseSideFiles => [
    for (final suffix in const ['-journal', '-wal', '-shm'])
      File('${databaseFile.path}$suffix'),
  ];
}

/// What [deleteAllLocalData] removed, and what it could not.
final class LocalDataDeletion {
  /// Creates a report.
  LocalDataDeletion({required this.deleted, required this.failed});

  /// Plain-language names of what was removed.
  final List<String> deleted;

  /// Plain-language names of what could not be removed.
  final List<String> failed;

  /// Whether everything was removed.
  bool get isComplete => failed.isEmpty;
}

/// Deletes all local data: the encrypted database and its side files, the
/// database key, every source secret the app stored, downloaded MAC vendor
/// lists and saved map tiles.
///
/// [store] is closed first when given. After this the app is as if newly
/// installed; it must be restarted (or re-run setup) before use.
Future<LocalDataDeletion> deleteAllLocalData({
  required AppPaths paths,
  required SecretStore secrets,
  LocalStore? store,
}) async {
  final deleted = <String>[];
  final failed = <String>[];
  if (store != null) {
    try {
      await store.close();
    } on Object {
      // Deleting goes ahead: the files are removed below either way.
    }
  }

  Future<void> remove(String label, FileSystemEntity entity) async {
    try {
      if (await entity.exists()) {
        await entity.delete(recursive: true);
        deleted.add(label);
      }
    } on FileSystemException {
      failed.add(label);
    }
  }

  await remove('Local database', paths.databaseFile);
  for (final side in paths.databaseSideFiles) {
    await remove('Local database journal', side);
  }
  await remove('Downloaded MAC vendor lists', paths.ouiDirectory);
  await remove('Saved map tiles', paths.tileCacheDirectory);

  try {
    await secrets.delete(SecretKeys.databaseKey);
    await secrets.deleteAllOwned();
    deleted.add('Database key and source passwords');
  } on SecretStoreException {
    failed.add('Database key and source passwords');
  }
  return LocalDataDeletion(deleted: deleted, failed: failed);
}
