/// Helpers that keep secrets out of configuration, logs and exports.
library;

/// Detects secret-looking keys and removes or masks secret values.
///
/// Secrets live only in the OS keychain and are referenced by key (see
/// `SourceConfig.secretRef`). These helpers are a second line of defence for
/// anything that might still carry one: source options, log lines, error
/// messages and URLs.
abstract final class Redaction {
  /// The text that replaces a secret value.
  static const String mask = '<redacted>';

  // Fragments that mark a key as secret wherever they appear in it, after
  // lower-casing and removing everything except letters and digits.
  static const List<String> _secretFragments = [
    'password',
    'passwd',
    'passphrase',
    'passcode',
    'secret',
    'token',
    'apikey',
    'accesskey',
    'privatekey',
    'credential',
    'authorization',
    'cookie',
    'bearer',
    'sessionid',
    'sessionkey',
    'signature',
    'community',
    'jwt',
  ];

  // Keys that are secret only as a whole word.
  static const Set<String> _secretWords = {
    'pwd',
    'pass',
    'pin',
    'key',
    'auth',
    'sig',
    'sid',
    'otp',
  };

  /// Whether [key] looks like it names a secret, such as `password`,
  /// `api_key`, `X-Api-Key`, `clientSecret`, `token` or an SNMP
  /// `community`.
  ///
  /// The check is name-based. `pwd`, `pass`, `pin`, `key`, `auth`, `sig`,
  /// `sid` and `otp` count only as whole key names; the longer fragments
  /// count wherever they appear. Adapter authors should therefore avoid
  /// naming a non-secret option `key` or `pin`, or it is silently dropped.
  ///
  /// Keys ending in `ref` (such as `secretRef` or `tokenRef`) name a keychain
  /// entry rather than holding the secret, so they are not treated as secret.
  static bool isSecretKey(String key) {
    final normalized = key.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    if (normalized.isEmpty) return false;
    if (normalized.endsWith('ref')) return false;
    if (_secretWords.contains(normalized)) return true;
    return _secretFragments.any(normalized.contains);
  }

  /// Returns a copy of [map] without secret-looking keys, recursing into
  /// nested maps and lists.
  static Map<String, Object?> stripSecrets(Map<String, Object?> map) => {
    for (final MapEntry(:key, :value) in map.entries)
      if (!isSecretKey(key)) key: _stripValue(value),
  };

  static Object? _stripValue(Object? value) => switch (value) {
    Map<String, Object?>() => stripSecrets(value),
    Map() => stripSecrets(value.map((k, v) => MapEntry(k.toString(), v))),
    List() => [for (final item in value) _stripValue(item)],
    _ => value,
  };

  /// Returns a copy of [map] where the value of every secret-looking key is
  /// replaced by [mask], recursing into nested maps and lists. Use it before
  /// a map goes into a log line.
  static Map<String, Object?> redactMap(Map<String, Object?> map) => {
    for (final MapEntry(:key, :value) in map.entries)
      key: isSecretKey(key) && value != null ? mask : _redactValue(value),
  };

  static Object? _redactValue(Object? value) => switch (value) {
    Map<String, Object?>() => redactMap(value),
    Map() => redactMap(value.map((k, v) => MapEntry(k.toString(), v))),
    List() => [for (final item in value) _redactValue(item)],
    String() => redactText(value),
    _ => value,
  };

  /// Returns [uri] without user info, with the values of secret-looking
  /// query parameters masked, and with secret `key=value` pairs in the
  /// fragment masked.
  static Uri redactUri(Uri uri) {
    final params = uri.hasQuery ? uri.queryParametersAll : null;
    return uri.replace(
      userInfo: '',
      queryParameters: params == null
          ? null
          : {
              for (final MapEntry(:key, :value) in params.entries)
                key: isSecretKey(key) ? [mask] : value,
            },
      fragment: uri.hasFragment ? redactText(uri.fragment) : null,
    );
  }

  static final RegExp _authHeader = RegExp(
    r'\b(proxy-)?(authorization|cookie|set-cookie)\s*[:=]\s*[^\r\n]*',
    caseSensitive: false,
  );
  static final RegExp _bearer = RegExp(
    r'\b(bearer|basic)\s+([A-Za-z0-9\-._~+/]*[A-Za-z0-9\-_~+/]=*)',
    caseSensitive: false,
  );
  static final RegExp _userInfo = RegExp(r'://[^/\s:@]+:[^/\s@]*@');
  static final RegExp _jsonPair = RegExp(
    r'"([\w.\-]+)"\s*:\s*"((?:[^"\\]|\\.)*)"',
  );
  static final RegExp _jsonScalar = RegExp(
    r'"([\w.\-]+)"\s*:\s*(-?\d[\d.eE+\-]*|true|false)',
  );
  static final RegExp _keyValue = RegExp(r'([\w.\-]+)=([^&\s;,"]+)');
  static final RegExp _keyColon = RegExp(
    r'(?<![\w"])([\w.\-]+)\s*:\s*([^\s,;&"]+)',
  );

  // Whether text after "Bearer" or "Basic" looks like a credential rather
  // than an English word, as in "uses basic authentication": long, or with
  // a digit, a symbol or mixed case.
  static bool _looksLikeCredential(String text) =>
      text.length >= 20 ||
      RegExp(r'[0-9\-._~+/=]').hasMatch(text) ||
      (text.toLowerCase() != text && text.toUpperCase() != text);

  /// Masks secrets inside free text such as a log line or an error message.
  ///
  /// It masks the following:
  /// 1. Every literal in [knownSecrets], such as the passwords the caller
  ///    just read from the keychain.
  /// 2. `Authorization`, `Cookie` and `Set-Cookie` header values, and
  ///    `Bearer`/`Basic` credentials.
  /// 3. User info in URLs (`https://user:pass@host`).
  /// 4. `"key": "value"`, `"key": 1234`, `key=value` and `key: value`
  ///    pairs whose key looks secret.
  ///
  /// It cannot recognize a secret with no marker around it, so callers
  /// should still avoid putting secrets into text in the first place.
  static String redactText(
    String text, {
    Iterable<String> knownSecrets = const [],
  }) {
    var result = text;
    for (final secret in knownSecrets) {
      if (secret.isNotEmpty) result = result.replaceAll(secret, mask);
    }
    result = result
        .replaceAllMapped(_authHeader, (m) {
          final name = '${m[1] ?? ''}${m[2]}';
          return '$name: $mask';
        })
        .replaceAllMapped(
          _bearer,
          (m) => _looksLikeCredential(m[2]!) ? '${m[1]} $mask' : m[0]!,
        )
        .replaceAll(_userInfo, '://$mask@')
        .replaceAllMapped(
          _jsonPair,
          (m) => isSecretKey(m[1]!) ? '"${m[1]}": "$mask"' : m[0]!,
        )
        .replaceAllMapped(
          _jsonScalar,
          (m) => isSecretKey(m[1]!) ? '"${m[1]}": "$mask"' : m[0]!,
        )
        .replaceAllMapped(
          _keyValue,
          (m) => isSecretKey(m[1]!) ? '${m[1]}=$mask' : m[0]!,
        )
        .replaceAllMapped(
          _keyColon,
          (m) => isSecretKey(m[1]!) && m[2] != mask ? '${m[1]}: $mask' : m[0]!,
        );
    return result;
  }
}
