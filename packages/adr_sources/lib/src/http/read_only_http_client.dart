import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import 'json_http.dart' show describeUrl;

/// One write request an adapter is allowed to send: a vendor login
/// endpoint, such as GVE's `POST /GVE/api/auth`.
///
/// The match is exact on method and path; the query string is ignored. The
/// request's method must be upper case, as HTTP methods are case-sensitive.
@immutable
final class AllowedWrite {
  /// Allows [method] (such as `POST`) to exactly [path].
  const AllowedWrite(this.method, this.path);

  /// The HTTP method. Compared in upper case.
  final String method;

  /// The exact URL path, such as `/GVE/api/auth`.
  final String path;

  /// Whether a request with [requestMethod] to [requestPath] is this entry.
  ///
  /// [requestMethod] must be exactly the upper-case method: `post` does not
  /// match, because a server may treat it as a different method.
  bool matches(String requestMethod, String requestPath) =>
      requestMethod == method.toUpperCase() && requestPath == path;

  @override
  bool operator ==(Object other) =>
      other is AllowedWrite &&
      other.method.toUpperCase() == method.toUpperCase() &&
      other.path == path;

  @override
  int get hashCode => Object.hash(method.toUpperCase(), path);

  @override
  String toString() => 'AllowedWrite($method $path)';
}

/// A URL path that must never be requested, whatever the method.
///
/// Some vendor APIs change state on a `GET`: NetDisco's `GET /logout`
/// deletes the account's API key on the server. Adapters list such paths so
/// the read-only rule holds even for read methods. [pattern] is matched
/// against the whole URL path, case-insensitively.
@immutable
final class DeniedPath {
  /// Denies every path that [pattern] matches. [reason] says why, for the
  /// error message.
  DeniedPath(String pattern, this.reason)
    : pattern = RegExp(pattern, caseSensitive: false);

  /// Matched with [RegExp.hasMatch] against the URL path.
  final RegExp pattern;

  /// Why the path is denied, such as `deletes the API key`.
  final String reason;

  /// Whether [path] is denied.
  bool matches(String path) => pattern.hasMatch(path);

  @override
  String toString() => 'DeniedPath(${pattern.pattern})';
}

/// An HTTP client that can only read.
///
/// Every adapter sends its requests through this client. It performs the
/// following before a request leaves the PC:
/// 1. Allows `GET` and `HEAD`, spelled exactly so. Any other method,
///    including lower-case `get`, throws [ReadOnlyViolation] unless it
///    exactly matches an [AllowedWrite] entry.
/// 2. Blocks method-override tricks that make some servers treat a `GET`
///    as a write: the `X-HTTP-Method-Override`, `X-HTTP-Method` and
///    `X-Method-Override` headers and the `_method` query parameter.
/// 3. Refuses any path in [deniedPaths] or [builtInDeniedPaths], whatever
///    the method, because some APIs change state on a `GET`.
/// 4. Requires `https`. Plain `http` is allowed only to loopback hosts and
///    only when [allowInsecureLoopback] is set, for the mock servers. URLs
///    with user info (`https://user:pass@host`) are refused: credentials
///    belong in secure storage and in headers.
/// 5. Sets `User-Agent` to [userAgent].
/// 6. Applies [timeout] to each request until the response headers arrive;
///    a timeout becomes a [SourceUnreachableException]. The body is not
///    timed, so a server-sent event stream can stay open; [getJson] adds an
///    overall limit for ordinary reads.
/// 7. Follows redirects itself for `GET` and `HEAD`, including streamed
///    requests, so each hop passes the same checks. A hop to another origin
///    keeps only harmless headers (such as `Accept`), so `Authorization`,
///    cookies and API-key headers never leave the configured server. Other
///    methods never follow redirects; the 3xx response is returned as is.
///
/// The client never logs headers or bodies. TLS verification belongs to the
/// [inner] client (for example an `IOClient` with a campus CA); there is no
/// way to turn it off here.
class ReadOnlyHttpClient extends http.BaseClient {
  /// Wraps [inner], or a new `http.Client` when omitted. Closing this client
  /// closes [inner].
  ReadOnlyHttpClient({
    http.Client? inner,
    Iterable<AllowedWrite> allowedWrites = const [],
    Iterable<DeniedPath> deniedPaths = const [],
    this.allowInsecureLoopback = false,
    this.timeout = const Duration(seconds: 20),
    this.userAgent = adrUserAgent,
    this.sourceId,
  }) : _inner = inner ?? http.Client(),
       allowedWrites = List.unmodifiable(allowedWrites),
       deniedPaths = List.unmodifiable(deniedPaths);

  final http.Client _inner;

  /// The only non-read requests this client will send.
  final List<AllowedWrite> allowedWrites;

  /// Paths this adapter must never request, whatever the method. Checked
  /// before [allowedWrites], so a denied path can never be allow-listed.
  final List<DeniedPath> deniedPaths;

  /// Paths no adapter ever needs, denied for every source: a path segment
  /// that names a destructive action.
  ///
  /// Signing out is not denied here. Managing the app's own session (sign
  /// in, sign out, revoke an API key the app itself obtained) is allowed;
  /// an adapter whose sign-out would revoke a credential the user supplied,
  /// such as NetDisco's `/logout` with a pasted API key, must deny it in its
  /// own [deniedPaths].
  static final List<DeniedPath> builtInDeniedPaths = List.unmodifiable([
    DeniedPath(
      r'(^|/)(delete|destroy|remove|purge|reboot|restart|shutdown|'
          r'poweroff|power-off|power_off|factoryreset|factory-reset|'
          r'factory_reset)(/|$|\.)',
      'the path names a destructive action',
    ),
  ]);

  /// Whether plain `http` to loopback hosts is allowed. Only the mock
  /// servers need this.
  final bool allowInsecureLoopback;

  /// How long to wait for response headers on each request.
  final Duration timeout;

  /// The `User-Agent` header sent with every request.
  final String userAgent;

  /// The source this client belongs to, added to exceptions.
  final String? sourceId;

  /// Methods that never change server state.
  static const Set<String> readMethods = {'GET', 'HEAD'};

  /// Request headers (lower case) that ask a server to treat the request as
  /// another method. They are refused on every request.
  static const Set<String> methodOverrideHeaders = {
    'x-http-method-override',
    'x-http-method',
    'x-method-override',
  };

  /// Request headers (lower case) kept on a redirect to another origin.
  /// Everything else, including credentials, is dropped.
  static const Set<String> crossOriginSafeHeaders = {
    'accept',
    'accept-language',
    'cache-control',
    'pragma',
    'last-event-id',
    'user-agent',
  };

  // Headers that describe the original request's body or target, never
  // valid on a body-less redirect hop.
  static const Set<String> _hopDroppedHeaders = {
    'content-length',
    'content-type',
    'transfer-encoding',
    'host',
  };

  static const Set<int> _redirectCodes = {301, 302, 303, 307, 308};

  /// Throws if a request with [method] and [headers] to [url] is not
  /// allowed. Adapters can call this to check a URL early, such as in
  /// `testConnection`.
  ///
  /// Throws [ReadOnlyViolation] for a method or override that could write,
  /// and [SourceConfigException] for a refused scheme or URL user info.
  void checkAllowed(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
  }) {
    for (final denied in [...builtInDeniedPaths, ...deniedPaths]) {
      if (denied.matches(url.path)) {
        throw ReadOnlyViolation(
          '$method to a denied path (${denied.reason})',
          url.path,
          sourceId: sourceId,
        );
      }
    }
    if (!readMethods.contains(method) &&
        !allowedWrites.any((w) => w.matches(method, url.path))) {
      throw ReadOnlyViolation(method, url.path, sourceId: sourceId);
    }
    for (final name in headers.keys) {
      if (methodOverrideHeaders.contains(name.toLowerCase())) {
        throw ReadOnlyViolation(
          '$method with $name',
          url.path,
          sourceId: sourceId,
        );
      }
    }
    if (url.queryParametersAll.keys.any((k) => k.toLowerCase() == '_method')) {
      throw ReadOnlyViolation(
        '$method with _method',
        url.path,
        sourceId: sourceId,
      );
    }
    if (url.userInfo.isNotEmpty) {
      throw SourceConfigException(
        'Refused a URL with user info for ${url.host}; save credentials in '
        'setup instead.',
        sourceId: sourceId,
      );
    }
    switch (url.scheme) {
      case 'https' when url.host.isNotEmpty:
        return;
      case 'http' when allowInsecureLoopback && isLoopbackHost(url.host):
        return;
      case 'http':
        throw SourceConfigException(
          'Refused plain http:// to ${url.host}; use https://.',
          sourceId: sourceId,
        );
      case 'https':
        throw SourceConfigException(
          'Refused an https:// URL with no host.',
          sourceId: sourceId,
        );
      default:
        throw SourceConfigException(
          'Refused unsupported URL scheme "${url.scheme}".',
          sourceId: sourceId,
        );
    }
  }

  /// Whether [host] is `localhost` or a loopback IP address.
  static bool isLoopbackHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost') return true;
    final address = InternetAddress.tryParse(
      lower.startsWith('[') && lower.endsWith(']')
          ? lower.substring(1, lower.length - 1)
          : lower,
    );
    return address != null && address.isLoopback;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final method = request.method;
    checkAllowed(method, request.url, headers: request.headers);
    request.headers['User-Agent'] = userAgent;

    final follow = request.followRedirects && readMethods.contains(method);
    final maxRedirects = request.maxRedirects;
    // The inner client must never follow redirects on its own: it would
    // skip the checks above.
    request.followRedirects = false;

    var response = await _sendOnce(request);
    if (!follow) return response;

    var current = request.url;
    var headers = request.headers;
    for (var hops = 0; _redirectCodes.contains(response.statusCode); hops++) {
      final location = response.headers['location'];
      if (location == null) return response;
      await _discard(response);
      if (hops >= maxRedirects) {
        throw SourceProtocolException(
          'Too many redirects from ${describeUrl(request.url)}.',
          sourceId: sourceId,
        );
      }
      final target = Uri.tryParse(location.trim());
      if (target == null) {
        throw SourceProtocolException(
          '${describeUrl(current)} sent an invalid redirect.',
          sourceId: sourceId,
        );
      }
      final next = current.resolveUri(target);
      final sameOrigin = _sameOrigin(current, next);
      final hop = http.Request(method, next)
        ..followRedirects = false
        ..persistentConnection = request.persistentConnection;
      for (final MapEntry(:key, :value) in headers.entries) {
        final name = key.toLowerCase();
        if (_hopDroppedHeaders.contains(name)) continue;
        if (!sameOrigin && !crossOriginSafeHeaders.contains(name)) continue;
        hop.headers[key] = value;
      }
      checkAllowed(method, next, headers: hop.headers);
      hop.headers['User-Agent'] = userAgent;
      current = next;
      headers = hop.headers;
      response = await _sendOnce(hop);
    }
    return response;
  }

  static bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      a.port == b.port;

  // Releases a redirect body without reading it: a hostile server could
  // send an endless one.
  static Future<void> _discard(http.StreamedResponse response) async {
    try {
      await response.stream.listen(null, cancelOnError: true).cancel();
    } on Object {
      // The body is unwanted; a failure to discard it changes nothing.
    }
  }

  Future<http.StreamedResponse> _sendOnce(http.BaseRequest request) async {
    try {
      return await _inner.send(request).timeout(timeout);
    } on TimeoutException {
      throw SourceUnreachableException(
        'No response from ${request.url.host} within ${_describe(timeout)}.',
        sourceId: sourceId,
      );
    }
  }

  static String _describe(Duration d) =>
      d.inMilliseconds < 1000 ? '${d.inMilliseconds} ms' : '${d.inSeconds} s';

  @override
  void close() => _inner.close();
}
