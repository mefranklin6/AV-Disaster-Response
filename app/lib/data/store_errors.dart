/// A failure opening or using the local database.
///
/// [message] is plain language and safe to show and log: it never contains
/// the database key, a secret or a file's contents.
sealed class LocalStoreException implements Exception {
  /// Creates the exception.
  const LocalStoreException(this.message);

  /// Plain-language description.
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Encryption is not active: the SQLite library loaded without cipher
/// support, or the file on disk is a plain SQLite file. The app refuses to
/// use such a database.
final class StoreNotEncryptedException extends LocalStoreException {
  /// Creates the exception.
  const StoreNotEncryptedException(super.message);
}

/// The database file exists but its key is missing from secure storage, so
/// it can never be read again. The only way forward is to delete the local
/// data and start over.
final class StoreKeyMissingException extends LocalStoreException {
  /// Creates the exception.
  const StoreKeyMissingException(super.message);
}

/// The key in secure storage does not open the database file (a different
/// key, or a damaged file).
final class StoreKeyMismatchException extends LocalStoreException {
  /// Creates the exception.
  const StoreKeyMismatchException(super.message);
}

/// The database was written by a newer app version.
final class StoreVersionException extends LocalStoreException {
  /// Creates the exception.
  const StoreVersionException(super.message);
}

/// Any other failure opening the database.
final class StoreOpenException extends LocalStoreException {
  /// Creates the exception.
  const StoreOpenException(super.message);
}
