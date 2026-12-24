import 'package:adr_core/adr_core.dart';

/// Names of the secure-storage entries this app owns.
///
/// Every entry starts with [prefix], so [SecretStore.deleteAllOwned] can
/// remove exactly the app's own entries and nothing else.
abstract final class SecretKeys {
  /// The prefix of every entry the app writes.
  static const String prefix = 'adr.';

  /// The local database's 256-bit encryption key, hex encoded.
  static const String databaseKey = 'adr.db.key';

  /// The prefix of source secrets.
  static const String sourcePrefix = 'adr.source.';

  /// The entry holding the secret (password, token or API key) of the source
  /// with [sourceId]. This is the value to put in `SourceConfig.secretRef`.
  static String source(String sourceId) => '$sourcePrefix$sourceId';

  /// Whether [ref] names an entry this app owns.
  static bool isOwned(String ref) => ref.startsWith(prefix);
}

/// Reads, writes and deletes secrets by reference.
///
/// Implementations never log values, never put them in exception messages
/// and never return them from `toString()`. [read] is the adr_core
/// [SecretResolver] contract adapters use.
abstract interface class SecretStore implements SecretResolver {
  /// Stores [value] under [ref], replacing any earlier value.
  Future<void> write(String ref, String value);

  /// Removes the entry [ref]. Removing a missing entry is not an error.
  Future<void> delete(String ref);

  /// Whether an entry [ref] exists, without reading its value into Dart
  /// code that might log it.
  Future<bool> contains(String ref);

  /// Removes every entry whose name starts with [SecretKeys.prefix].
  Future<void> deleteAllOwned();
}

/// Thrown when the secure storage could not be read or written.
///
/// The message never contains a secret value or the name of an entry.
final class SecretStoreException implements Exception {
  /// Creates the exception.
  const SecretStoreException(this.message);

  /// Plain-language description, safe to show and log.
  final String message;

  @override
  String toString() => 'SecretStoreException: $message';
}

/// A [SecretStore] in memory, for tests and demo mode. Nothing it holds
/// survives the process.
final class MemorySecretStore implements SecretStore {
  /// Creates a store holding a copy of [initial].
  MemorySecretStore([Map<String, String> initial = const {}])
    : _values = Map.of(initial);

  final Map<String, String> _values;

  /// The references held, never the values. For tests.
  Set<String> get refs => Set.unmodifiable(_values.keys);

  @override
  Future<String?> read(String secretRef) async => _values[secretRef];

  @override
  Future<void> write(String ref, String value) async => _values[ref] = value;

  @override
  Future<void> delete(String ref) async => _values.remove(ref);

  @override
  Future<bool> contains(String ref) async => _values.containsKey(ref);

  @override
  Future<void> deleteAllOwned() async =>
      _values.removeWhere((key, _) => SecretKeys.isOwned(key));

  @override
  String toString() => 'MemorySecretStore(${_values.length} entries)';
}
