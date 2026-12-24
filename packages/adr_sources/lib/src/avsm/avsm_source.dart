import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:avsm_client/avsm_client.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;

import '../http/read_only_http_client.dart';
import '../tls/tls_trust.dart';
import 'avsm_mapping.dart';
import 'internal.dart';

/// Builds an [AvsmSource] for [config]; fits `DeviceSourceFactory`.
///
/// [inner] replaces the TLS client built from the config's trust settings
/// (tests use it to record requests). [allowInsecureLoopback] permits plain
/// `http` to loopback, for the mock servers only.
AvsmSource createAvsmSource(
  SourceConfig config,
  SecretResolver secrets, {
  http.Client? inner,
  bool allowInsecureLoopback = false,
}) => AvsmSource(
  config,
  secrets,
  inner: inner,
  allowInsecureLoopback: allowInsecureLoopback,
);

/// Reads room and device status from an AV-System-Metrics v2 server
/// (`avsm-api`) through `package:avsm_client`.
///
/// **Authentication.** A bearer API token only, read from secure storage
/// entry [SourceConfig.secretRef] just before use. The adapter never signs
/// in, so its write allow-list is empty and the server's `/auth/...` paths
/// are denied outright. A missing token is a setup problem and reads as
/// [SourceStatus.misconfigured]; [SourceStatus.authFailed] means the server
/// refused the token.
///
/// **What [poll] reads.** Two requests, run together: `status/clients`
/// (every room's presence and device counts) and `status/attention` (every
/// open attention item, which names each disconnected device). Together
/// they cover the whole campus in one round trip.
///
/// The trade-off: connected devices are only named by the per-room detail
/// endpoint, one request per room. With [loadRoomDetailsOption] set, [poll]
/// also reads that detail for every room that has devices, **one room at a
/// time** and spaced by [roomDetailSpacing] to stay under the server's rate
/// limit (about 10 requests a second). That takes roughly
/// `rooms x spacing` per poll, so it is off by default and meant for small
/// installations. Without it, a device appears once an attention item has
/// named it, and the adapter keeps reporting it (online once its item
/// closes) for its lifetime.
///
/// **Concurrency.** AVSM allows 3 requests in progress per token and
/// address (streams excluded). Every request this adapter makes, including
/// those [LiveStatusSync] makes for [watch], goes through one limiter of
/// [maxConcurrentRequests]. The watch never opens a room, so a stream
/// `reset` reloads only the two overview snapshots.
///
/// **Live updates.** [watch] follows `GET /api/v1/stream` through
/// [LiveStatusSync], which resumes after the last event, reloads on
/// `reset`, and reconnects with backoff. Changes are emitted at most every
/// [watchInterval] as full snapshots. Losing the stream emits a
/// [SourceStatus.degraded] health at once and [SourceStatus.unreachable]
/// after the stale threshold ([staleAfterSecondsOption]). A rejected token
/// is reported as a [SourceAuthException] on the stream, and the sync stops
/// retrying. While the stream is live, [poll] answers from it without any
/// request.
///
/// **TLS.** `avsm_client` ignores its own CA setting when given an HTTP
/// client, so trust comes from [TlsTrust.fromConfig] (campus CA PEM and
/// pinned fingerprints) and every request passes through a
/// [ReadOnlyHttpClient]. `AvsmClient.downloadCa` is never called: it skips
/// certificate checks.
final class AvsmSource implements DeviceSource {
  /// Creates the adapter. Nothing is read or connected until the first
  /// call.
  ///
  /// `inner` is the HTTP client wrapped in the [ReadOnlyHttpClient];
  /// by default one built from [TlsTrust.fromConfig]. `retryDelay` is the
  /// stream reconnect backoff, by attempt; by default [LiveStatusSync]'s
  /// 1, 2, 5, 10, 20 and 30 seconds.
  ///
  /// Throws [ArgumentError] when [config] is not an AVSM source.
  AvsmSource(
    this.config,
    this._secrets, {
    this._inner,
    this.allowInsecureLoopback = false,
    this.watchInterval = const Duration(seconds: 2),
    this.maxConcurrentRequests = 3,
    this.roomDetailSpacing = const Duration(milliseconds: 150),
    this.requestTimeout = const Duration(seconds: 30),
    this.silenceLimit = const Duration(seconds: 30),
    this._retryDelay,
  }) : _limiter = RequestLimiter(maxConcurrentRequests) {
    if (config.kind != SourceKind.avsm) {
      throw ArgumentError.value(config.kind.name, 'config.kind', 'not avsm');
    }
  }

  /// Option: `true` when the campus names AVSM clients after the control
  /// processor's hostname, so the room identity also carries it as a
  /// hostname for de-duplication. Default `false`.
  static const String clientNamesAreHostnamesOption = 'clientNamesAreHostnames';

  /// Option: `true` to read every room's device detail on each [poll] (see
  /// the class notes for the cost). Default `false`.
  static const String loadRoomDetailsOption = 'loadRoomDetails';

  /// Option: seconds without fresh status (lost stream, or AVSM's monitor
  /// reconnecting to its database) before readings count as unknown.
  /// Default [defaultStaleAfter].
  static const String staleAfterSecondsOption = 'staleAfterSeconds';

  /// The default for [staleAfterSecondsOption].
  static const Duration defaultStaleAfter = Duration(minutes: 3);

  /// Paths this adapter must never request: AVSM's session endpoints
  /// (`/auth/login`, `/auth/logout`, `/auth/password`). The app uses a
  /// token only.
  static final List<DeniedPath> deniedPaths = List.unmodifiable([
    DeniedPath(
      r'(^|/)auth(/|$)',
      'AV-System-Metrics sign-in is not used; the app reads with an API token',
    ),
  ]);

  /// The configuration this adapter was built from.
  final SourceConfig config;

  final SecretResolver _secrets;
  final http.Client? _inner;
  final Duration Function(int attempt)? _retryDelay;
  final RequestLimiter _limiter;

  /// Whether plain `http` to loopback is allowed (mock servers only).
  final bool allowInsecureLoopback;

  /// Shortest gap between two snapshots on [watch].
  final Duration watchInterval;

  /// Requests allowed in progress at once (AVSM allows 3).
  final int maxConcurrentRequests;

  /// Pause between per-room detail requests when
  /// [loadRoomDetailsOption] is set.
  final Duration roomDetailSpacing;

  /// Per-request timeout; for the stream, until its headers arrive.
  final Duration requestTimeout;

  /// A stream silent for this long (no event, no keep-alive) is treated as
  /// lost. AVSM sends a keep-alive every 15 seconds.
  final Duration silenceLimit;

  _GuardedClient? _http;
  AvsmClient? _client;
  bool _closed = false;
  DateTime? _lastSuccess;
  final Map<String, Set<String>> _knownDevices = {};

  StreamController<SourceSnapshot>? _watchController;
  LiveStatusSync? _sync;
  StreamSubscription<void>? _syncSubscription;
  int _watchGeneration = 0;
  Timer? _emitTimer;
  Timer? _staleTimer;
  Timer? _monitorStaleTimer;
  DateTime? _lastEmitAt;
  LinkState? _lastLink;
  DateTime? _reconnectingSince;
  bool _reportedSignedOut = false;

  @override
  String get id => config.id;

  @override
  SourceKind get kind => SourceKind.avsm;

  /// Whether room identities carry the client name as a hostname.
  bool get clientNamesAreHostnames =>
      config.options[clientNamesAreHostnamesOption] == true;

  /// Whether [poll] reads every room's device detail.
  bool get loadRoomDetails => config.options[loadRoomDetailsOption] == true;

  /// How long without fresh status before readings count as unknown.
  Duration get staleAfter {
    final value = config.options[staleAfterSecondsOption];
    return value is num && value.isFinite && value > 0
        ? Duration(milliseconds: (value * 1000).round())
        : defaultStaleAfter;
  }

  String get _host => config.baseUrl?.host.isNotEmpty == true
      ? config.baseUrl!.host
      : 'The AV-System-Metrics server';

  // ------------------------------------------------------------ DeviceSource

  @override
  Future<SourceHealth> testConnection() async {
    final attempted = clock.now();
    if (_closed) {
      return SourceHealth(
        sourceId: id,
        status: SourceStatus.misconfigured,
        lastAttempt: attempted,
        message: 'This connection to $_host is closed.',
      );
    }
    try {
      final client = await _ensureClient();
      if (!await _limiter.run(client.health)) {
        return SourceHealth(
          sourceId: id,
          status: SourceStatus.unreachable,
          lastAttempt: attempted,
          lastSuccess: _lastSuccess,
          message: '$_host answered its health check as not ready.',
        );
      }
      final info = await _limiter.run(client.info);
      final now = clock.now();
      _lastSuccess = now;
      final health = _healthFor(info.monitor, now);
      return health.message != null
          ? health
          : health.copyWith(
              message:
                  'Connected. $_host reports ${info.monitor.rooms} '
                  '${info.monitor.rooms == 1 ? 'room' : 'rooms'}.',
            );
    } on Object catch (e) {
      if (e is Error) {
        return SourceHealth(
          sourceId: id,
          status: SourceStatus.degraded,
          lastAttempt: attempted,
          lastSuccess: _lastSuccess,
          message: 'Unexpected failure while testing $_host.',
        );
      }
      return _failure(e)
          .toHealth(id, attemptedAt: attempted, lastSuccess: _lastSuccess);
    }
  }

  @override
  Future<SourceSnapshot> poll() async {
    _checkOpen();
    final sync = _sync;
    if (!loadRoomDetails &&
        sync != null &&
        sync.loaded &&
        sync.link == LinkState.live) {
      // The live stream keeps this state current; no request needed.
      final snapshot = _snapshotFromSync(sync, clock.now());
      if (snapshot != null) return snapshot;
    }
    try {
      final client = await _ensureClient();
      // ignore() keeps a failure of the second request from being reported
      // as unhandled when the first one fails.
      final attentionRequest = _limiter.run(client.statusAttention)..ignore();
      final clients = await _limiter.run(client.statusClients);
      final attention = await attentionRequest;

      final roomDevices = <String, List<DeviceStatus>>{};
      var missing = 0;
      if (loadRoomDetails) {
        var first = true;
        for (final room in clients.clients) {
          if (room.devices.total == 0) continue;
          if (_closed) break;
          if (!first) await Future<void>.delayed(roomDetailSpacing);
          first = false;
          try {
            final detail = await _limiter.run(
              () => client.statusClient(room.clientName),
            );
            roomDevices[room.clientName] = detail.devices;
          } on ApiException catch (e) {
            if (e.needsSignIn) rethrow;
            missing++;
          }
        }
      }

      final now = clock.now();
      rememberAvsmDevices(
        _knownDevices,
        attention.attention,
        roomDevices: roomDevices,
      );
      final health = _healthFor(clients.monitor, now, missingRooms: missing);
      _lastSuccess = now;
      return avsmSnapshot(
        sourceId: id,
        fetchedAt: now,
        health: health,
        clients: clients.clients,
        attention: attention.attention,
        monitor: clients.monitor,
        roomDevices: roomDevices,
        knownDevices: _knownDevices,
        clientNamesAreHostnames: clientNamesAreHostnames,
        staleAfter: staleAfter,
      );
    } on ApiException catch (e) {
      throw _failure(e);
    } on SourceException catch (e) {
      throw _failure(e);
    }
  }

  @override
  Stream<SourceSnapshot>? watch() {
    _checkOpen();
    return (_watchController ??= StreamController<SourceSnapshot>.broadcast(
      onListen: () => unawaited(_startWatch()),
      onCancel: () => unawaited(_stopWatch()),
    )).stream;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _stopWatch();
    await _watchController?.close();
    _client?.close();
    _http?.close();
  }

  @override
  String toString() => 'AvsmSource($id)';

  // ------------------------------------------------------------ setup

  void _checkOpen() {
    if (_closed) throw StateError('AvsmSource($id) is closed.');
  }

  Future<String> _readToken() async {
    final ref = config.secretRef;
    if (ref == null || ref.isEmpty) {
      throw SourceConfigException(
        'No API token is set up for $_host. Add the token in the source '
        'settings.',
        sourceId: id,
      );
    }
    final String? stored;
    try {
      stored = await _secrets.read(ref);
    } on Object {
      throw SourceConfigException(
        'The API token for $_host could not be read from secure storage.',
        sourceId: id,
      );
    }
    final token = stored?.trim() ?? '';
    if (token.isEmpty) {
      throw SourceConfigException(
        'No API token is stored for $_host. Add the token in the source '
        'settings.',
        sourceId: id,
      );
    }
    // Printable ASCII without spaces or commas, so it cannot inject
    // headers. Length is left to the server to judge.
    if (token.codeUnits.any((c) => c <= 0x20 || c >= 0x7F || c == 0x2C)) {
      throw SourceConfigException(
        'The stored API token for $_host contains spaces or unsupported '
        'characters. Paste it again.',
        sourceId: id,
      );
    }
    return token;
  }

  Uri _baseUrl() {
    final raw = config.baseUrl;
    if (raw == null) {
      throw SourceConfigException(
        'Enter the AV-System-Metrics server address.',
        sourceId: id,
      );
    }
    try {
      return ServerAddress.parse(raw.toString());
    } on FormatException catch (e) {
      throw SourceConfigException(e.message, sourceId: id);
    }
  }

  _GuardedClient _httpClient() {
    final existing = _http;
    if (existing != null) return existing;
    final http.Client inner;
    try {
      inner = _inner ?? TlsTrust.fromConfig(config).createInnerClient();
    } on SourceConfigException catch (e) {
      throw SourceConfigException(e.message, sourceId: id);
    }
    return _http = _GuardedClient(
      ReadOnlyHttpClient(
        inner: inner,
        deniedPaths: deniedPaths,
        allowInsecureLoopback: allowInsecureLoopback,
        // Its own header timeout must not cut requestTimeout short.
        timeout: requestTimeout,
        sourceId: id,
      ),
    );
  }

  Future<AvsmClient> _ensureClient() async {
    final token = await _readToken();
    _checkOpen();
    final existing = _client;
    if (existing != null) {
      existing.token = token;
      return existing;
    }
    final baseUrl = _baseUrl();
    final httpClient = _httpClient();
    // Refuses plain http (outside the mocks) and user info up front.
    httpClient.readOnly.checkAllowed('GET', baseUrl);
    return _client = AvsmClient(
      baseUrl: baseUrl,
      token: token,
      httpClient: httpClient,
      timeout: requestTimeout,
    );
  }

  // ------------------------------------------------------------ health

  SourceHealth _healthFor(
    MonitorInfo? monitor,
    DateTime now, {
    int missingRooms = 0,
  }) {
    final notes = <String>[];
    var status = SourceStatus.ok;
    if (monitor != null && !monitor.isLive) {
      status = SourceStatus.degraded;
      notes.add(switch (monitor.state) {
        'starting' => '$_host is still loading room status.',
        'reconnecting' =>
          '$_host reports that it is reconnecting to its database. Room '
              'status has not been updated for '
              '${durationText(now.difference(monitor.since))}.',
        _ => '$_host reports monitor state "${monitor.state}".',
      });
    }
    if (missingRooms > 0) {
      status = SourceStatus.degraded;
      notes.add(
        'Device detail could not be read for $missingRooms '
        '${missingRooms == 1 ? 'room' : 'rooms'}.',
      );
    }
    return SourceHealth(
      sourceId: id,
      status: status,
      lastAttempt: now,
      lastSuccess: now,
      message: notes.isEmpty ? null : notes.join(' '),
    );
  }

  /// Maps a failure to a [SourceException] whose message names the host
  /// only. The server's own error text is not used.
  SourceException _failure(Object error) {
    if (error is SourceException) return error;
    if (error is _SourceFailure) return error.cause;
    if (error is! ApiException) {
      return SourceProtocolException(
        'Unexpected failure reading $_host.',
        sourceId: id,
      );
    }
    final code = error.statusCode;
    final status = code == null ? '' : ' (HTTP $code)';
    return switch (error.kind) {
      ApiErrorKind.unauthorized => SourceAuthException(
        '$_host requires a valid API token$status.',
        sourceId: id,
      ),
      ApiErrorKind.forbidden => SourceAuthException(
        "$_host refused the API token or this computer's network$status.",
        sourceId: id,
      ),
      ApiErrorKind.network ||
      ApiErrorKind.cancelled => SourceUnreachableException(
        'Could not connect to $_host.',
        sourceId: id,
      ),
      ApiErrorKind.timeout => SourceUnreachableException(
        'No response from $_host.',
        sourceId: id,
      ),
      ApiErrorKind.unavailable => SourceUnreachableException(
        '$_host is temporarily unavailable$status.',
        sourceId: id,
      ),
      ApiErrorKind.internal => SourceUnreachableException(
        '$_host returned a server error$status.',
        sourceId: id,
      ),
      ApiErrorKind.tooManyRequests => SourceUnreachableException(
        '$_host asked the app to wait'
        '${error.retryAfter == null ? '' : ' ${durationText(error.retryAfter!)}'}'
        ' before sending more requests$status.',
        sourceId: id,
      ),
      ApiErrorKind.redirect => SourceConfigException(
        '$_host answered with a redirect$status. Enter the final server '
        'address.',
        sourceId: id,
      ),
      ApiErrorKind.invalidResponse => SourceProtocolException(
        '$_host sent data the app could not read. Check that the address '
        'points to an AV-System-Metrics server.',
        sourceId: id,
      ),
      ApiErrorKind.notFound => SourceProtocolException(
        '$_host has no AV-System-Metrics API at this address$status.',
        sourceId: id,
      ),
      _ => SourceProtocolException(
        '$_host returned an unexpected response$status.',
        sourceId: id,
      ),
    };
  }

  // ------------------------------------------------------------ watch

  Future<void> _startWatch() async {
    final generation = ++_watchGeneration;
    final AvsmClient client;
    try {
      client = await _ensureClient();
    } on Object catch (e) {
      if (generation == _watchGeneration && !_closed) {
        _watchController?.addError(_failure(e));
      }
      return;
    }
    if (generation != _watchGeneration || _closed) return;
    _lastLink = null;
    _reconnectingSince = null;
    _reportedSignedOut = false;
    final sync = _sync = LiveStatusSync(
      _LimitedLiveSource(client, _limiter),
      silenceLimit: silenceLimit,
      retryDelay: _retryDelay,
      now: clock.now,
    );
    _syncSubscription = sync.changes.listen((_) => _onSyncChange(sync));
    unawaited(sync.start());
  }

  Future<void> _stopWatch() async {
    _watchGeneration++;
    _emitTimer?.cancel();
    _emitTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _monitorStaleTimer?.cancel();
    _monitorStaleTimer = null;
    _lastEmitAt = null;
    final subscription = _syncSubscription;
    final sync = _sync;
    _syncSubscription = null;
    _sync = null;
    await subscription?.cancel();
    await sync?.dispose();
  }

  void _onSyncChange(LiveStatusSync sync) {
    if (!identical(sync, _sync)) return;
    final link = sync.link;
    if (link != _lastLink) {
      _lastLink = link;
      if (link == LinkState.reconnecting) {
        _reconnectingSince ??= clock.now();
        _staleTimer?.cancel();
        _staleTimer = Timer(staleAfter, _scheduleEmit);
      } else if (link == LinkState.live) {
        _reconnectingSince = null;
        _staleTimer?.cancel();
        _staleTimer = null;
      }
    }
    switch (link) {
      case LinkState.signedOut:
        if (!_reportedSignedOut) {
          _reportedSignedOut = true;
          _emitTimer?.cancel();
          _emitTimer = null;
          final error = sync.error;
          _watchController?.addError(
            error == null
                ? SourceAuthException(
                    '$_host refused the API token.',
                    sourceId: id,
                  )
                : _failure(error),
          );
        }
      case LinkState.stopped:
        break;
      case LinkState.connecting || LinkState.live || LinkState.reconnecting:
        _scheduleEmit();
    }
  }

  void _scheduleEmit() {
    if (_emitTimer != null || _closed) return;
    final last = _lastEmitAt;
    final elapsed = last == null ? null : clock.now().difference(last);
    final wait = elapsed == null || elapsed >= watchInterval
        ? Duration.zero
        : watchInterval - elapsed;
    _emitTimer = Timer(wait, _emitNow);
  }

  void _emitNow() {
    _emitTimer = null;
    final sync = _sync;
    final controller = _watchController;
    if (sync == null || controller == null || controller.isClosed) return;
    final now = clock.now();
    final snapshot = _snapshotFromSync(sync, now);
    if (snapshot == null) return;
    _lastEmitAt = now;
    _scheduleMonitorStale(sync.monitor, now);
    controller.add(snapshot);
  }

  /// While AVSM's monitor is not live, its readings turn unknown once they
  /// are [staleAfter] old (see [avsmSnapshot]). The stream sends nothing
  /// at that moment, so a timer emits the snapshot that says so.
  void _scheduleMonitorStale(MonitorInfo? monitor, DateTime now) {
    _monitorStaleTimer?.cancel();
    _monitorStaleTimer = null;
    if (monitor == null || monitor.isLive) return;
    final due = monitor.since.add(staleAfter).difference(now);
    if (due <= Duration.zero) return; // Already stale in this snapshot.
    _monitorStaleTimer = Timer(due, () {
      _monitorStaleTimer = null;
      _scheduleEmit();
    });
  }

  /// The snapshot [sync] supports at [now], or null when there is nothing
  /// to report yet.
  SourceSnapshot? _snapshotFromSync(LiveStatusSync sync, DateTime now) {
    SourceSnapshot healthOnly(SourceHealth health) =>
        SourceSnapshot(sourceId: id, fetchedAt: now, health: health);

    if (!sync.loaded) {
      final error = sync.error;
      if (error == null) return null;
      return healthOnly(
        _failure(error)
            .toHealth(id, attemptedAt: now, lastSuccess: _lastSuccess),
      );
    }
    final SourceHealth health;
    DateTime? readingsAt;
    switch (sync.link) {
      case LinkState.connecting || LinkState.live:
        health = _healthFor(sync.monitor, now);
        _lastSuccess = now;
      case LinkState.reconnecting:
        final since = _reconnectingSince ?? now;
        final lost = now.difference(since);
        if (lost >= staleAfter) {
          return healthOnly(
            SourceHealth(
              sourceId: id,
              status: SourceStatus.unreachable,
              lastAttempt: now,
              lastSuccess: _lastSuccess,
              message:
                  'No live updates from $_host for ${durationText(lost)}. '
                  'Reconnecting.',
            ),
          );
        }
        readingsAt = sync.lastHeardAt ?? since;
        health = SourceHealth(
          sourceId: id,
          status: SourceStatus.degraded,
          lastAttempt: now,
          lastSuccess: _lastSuccess,
          message:
              'Lost the live connection to $_host. Reconnecting; showing the '
              'last readings.',
        );
      case LinkState.signedOut:
        final error = sync.error;
        return healthOnly(
          (error == null
                  ? SourceAuthException(
                      '$_host refused the API token.',
                      sourceId: id,
                    )
                  : _failure(error))
              .toHealth(id, attemptedAt: now, lastSuccess: _lastSuccess),
        );
      case LinkState.stopped:
        return null;
    }
    rememberAvsmDevices(_knownDevices, sync.attention.values);
    return avsmSnapshot(
      sourceId: id,
      fetchedAt: now,
      health: health,
      clients: sync.clients.values,
      attention: sync.attention.values,
      monitor: sync.monitor,
      knownDevices: _knownDevices,
      clientNamesAreHostnames: clientNamesAreHostnames,
      staleAfter: staleAfter,
      readingsAt: readingsAt,
    );
  }
}

/// Sends every snapshot request through the adapter's limiter. Streams are
/// not limited: AVSM does not count them against the 3 requests.
final class _LimitedLiveSource implements LiveStatusSource {
  _LimitedLiveSource(this._client, this._limiter);

  final AvsmClient _client;
  final RequestLimiter _limiter;

  @override
  Future<StatusClients> statusClients() => _limiter.run(_client.statusClients);

  @override
  Future<StatusAttention> statusAttention() =>
      _limiter.run(_client.statusAttention);

  @override
  Future<StatusClient> statusClient(String clientName) =>
      _limiter.run(() => _client.statusClient(clientName));

  @override
  Future<LiveStreamConnection> openStream({String? lastEventId}) =>
      _client.openStream(lastEventId: lastEventId);
}

/// Passes requests to [readOnly] unchanged (the same request object, so an
/// `http.AbortableRequest` keeps its abort trigger and the body streams
/// unbuffered).
///
/// `avsm_client` turns every transport error into a generic network error,
/// except an [ApiException], which it passes through as is. So a
/// [SourceException] from the read-only client (a refused request, or its
/// header timeout) is rethrown as a [_SourceFailure] carrying it, and the
/// adapter recovers the precise reason from the very request that failed.
final class _GuardedClient extends http.BaseClient {
  _GuardedClient(this.readOnly);

  final ReadOnlyHttpClient readOnly;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      return await readOnly.send(request);
    } on SourceException catch (e) {
      throw _SourceFailure(e);
    }
  }

  @override
  void close() => readOnly.close();
}

/// A [SourceException] from [ReadOnlyHttpClient], carried through
/// `avsm_client` as an [ApiException].
///
/// An unreachable server is a transient network error, which
/// [LiveStatusSync] retries. Anything else (a refused URL or request) cannot
/// succeed on retry, so it reads as `forbidden`: the sync stops, and the
/// watch reports [cause] once instead of retrying forever.
final class _SourceFailure extends ApiException {
  _SourceFailure(this.cause)
    : super(
        cause is SourceUnreachableException
            ? ApiErrorKind.network
            : ApiErrorKind.forbidden,
        cause.message,
      );

  /// The original failure.
  final SourceException cause;
}
