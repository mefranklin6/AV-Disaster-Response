/// An in-memory cookie jar for one GVE session.
///
/// GVE's session cookie name is unknown, so the jar keeps every cookie the
/// server sets and sends them all back. Cookies are never written to disk,
/// logged or shown: [toString] gives only a count.
final class GveCookieJar {
  final Map<String, String> _cookies = {};

  // A comma that starts a new cookie (`, name=`), not one inside an
  // `Expires` date (`Wed, 01 Jan 2031`).
  static final RegExp _cookieSeparator = RegExp(
    r",(?=\s*[A-Za-z0-9!#$%&'*+\-.^_`|~]+=)",
  );

  /// Whether the jar holds no cookies.
  bool get isEmpty => _cookies.isEmpty;

  /// The number of cookies held.
  int get length => _cookies.length;

  /// The `Cookie` request header value, or null when the jar is empty.
  String? get header => _cookies.isEmpty
      ? null
      : _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  /// Forgets every cookie.
  void clear() => _cookies.clear();

  /// Stores the cookies from a `Set-Cookie` header value. `package:http`
  /// folds several `Set-Cookie` headers into one, separated by commas.
  ///
  /// A cookie with an empty value or `Max-Age` of zero or less is removed.
  void absorb(String? setCookie) {
    if (setCookie == null || setCookie.trim().isEmpty) return;
    for (final cookie in setCookie.split(_cookieSeparator)) {
      final parts = cookie.split(';');
      final pair = parts.first;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      // Kept exactly as sent, quotes included, as browsers do.
      final value = pair.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      final expired = parts.skip(1).any((attribute) {
        final a = attribute.trim().toLowerCase();
        if (!a.startsWith('max-age=')) return false;
        final age = int.tryParse(a.substring('max-age='.length).trim());
        return age != null && age <= 0;
      });
      if (value.isEmpty || expired) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  @override
  String toString() => 'GveCookieJar(${_cookies.length} cookies)';
}
