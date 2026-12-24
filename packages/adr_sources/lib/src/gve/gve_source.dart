import 'dart:async';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../http/json_http.dart';
import '../http/read_only_http_client.dart';
import '../tls/tls_trust.dart';
import 'gve_cookie_jar.dart';
import 'gve_inventory.dart';
import 'gve_options.dart';

/// Builds a [GveSource]; matches `DeviceSourceFactory` when called with two
/// arguments.
///
/// [inner] replaces the TLS-configured `dart:io` client, for tests.
/// [allowInsecureLoopback] permits plain `http` to loopback hosts, for the
/// mock servers only.
GveSource createGveSource(
  SourceConfig config,
  SecretResolver secrets, {
  http.Client? inner,
  bool allowInsecureLoopback = false,
}) => GveSource(
  config,
  secrets,
  inner: inner,
  allowInsecureLoopback: allowInsecureLoopback,
);

/// Reads rooms, devices and controllers from Extron Global Viewer
/// Enterprise (GVE).
///
/// Built from `docs/dev/vendor-apis/gve.md`. It performs the following on
/// each [poll]:
/// 1. Signs in with `POST /GVE/api/auth` (form fields `UserName` and
///    `Password`) if it has no session. That request is the only non-GET
///    call, and the only one the [ReadOnlyHttpClient] allows.
/// 2. Reads `/GVE/api/rooms`, `/devices` and `/controllers` with the session
///    cookies, one request at a time.
/// 3. Optionally looks up model and manufacturer names, once per ID for the
///    life of the source.
/// 4. Turns the lists into identities and observations with
///    [GveInventory.build].
///
/// Session rules:
/// - Cookies live only in memory, in a [GveCookieJar]; their names are not
///   assumed. They never appear in logs, messages or [toString].
/// - A read answered with 401, 403, a redirect (never followed, so no
///   request leaves the configured server) or an HTML page (a login page)
///   means the session ended, and so does a `/rooms` reply without a
///   `Rooms` list. The source signs in again once and retries; a second
///   refusal is a [SourceAuthException].
/// - A successful read after signing in clears any earlier rejection of
///   that password.
/// - After GVE rejects a password, the source does not send that password
///   again by itself for [rejectedPasswordBackoff], so a directory account
///   is not locked out. A new password, or [testConnection] (which the user
///   starts), tries at once.
/// - GVE has no documented sign-out, so none is sent; [close] drops the
///   cookies.
///
/// Configuration: [SourceConfig.baseUrl] is the server root (`https`); a
/// trailing `/GVE/api` is accepted. Options are described in
/// [GveOptions], TLS trust in [TlsTrust.fromConfig]. The password comes
/// from the secure storage entry [SourceConfig.secretRef].
///
/// When GVE cannot be read, [poll] throws and the app shows every GVE
/// device as Unknown, never Offline.
final class GveSource implements DeviceSource {
  /// Creates the source. Configuration errors are not thrown here: [poll]
  /// throws them and [testConnection] reports them, as
  /// [SourceStatus.misconfigured].
  ///
  /// [inner] replaces the TLS-configured client, for tests. [clock] defaults
  /// to the zone's clock. [timeout] bounds each request, body included;
  /// GVE's lists are unpaged and can be large.
  GveSource(
    this.config,
    this._secrets, {
    http.Client? inner,
    bool allowInsecureLoopback = false,
    Clock? clock,
    this.timeout = const Duration(seconds: 60),
  }) : _clockOverride = clock {
    _health = SourceHealth.neverRun(config.id);
    try {
      _options = GveOptions.fromConfig(config);
      final base = config.baseUrl;
      if (base == null || base.host.isEmpty) {
        throw SourceConfigException(
          'Enter the GVE server address, such as https://gve.tallowmere.example.',
          sourceId: config.id,
        );
      }
      _origin = Uri(
        scheme: base.scheme,
        host: base.host,
        port: base.hasPort ? base.port : null,
      );
      _apiPath = '${_rootPath(base.path)}/GVE/api';
      final client = inner ?? _tlsClient(config);
      _client = ReadOnlyHttpClient(
        inner: client,
        allowedWrites: [AllowedWrite('POST', _authUrl.path)],
        allowInsecureLoopback: allowInsecureLoopback,
        timeout: timeout,
        sourceId: config.id,
      );
      // Fail early on a plain http:// address or a bad scheme.
      _client!.checkAllowed('GET', _url('rooms'));
    } on SourceConfigException catch (e) {
      _configError = e.sourceId == null
          ? SourceConfigException(e.message, sourceId: config.id)
          : e;
      if (_client == null) inner?.close();
    }
  }

  /// How long the source waits before sending a rejected password again.
  static const Duration rejectedPasswordBackoff = Duration(minutes: 15);

  /// Most model or manufacturer lookups sent in one poll.
  static const int maxLookupsPerPoll = 100;

  /// The configuration this source was built from.
  final SourceConfig config;

  /// The limit for each request, response body included.
  final Duration timeout;

  final SecretResolver _secrets;
  final Clock? _clockOverride;
  late final GveOptions _options;
  late final Uri _origin;
  late final String _apiPath;
  ReadOnlyHttpClient? _client;
  SourceConfigException? _configError;

  final GveCookieJar _jar = GveCookieJar();
  bool _haveSession = false;
  ({Digest hash, DateTime at})? _rejected;
  final Map<String, GveModelInfo?> _models = {};
  final Map<String, String?> _manufacturers = {};
  late SourceHealth _health;
  Future<void> _queue = Future.value();
  bool _closed = false;

  @override
  String get id => config.id;

  @override
  SourceKind get kind => SourceKind.gve;

  /// The outcome of the last [poll].
  SourceHealth get health => _health;

  DateTime _now() => (_clockOverride ?? clock).now().toUtc();

  @override
  Future<SourceHealth> testConnection() => _serialize(() async {
    final attemptedAt = _now();
    try {
      _checkUsable();
      final password = await _password();
      final pass = _Pass();
      _endSession();
      await _signIn(pass, password, userStarted: true);
      final rooms = _list(
        await _read(pass, password, 'rooms', requiredKey: 'Rooms'),
        'Rooms',
      );
      return SourceHealth(
        sourceId: id,
        status: SourceStatus.ok,
        lastAttempt: attemptedAt,
        lastSuccess: _now(),
        message:
            'Signed in. GVE lists ${rooms.length} '
            'room${rooms.length == 1 ? '' : 's'}.',
      );
    } on SourceException catch (e) {
      return e.toHealth(id, attemptedAt: attemptedAt);
    } on Object {
      return SourceHealth(
        sourceId: id,
        status: SourceStatus.degraded,
        lastAttempt: attemptedAt,
        message: 'GVE answered in a way the app could not read.',
      );
    }
  });

  @override
  Future<SourceSnapshot> poll() => _serialize(() async {
    final attemptedAt = _now();
    try {
      _checkUsable();
      final password = await _password();
      final pass = _Pass();
      final rooms = _list(
        await _read(pass, password, 'rooms', requiredKey: 'Rooms'),
        'Rooms',
      );
      final devices = _list(await _read(pass, password, 'devices'), 'Devices');
      final controllers = _list(
        await _read(pass, password, 'controllers'),
        'Controllers',
      );
      final models = _options.lookupModels
          ? await _lookupModels(devices, rooms)
          : const <String, GveModelInfo>{};
      final observedAt = _now();
      final GveInventory inventory;
      try {
        inventory = GveInventory.build(
          sourceId: id,
          rooms: rooms,
          devices: devices,
          controllers: controllers,
          options: _options,
          observedAt: observedAt,
          models: models,
        );
      } on Error {
        throw SourceProtocolException(
          'GVE returned device data the app could not read.',
          sourceId: id,
        );
      }
      final health = SourceHealth(
        sourceId: id,
        status: inventory.skippedRecords > 0
            ? SourceStatus.degraded
            : SourceStatus.ok,
        lastAttempt: attemptedAt,
        lastSuccess: observedAt,
        message: inventory.summary,
      );
      _health = health;
      return SourceSnapshot(
        sourceId: id,
        fetchedAt: observedAt,
        identities: inventory.identities,
        observations: inventory.observations,
        health: health,
      );
    } on SourceException catch (e) {
      _health = e.toHealth(
        id,
        attemptedAt: attemptedAt,
        lastSuccess: _health.lastSuccess,
      );
      rethrow;
    } on Object {
      // Keep the DeviceSource contract: poll only throws SourceExceptions,
      // with safe messages.
      final error = SourceProtocolException(
        'GVE answered in a way the app could not read.',
        sourceId: id,
      );
      _health = error.toHealth(
        id,
        attemptedAt: attemptedAt,
        lastSuccess: _health.lastSuccess,
      );
      throw error;
    }
  });

  /// GVE can only be polled.
  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _queue;
    _endSession();
    _client?.close();
  }

  @override
  String toString() => 'GveSource($id)';

  // -------------------------------------------------------------------------
  // Session
  // -------------------------------------------------------------------------

  void _checkUsable() {
    if (_closed) {
      throw SourceConfigException('This GVE source is closed.', sourceId: id);
    }
    final error = _configError;
    if (error != null) throw error;
  }

  Future<String> _password() async {
    final ref = config.secretRef;
    String? value;
    if (ref != null && ref.isNotEmpty) {
      try {
        value = await _secrets.read(ref);
      } on Object {
        throw SourceConfigException(
          'The GVE password could not be read from secure storage.',
          sourceId: id,
        );
      }
    }
    if (value == null || value.isEmpty) {
      throw SourceConfigException(
        'No GVE password is saved for this source.',
        sourceId: id,
      );
    }
    return value;
  }

  void _endSession() {
    _haveSession = false;
    _jar.clear();
  }

  Future<void> _signIn(
    _Pass pass,
    String password, {
    bool userStarted = false,
  }) async {
    final hash = sha256.convert(utf8.encode(password));
    final rejected = _rejected;
    if (!userStarted &&
        rejected != null &&
        rejected.hash == hash &&
        _now().difference(rejected.at) < rejectedPasswordBackoff) {
      throw SourceAuthException(
        'GVE rejected this password recently. To avoid locking the account, '
        'the app waits ${rejectedPasswordBackoff.inMinutes} minutes, or for '
        'a new password, before signing in again.',
        sourceId: id,
      );
    }
    _endSession();
    pass
      ..signedIn = true
      ..passwordHash = hash;
    final url = _authUrl;
    final response = await sendGuarded(
      () => _client!
          .post(
            url,
            headers: const {'Accept': 'application/json'},
            body: {'UserName': _options.username, 'Password': password},
          )
          .timeout(timeout),
      url,
      sourceId: id,
    );
    final code = response.statusCode;
    if (code == 400 || code == 401 || code == 403) {
      _rejected = (hash: hash, at: _now());
      throw SourceAuthException(
        'GVE rejected the user name or password (HTTP $code).',
        sourceId: id,
      );
    }
    if (code >= 500) {
      throw SourceUnreachableException(
        '${describeUrl(url)} returned a server error (HTTP $code).',
        sourceId: id,
      );
    }
    if (code == 404) {
      throw SourceProtocolException(
        'No GVE API at ${describeUrl(url)} (HTTP 404). Check the server '
        'address.',
        sourceId: id,
      );
    }
    if (code >= 400) {
      throw SourceProtocolException(
        '${describeUrl(url)} returned HTTP $code.',
        sourceId: id,
      );
    }
    // 2xx, or a 3xx as some web front ends send after a form sign-in. The
    // next read decides whether the session works.
    _absorbCookies(response);
    _haveSession = true;
  }

  /// Reads `/GVE/api/[resource]`, signing in first if needed and once more
  /// if the session has ended.
  ///
  /// With [requiredKey], a JSON reply without a list under that key also
  /// counts as "not signed in". The vendor doc uses this rule for
  /// `/rooms`, the read that proves a sign-in worked.
  Future<Object?> _read(
    _Pass pass,
    String password,
    String resource, {
    String? requiredKey,
  }) async {
    final url = _url(resource);
    while (true) {
      if (!_haveSession) await _signIn(pass, password);
      final reply = await _get(url);
      if (reply case _Json(:final body)
          when requiredKey == null ||
              (body is Map && body[requiredKey] is List)) {
        pass.anyReadOk = true;
        // The password works, so any earlier rejection of it is over.
        if (pass.signedIn && _rejected?.hash == pass.passwordHash) {
          _rejected = null;
        }
        return body;
      }
      _endSession();
      if (pass.signedIn) {
        if (!pass.anyReadOk) {
          // The sign-in looked fine but GVE refused the first read: treat it
          // as a rejected password so it is not retried in a loop. Once a
          // read has worked, a later refusal is about permissions.
          _rejected = (hash: pass.passwordHash!, at: _now());
          throw SourceAuthException(
            'GVE did not accept the sign-in: ${describeUrl(url)} did not '
            'return its data after signing in. Check the user name, password '
            'and account permissions.',
            sourceId: id,
          );
        }
        throw SourceAuthException(
          'GVE refused ${describeUrl(url)} for this account.',
          sourceId: id,
        );
      }
      // The session ended between polls: sign in once more.
    }
  }

  /// GETs [url] with the session cookies.
  ///
  /// Redirects are not followed: GVE's API answers reads directly, and the
  /// vendor doc treats a 3xx as "not signed in". Following one could send
  /// requests to a single sign-on page or another host the app does not
  /// list as an outbound call.
  Future<_Reply> _get(Uri url, {Duration? limit}) async {
    final cookie = _jar.header;
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    if (cookie != null) request.headers['Cookie'] = cookie;
    Future<http.Response> send() async =>
        http.Response.fromStream(await _client!.send(request));
    final response = await sendGuarded(
      () => send().timeout(limit ?? timeout),
      url,
      sourceId: id,
    );
    _absorbCookies(response);
    final code = response.statusCode;
    if (code == 401 || code == 403 || (code >= 300 && code < 400)) {
      return const _LoginRequired();
    }
    checkStatus(response, sourceId: id);
    if (_looksLikeLoginPage(response)) return const _LoginRequired();
    try {
      return _Json(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      throw SourceProtocolException(
        'Expected JSON from ${describeUrl(url)}.',
        sourceId: id,
      );
    }
  }

  static bool _looksLikeLoginPage(http.Response response) {
    final type = response.headers['content-type']?.toLowerCase() ?? '';
    if (type.contains('html')) return true;
    final body = response.bodyBytes;
    for (final byte in body.take(64)) {
      // Skip whitespace; an HTML page starts with '<'.
      if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
        continue;
      }
      return byte == 0x3C;
    }
    return false;
  }

  void _absorbCookies(http.BaseResponse response) {
    final from = response.request?.url;
    // Only cookies from the configured server; a redirect could end
    // elsewhere.
    if (from != null && !_sameOrigin(from, _origin)) return;
    _jar.absorb(response.headers['set-cookie']);
  }

  static bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      a.port == b.port;

  // -------------------------------------------------------------------------
  // Lookups
  // -------------------------------------------------------------------------

  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9\-]{1,64}$');

  /// The limit for one model or manufacturer lookup. They are small and
  /// optional, so a slow answer must not hold up the poll for long.
  static const Duration _lookupTimeout = Duration(seconds: 10);

  /// Model names for the `ModelId`s of the devices this source reports.
  /// Failures never fail the poll: a lookup GVE does not answer leaves the
  /// model empty.
  Future<Map<String, GveModelInfo>> _lookupModels(
    List<Object?> devices,
    List<Object?> rooms,
  ) async {
    final ignoredRoomIds = <String>{
      for (final r in rooms)
        if (r is Map && _options.ignoresRoom(_plain(r['RoomName'])))
          ?_idText(r['RoomId']),
    };
    final ids = <String>{
      for (final d in devices)
        if (d is Map &&
            d['Status'] == 'Active' &&
            _options.includesDeviceType(_plain(d['DeviceType'])) &&
            !ignoredRoomIds.contains(_idText(d['RoomId'])))
          if (_idText(d['ModelId']) case final id?)
            if (_safeId.hasMatch(id)) id,
    };
    var budget = maxLookupsPerPoll;
    try {
      for (final modelId in ids) {
        if (_models.containsKey(modelId)) continue;
        if (budget-- <= 0) break;
        final body = await _lookup('devices/model/$modelId', 'Model');
        if (body == null) {
          _models[modelId] = null;
          continue;
        }
        final makerId = _idText(body['ManufacturerId']);
        String? maker;
        if (makerId != null && _safeId.hasMatch(makerId)) {
          if (!_manufacturers.containsKey(makerId) && budget-- > 0) {
            final m = await _lookup(
              'devices/manufacturer/$makerId',
              'Manufacturer',
            );
            _manufacturers[makerId] = _plain(m?['ManufacturerName']);
          }
          maker = _manufacturers[makerId];
        }
        _models[modelId] = GveModelInfo(
          model: _plain(body['ModelName']),
          manufacturer: maker,
        );
      }
    } on _StopLookups {
      // The session ended or GVE stopped answering; try the rest next poll.
    }
    return {for (final MapEntry(:key, :value) in _models.entries) key: ?value};
  }

  /// The object under [key] at [resource], or null when GVE has no usable
  /// answer. Throws [_StopLookups] when the session ended or GVE is down.
  Future<Map<Object?, Object?>?> _lookup(String resource, String key) async {
    final _Reply reply;
    try {
      reply = await _get(
        _url(resource),
        limit: timeout < _lookupTimeout ? timeout : _lookupTimeout,
      );
    } on SourceProtocolException {
      return null;
    } on ReadOnlyViolation {
      // A path the client refuses never becomes allowed: a permanent miss.
      return null;
    } on SourceException {
      throw const _StopLookups();
    }
    switch (reply) {
      case _LoginRequired():
        // Keep the session: the lists were just read with it, so this is
        // more likely a permission on the optional lookups than an ended
        // session. Ending it would sign in again on every poll. If the
        // session has ended, the next poll's first read renews it.
        throw const _StopLookups();
      case _Json(:final Map<Object?, Object?> body):
        final value = body[key];
        return value is Map ? value : null;
      case _Json():
        return null;
    }
  }

  static String? _idText(Object? value) => switch (value) {
    final int i => '$i',
    final String s when s.trim().isNotEmpty => s.trim(),
    _ => null,
  };

  static String? _plain(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  // -------------------------------------------------------------------------
  // URLs and helpers
  // -------------------------------------------------------------------------

  Uri get _authUrl => _url('auth');

  Uri _url(String resource) => _origin.replace(path: '$_apiPath/$resource');

  /// The server root path without a trailing `/` or `/GVE/api`.
  ///
  /// A bare trailing `/GVE` is kept: it is ambiguous with a server mounted
  /// under such a prefix. If it was meant as the web UI path, sign-in
  /// answers 404 and the message says to check the address.
  static String _rootPath(String path) {
    var root = path;
    while (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    const suffix = '/gve/api';
    if (root.toLowerCase().endsWith(suffix)) {
      root = root.substring(0, root.length - suffix.length);
    }
    return root;
  }

  static http.Client _tlsClient(SourceConfig config) {
    try {
      return TlsTrust.fromConfig(config).createInnerClient();
    } on SourceConfigException catch (e) {
      throw SourceConfigException(e.message, sourceId: config.id);
    }
  }

  List<Object?> _list(Object? body, String key) {
    if (body is Map && body[key] is List) return body[key] as List<Object?>;
    throw SourceProtocolException(
      'GVE answered without a "$key" list, so its data cannot be trusted.',
      sourceId: id,
    );
  }

  /// Runs [action] after every earlier call has finished, so the source
  /// sends one request at a time.
  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// State of one poll or connection test.
final class _Pass {
  /// Whether this pass has signed in.
  bool signedIn = false;

  /// Whether any read in this pass succeeded.
  bool anyReadOk = false;

  /// Hash of the password this pass signed in with.
  Digest? passwordHash;
}

sealed class _Reply {
  const _Reply();
}

final class _Json extends _Reply {
  const _Json(this.body);
  final Object? body;
}

final class _LoginRequired extends _Reply {
  const _LoginRequired();
}

final class _StopLookups implements Exception {
  const _StopLookups();
}
