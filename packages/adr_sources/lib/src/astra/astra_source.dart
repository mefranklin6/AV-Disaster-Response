import 'dart:async';
import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../http/json_http.dart';
import '../http/read_only_http_client.dart';
import '../tls/tls_trust.dart';
import 'astra_api.dart';
import 'astra_calendar.dart';

/// Builds an [AstraSource] from [config].
///
/// Options (none secret):
/// - `username`: the Astra account. Its password is read through [secrets]
///   from [SourceConfig.secretRef].
/// - `signInPath`: `~api/logon` (default) or `Logon.ashx`.
/// - `activityTypeCodes`: list of codes, default `[1, 2]`.
/// - `eventStates`: optional list of `CurrentState` values to keep, such as
///   `["Scheduled"]`.
/// - `pageSize`: rows per request, default 5000.
/// - `userAgent`: only if a live system needs one; see the setup guide.
/// - `caCertificatePem`, `tlsPinnedSha256`: see [TlsTrust].
///
/// [SourceConfig.baseUrl] is the instance URL including its virtual
/// directory, such as `https://schedule.tallowmere.example/Astra/`.
///
/// A bad configuration does not throw here: [AstraSource.testConnection]
/// reports it and [AstraSource.entriesFor] throws [SourceConfigException].
/// [inner] replaces the TLS client (tests); [allowInsecureLoopback] allows
/// `http://127.0.0.1` for the mock servers.
AstraSource createAstraSource(
  SourceConfig config,
  SecretResolver secrets, {
  http.Client? inner,
  bool allowInsecureLoopback = false,
}) {
  final o = config.options;
  String? problem;
  http.Client? client = inner;
  if (client == null) {
    try {
      client = TlsTrust.fromConfig(config).createInnerClient();
    } on SourceConfigException catch (e) {
      problem = e.message;
    }
  }
  final signInPath = o['signInPath'];
  final pageSize = o['pageSize'];
  final userAgent = o['userAgent'];
  return AstraSource(
    id: config.id,
    baseUrl: config.baseUrl,
    username: o['username'] is String ? o['username'] as String : null,
    secretRef: config.secretRef,
    secrets: secrets,
    inner: client,
    allowInsecureLoopback: allowInsecureLoopback,
    signInPath: signInPath is String && signInPath.trim().isNotEmpty
        ? signInPath.trim()
        : AstraApi.defaultSignInPath,
    activityTypeCodes:
        _intList(o['activityTypeCodes']) ?? AstraApi.defaultActivityTypeCodes,
    eventStates: _stringList(o['eventStates']) ?? const [],
    pageSize: pageSize is int && pageSize > 0
        ? pageSize
        : AstraApi.defaultPageSize,
    userAgent: userAgent is String && userAgent.trim().isNotEmpty
        ? userAgent.trim()
        : adrUserAgent,
    configProblem: problem,
  );
}

List<int>? _intList(Object? value) => value is List
    ? [
        for (final v in value)
          if (v is int)
            v
          else if (v is String && int.tryParse(v) != null)
            int.parse(v),
      ]
    : null;

List<String>? _stringList(Object? value) => value is List
    ? [
        for (final v in value)
          if (v is String && v.trim().isNotEmpty) v.trim(),
      ]
    : null;

/// What the last [AstraSource.entriesFor] call read.
final class AstraFetchReport {
  /// Creates a report.
  const AstraFetchReport({
    required this.day,
    required this.rowsReceived,
    required this.entries,
    required this.totalRecords,
    required this.truncated,
    required this.skippedNoLocation,
    required this.skippedCancelled,
    required this.skippedInvalid,
  });

  /// The local day fetched (midnight).
  final DateTime day;

  /// Rows Astra sent.
  final int rowsReceived;

  /// Entries kept.
  final int entries;

  /// Astra's `totalRecords`, when sent.
  final int? totalRecords;

  /// Whether Astra has more rows for the day than were read. The app shows
  /// a warning: rows are never dropped silently.
  final bool truncated;

  /// Rows with no building or room.
  final int skippedNoLocation;

  /// Cancelled rows.
  final int skippedCancelled;

  /// Rows whose times could not be read.
  final int skippedInvalid;

  @override
  String toString() =>
      'AstraFetchReport($rowsReceived rows, $entries entries'
      '${truncated ? ', truncated' : ''})';
}

/// Reads one day of room bookings from Astra Schedule 8.
///
/// **Built from vendor docs and tested against mocks only.** Every path and
/// field name lives in [AstraApi].
///
/// It performs the following:
/// 1. Signs in with `POST` to the configured sign-in path, the only write
///    on the allow-list, and keeps the session cookies in memory. There is
///    no documented sign-out, so it never calls one; [close] drops the
///    cookies.
/// 2. Confirms the session with a one-row query.
/// 3. Reads `calendarList` with `GET` for a half-open local day range,
///    asking only for time, room, activity type, event type and headcount
///    ([AstraApi.calendarFields]). Person fields are never requested, and
///    any column the server sends unasked is dropped unread. A booking
///    that starts the day before and runs past midnight is in the day
///    before's read, not this one (see [AstraApi.dayFilter]); the app
///    reads the day before once a day to keep such bookings.
/// 4. Treats a redirect, a `401`, or an HTML sign-in page as "session
///    ended": signs in once more and retries once.
/// 5. After a rejected password, does not try the same password again for
///    30 minutes, because the account may lock.
/// 6. Retries `429` and `5xx` answers after 2 and then 6 seconds, one
///    request at a time.
///
/// Time zone: `StartDate` + `StartMinute` is campus wall-clock time with no
/// offset. It is read as local time on this PC, which is right when the PC
/// and the campus share a time zone (the setup guide requires this).
final class AstraSource implements ScheduleSource {
  /// Creates the source. Prefer [createAstraSource].
  AstraSource({
    required this.id,
    required Uri? baseUrl,
    required String? username,
    required this._secretRef,
    required this._secrets,
    http.Client? inner,
    bool allowInsecureLoopback = false,
    this.signInPath = AstraApi.defaultSignInPath,
    this.activityTypeCodes = AstraApi.defaultActivityTypeCodes,
    this.eventStates = const [],
    this.pageSize = AstraApi.defaultPageSize,
    String userAgent = adrUserAgent,
    Future<void> Function(Duration)? sleep,
    this._configProblem,
  }) : _username = username?.trim(),
       _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
       _base = baseUrl == null ? null : _withTrailingSlash(baseUrl) {
    AstraApi.checkNoPersonFields(AstraApi.calendarFields);
    AstraApi.checkNoPersonFields(AstraApi.probeFields);
    final base = _base;
    _client = ReadOnlyHttpClient(
      inner: inner,
      allowedWrites: [
        if (base != null) AllowedWrite('POST', base.resolve(signInPath).path),
      ],
      deniedPaths: AstraApi.deniedPaths,
      allowInsecureLoopback: allowInsecureLoopback,
      timeout: AstraApi.requestTimeout,
      userAgent: userAgent,
      sourceId: id,
    );
    _health = SourceHealth.neverRun(id);
  }

  static Uri _withTrailingSlash(Uri url) =>
      url.path.endsWith('/') ? url : url.replace(path: '${url.path}/');

  @override
  final String id;

  /// The sign-in path, relative to the instance URL.
  final String signInPath;

  /// Activity type codes requested.
  final List<int> activityTypeCodes;

  /// `CurrentState` values kept; empty keeps all.
  final List<String> eventStates;

  /// Rows per request.
  final int pageSize;

  final Uri? _base;
  final String? _username;
  final String? _secretRef;
  final SecretResolver _secrets;
  final Future<void> Function(Duration) _sleep;
  final String? _configProblem;
  late final ReadOnlyHttpClient _client;

  // Session cookies by name, in memory only.
  final Map<String, String> _cookies = {};
  bool _signedIn = false;
  bool _closed = false;

  // The last rejected password, as a hash, and when it was rejected.
  String? _rejectedHash;
  DateTime? _rejectedAt;

  Future<void> _queue = Future.value();
  late SourceHealth _health;
  AstraFetchReport? _lastReport;

  /// The result of the last call to Astra.
  SourceHealth get health => _health;

  /// What the last successful [entriesFor] read, or null.
  AstraFetchReport? get lastReport => _lastReport;

  /// Whether a session is held.
  bool get isSignedIn => _signedIn;

  // One request at a time: calls run in order.
  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<SourceHealth> testConnection() => _serial(() async {
    final at = clock.now();
    try {
      _checkConfig();
      await _getData(_probeUrl());
      return _health = SourceHealth(
        sourceId: id,
        status: SourceStatus.ok,
        lastAttempt: at,
        lastSuccess: at,
        message: 'Signed in to Astra and read the calendar.',
      );
    } on SourceException catch (e) {
      return _health = e.toHealth(
        id,
        attemptedAt: at,
        lastSuccess: _health.lastSuccess,
      );
    } on Object {
      return _health = SourceHealth(
        sourceId: id,
        status: SourceStatus.unreachable,
        lastAttempt: at,
        lastSuccess: _health.lastSuccess,
        message: 'Astra could not be read.',
      );
    }
  });

  @override
  Future<List<ScheduleEntry>> entriesFor(DateTime day) => _serial(() async {
    final at = clock.now();
    try {
      final entries = await _fetchDay(day);
      final report = _lastReport!;
      final notes = [
        if (report.truncated)
          'Astra has ${report.totalRecords ?? 'more'} bookings for '
              '${_dayText(report.day)}; ${report.rowsReceived} were read. '
              'The rest are missing from the priorities.',
        if (report.skippedInvalid > 0)
          '${report.skippedInvalid} of ${report.rowsReceived} bookings from '
              'Astra had a date or time that could not be read and were '
              'left out.',
      ];
      _health = SourceHealth(
        sourceId: id,
        status: notes.isEmpty ? SourceStatus.ok : SourceStatus.degraded,
        lastAttempt: at,
        lastSuccess: at,
        message: notes.isEmpty ? null : notes.join(' '),
      );
      return entries;
    } on SourceException catch (e) {
      _health = e.toHealth(
        id,
        attemptedAt: at,
        lastSuccess: _health.lastSuccess,
      );
      rethrow;
    }
  });

  static String _dayText(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<List<ScheduleEntry>> _fetchDay(DateTime day) async {
    _checkConfig();
    final local = day.toLocal();
    final dayStart = DateTime(local.year, local.month, local.day);
    final nextDay = DateTime(local.year, local.month, local.day + 1);
    final filter = AstraApi.dayFilter(
      dayStart,
      nextDay,
      activityTypeCodes: activityTypeCodes,
      states: eventStates,
    );

    // Rows are de-duplicated by ID, location and times: one activity booked
    // in two rooms may share an ID, and both rooms matter.
    final byKey = <String, ScheduleEntry>{};
    final anonymous = <ScheduleEntry>[];
    var received = 0;
    int? total;
    var truncated = false;
    var noLocation = 0, cancelled = 0, invalid = 0;
    for (var page = 0; ; page++) {
      final body = await _getData(
        _calendarUrl(filter: filter, start: received, limit: pageSize),
      );
      final result = parseAstraCalendarPage(
        body,
        requested: AstraApi.calendarFields,
        sourceId: id,
      );
      var added = 0;
      for (final (rowId, entry) in result.entries) {
        if (rowId == null) {
          anonymous.add(entry);
          added++;
        } else {
          final key =
              '$rowId\u0000${entry.locationText}\u0000'
              '${entry.start.microsecondsSinceEpoch}\u0000'
              '${entry.end.microsecondsSinceEpoch}';
          if (!byKey.containsKey(key)) {
            byKey[key] = entry;
            added++;
          }
        }
      }
      if (page > 0 && result.rowCount > 0 && added == 0) {
        // The server ignored `start` and sent a page already read. Stop
        // rather than count the same rows again.
        truncated = true;
        break;
      }
      noLocation += result.skippedNoLocation;
      cancelled += result.skippedCancelled;
      invalid += result.skippedInvalid;
      total = result.totalRecords ?? total;
      received += result.rowCount;

      final more =
          result.rowCount >= pageSize || (total != null && received < total);
      if (!more) break;
      if (result.rowCount == 0) {
        truncated = total == null || received < total;
        break;
      }
      if (page + 1 >= AstraApi.maxPages) {
        truncated = true;
        break;
      }
    }

    final entries = [...byKey.values, ...anonymous]
      ..sort((a, b) => a.start.compareTo(b.start));
    _lastReport = AstraFetchReport(
      day: dayStart,
      rowsReceived: received,
      entries: entries.length,
      totalRecords: total,
      truncated: truncated,
      skippedNoLocation: noLocation,
      skippedCancelled: cancelled,
      skippedInvalid: invalid,
    );
    return entries;
  }

  void _checkConfig() {
    if (_closed) {
      throw SourceConfigException('This Astra source is closed.', sourceId: id);
    }
    if (_configProblem != null) {
      throw SourceConfigException(_configProblem, sourceId: id);
    }
    if (_base == null) {
      throw SourceConfigException(
        'Set the Astra instance URL, including its virtual directory.',
        sourceId: id,
      );
    }
    if (_username == null || _username.isEmpty) {
      throw SourceConfigException('Set the Astra user name.', sourceId: id);
    }
    if (_secretRef == null) {
      throw SourceConfigException(
        'Save the Astra password in setup.',
        sourceId: id,
      );
    }
    if (!AstraApi.signInPaths.contains(signInPath)) {
      throw SourceConfigException(
        'The Astra sign-in path must be one of '
        '${AstraApi.signInPaths.join(' or ')}.',
        sourceId: id,
      );
    }
  }

  Uri _calendarUrl({
    required String filter,
    required int start,
    required int limit,
  }) => _base!
      .resolve(AstraApi.calendarListPath)
      .replace(
        queryParameters: AstraApi.calendarQuery(
          fields: AstraApi.calendarFields,
          filter: filter,
          start: start,
          limit: limit,
        ),
      );

  Uri _probeUrl() => _base!
      .resolve(AstraApi.calendarListPath)
      .replace(
        queryParameters: AstraApi.calendarQuery(
          fields: AstraApi.probeFields,
          start: 0,
          limit: 1,
        ),
      );

  // GETs [url] as JSON with a `data` list, signing in first if needed and
  // once more if the session has ended.
  Future<Map<String, Object?>> _getData(Uri url) async {
    if (!_signedIn) await _signIn();
    var signedInAgain = false;
    while (true) {
      final response = await _getWithRetry(url);
      if (_sessionEnded(response)) {
        _signedIn = false;
        _cookies.clear();
        if (signedInAgain) {
          throw SourceAuthException(
            'Astra sent the request to its sign-in page again right after '
            'signing in.',
            sourceId: id,
          );
        }
        await _signIn();
        signedInAgain = true;
        continue;
      }
      checkStatus(response, sourceId: id);
      final body = _decodeJson(response, url);
      if (body is Map<String, Object?> && body['data'] is List) return body;
      throw SourceProtocolException(
        'Astra did not return schedule data from ${describeUrl(url)}.',
        sourceId: id,
      );
    }
  }

  Object? _decodeJson(http.Response response, Uri url) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw SourceProtocolException(
        'Expected JSON from ${describeUrl(url)}.',
        sourceId: id,
      );
    }
  }

  Future<http.Response> _getWithRetry(Uri url) async {
    for (var attempt = 0; ; attempt++) {
      final response = await _send('GET', url);
      final code = response.statusCode;
      final retry = code == 429 || code >= 500;
      if (!retry || attempt >= AstraApi.retryDelays.length) return response;
      await _sleep(AstraApi.retryDelays[attempt]);
    }
  }

  Future<http.Response> _send(String method, Uri url, {String? body}) async {
    final request = http.Request(method, url)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json, */*';
    if (_cookies.isNotEmpty) {
      request.headers['Cookie'] = _cookies.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = body;
    }
    final response = await sendGuarded(
      () async =>
          http.Response.fromStream(await _client.send(request))
              .timeout(AstraApi.requestTimeout),
      url,
      sourceId: id,
    );
    _storeCookies(response);
    return response;
  }

  // Set-Cookie headers arrive joined with commas; split before each
  // `name=` that follows a comma (expiry dates also hold commas).
  static final RegExp _cookieSplit = RegExp(r',(?=\s*[^;,=\s]+=)');

  void _storeCookies(http.Response response) {
    final header = response.headers['set-cookie'];
    if (header == null) return;
    for (final cookie in header.split(_cookieSplit)) {
      final pair = cookie.split(';').first.trim();
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      final expired = RegExp(
        r'max-age\s*=\s*0|expires\s*=\s*[^;]*19[0-9]{2}',
        caseSensitive: false,
      ).hasMatch(cookie);
      if (value.isEmpty || expired) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  // The body decides, not the content type: older ASP.NET handlers send
  // JSON as text/html, which must not count as a sign-in page.
  bool _sessionEnded(http.Response response) {
    final code = response.statusCode;
    if (code >= 300 && code < 400) return true;
    if (code == 401) return true;
    if (code == 200) {
      final start = response.body.trimLeft();
      if (start.startsWith('<')) {
        return AstraApi.signInPagePattern.hasMatch(start) ||
            start.toLowerCase().contains('<form');
      }
    }
    return false;
  }

  Future<void> _signIn() async {
    _checkConfig();
    final password = await _secrets.read(_secretRef!);
    if (password == null || password.isEmpty) {
      throw SourceConfigException(
        'No Astra password is saved in secure storage.',
        sourceId: id,
      );
    }
    final hash = sha256.convert(utf8.encode(password)).toString();
    final rejectedAt = _rejectedAt;
    if (_rejectedHash == hash &&
        rejectedAt != null &&
        clock.now().difference(rejectedAt) < AstraApi.rejectedPasswordPause) {
      final minutes =
          (AstraApi.rejectedPasswordPause - clock.now().difference(rejectedAt))
              .inMinutes +
          1;
      throw SourceAuthException(
        'Astra rejected this password earlier. It will not be tried again '
        'for $minutes more minutes, so the account does not lock. Update the '
        'password to try sooner.',
        sourceId: id,
      );
    }

    _cookies.clear();
    _signedIn = false;
    final url = _base!.resolve(signInPath);
    final response = await _send(
      'POST',
      url,
      body: jsonEncode({'username': _username, 'password': password}),
    );
    final code = response.statusCode;
    if (code == 401 || code == 403) {
      _reject(hash);
      throw SourceAuthException(
        'Astra refused the user name or password (HTTP $code).',
        sourceId: id,
      );
    }
    if (code >= 300 && code < 400) {
      await _followSignInRedirect(response, url, hash);
    } else {
      checkStatus(response, sourceId: id);
    }

    // Confirm with a one-row query.
    final probe = _probeUrl();
    final check = await _getWithRetry(probe);
    if (_sessionEnded(check)) {
      _reject(hash);
      _cookies.clear();
      throw SourceAuthException(
        'Astra did not keep the session after sign-in: the test query was '
        'sent to the sign-in page. The same password will not be tried '
        'again for ${AstraApi.rejectedPasswordPause.inMinutes} minutes.',
        sourceId: id,
      );
    }
    checkStatus(check, sourceId: id);
    final body = _decodeJson(check, probe);
    if (body is! Map || body['data'] is! List) {
      throw SourceProtocolException(
        'Astra did not return schedule data after sign-in.',
        sourceId: id,
      );
    }
    _rejectedHash = null;
    _rejectedAt = null;
    _signedIn = true;
  }

  void _reject(String hash) {
    _rejectedHash = hash;
    _rejectedAt = clock.now();
  }

  // Follows sign-in redirects while they stay on the Astra host and away
  // from sign-in or single sign-on pages, collecting cookies.
  Future<void> _followSignInRedirect(
    http.Response response,
    Uri from,
    String hash,
  ) async {
    var current = from;
    var res = response;
    for (var hops = 0; hops < 5; hops++) {
      final location = res.headers['location'];
      if (location == null) return;
      final next = current.resolve(location.trim());
      final sameOrigin =
          next.scheme == current.scheme &&
          next.host.toLowerCase() == current.host.toLowerCase() &&
          next.port == current.port;
      if (!sameOrigin) {
        throw SourceAuthException(
          'Astra sent the sign-in to another site (${next.host}), such as a '
          'single sign-on page. The API needs a local Astra account.',
          sourceId: id,
        );
      }
      if (AstraApi.signInPagePattern.hasMatch(next.path)) {
        _reject(hash);
        throw SourceAuthException(
          'Astra sent the sign-in back to its sign-in page. The same '
          'password will not be tried again for '
          '${AstraApi.rejectedPasswordPause.inMinutes} minutes.',
          sourceId: id,
        );
      }
      current = next;
      res = await _send('GET', next);
      final code = res.statusCode;
      if (code < 300 || code >= 400) {
        checkStatus(res, sourceId: id);
        return;
      }
    }
    throw SourceProtocolException(
      'Too many redirects after signing in to Astra.',
      sourceId: id,
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    _signedIn = false;
    _cookies.clear();
    _client.close();
  }

  @override
  String toString() => 'AstraSource($id)';
}
