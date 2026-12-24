/// Reads secrets by reference from wherever they are stored.
///
/// In the app this is flutter_secure_storage (a DPAPI-encrypted file on
/// Windows). Adapters read a secret just before they need it and keep it
/// out of logs, error messages, `toString()` and JSON.
abstract interface class SecretResolver {
  /// The secret stored under [secretRef], or `null` when there is none.
  Future<String?> read(String secretRef);
}

/// A [SecretResolver] backed by a map, for tests and the mock scenario.
final class InMemorySecretResolver implements SecretResolver {
  /// Creates a resolver holding a copy of [secrets].
  InMemorySecretResolver([Map<String, String> secrets = const {}])
    : _secrets = Map.of(secrets);

  final Map<String, String> _secrets;

  @override
  Future<String?> read(String secretRef) async => _secrets[secretRef];

  /// Lists the references held, never the values.
  @override
  String toString() => 'InMemorySecretResolver(${_secrets.keys.join(', ')})';
}
