import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../campus/models.dart';
import '../server/mock_source.dart';
import '../sim/simulation.dart';

/// Fake Astra Schedule 8 API, built from the vendor's public 8.0 help pages
/// and community notes (see `docs/dev/vendor-apis/astra-schedule-8.md`).
/// It has not been compared with a live system.
///
/// Paths are relative to [mountPrefix] (the instance's virtual directory):
///
/// - `POST ~api/logon` and `POST Logon.ashx` with a JSON body
///   `{"username", "password"}`. On the [fakeCredentials] they set an
///   `ASP.NET_SessionId` and an `.ASPXAUTH` cookie; otherwise `401` with a
///   JSON `Message`.
/// - `GET ~api/calendar/calendarList?action=get&fields=...&filter=...`:
///   `sim.campus.schedule` as `{totalRecords, fields, data}` with rows as
///   arrays in `fields` order. The filter's `StartDate>=`, `StartDate<` and
///   `ActivityTypeCode in (...)` clauses are honoured, and so is
///   `CurrentState in (...)`. Sections have no state, so a bare state
///   clause drops them, as a server would; the form
///   `((ActivityTypeCode!=2)||(CurrentState in (...)))` limits events only.
///   `start` and `limit` page the rows.
/// - `GET ~api/query/room`: the rooms Astra knows.
/// - `GET Logon.aspx`: an HTML sign-in page.
///
/// Every other request needs a live session; without one it is redirected
/// (`302`) to `Logon.aspx`, as an ASP.NET site does. Sessions end after
/// [sessionLifetime] of simulated time. Writes are refused with `405`.
///
/// To test the app's privacy stripping, rows carry fake person data the
/// adapter never asked for when [leakPersonFields] is set: the event title
/// (`ActivityName`) and the fake instructor (`InstructorName`) are appended
/// to every row. Classes are activity type `1` with a meeting type (`LEC`,
/// `LAB`, `EXM`); meetings are type `2` with event type `Meeting`. Events
/// with no room (`ONLINE`, `TBA`) have a null building and room.
final class AstraMockSource implements MockSource {
  /// Creates the Astra mock.
  ///
  /// - [leakPersonFields]: append unrequested person columns to every row.
  /// - [includeFieldsKey]: send a `fields` key naming the columns. Without
  ///   it, columns follow the requested order and extras trail behind.
  /// - [honourStartOffset]: page with `start`. When false, `start > 0`
  ///   returns no rows, as a community client observed on one instance.
  /// - [sessionLifetime]: simulated time a session lasts.
  const AstraMockSource({
    this.leakPersonFields = true,
    this.includeFieldsKey = true,
    this.honourStartOffset = true,
    this.sessionLifetime = const Duration(hours: 1),
  });

  /// Whether rows carry unrequested person columns.
  final bool leakPersonFields;

  /// Whether responses name their columns in a `fields` key.
  final bool includeFieldsKey;

  /// Whether `start > 0` pages through rows.
  final bool honourStartOffset;

  /// How long a session lasts in simulated time.
  final Duration sessionLifetime;

  /// Cookie that holds the session.
  static const String authCookie = '.ASPXAUTH';

  /// The ASP.NET session cookie.
  static const String sessionCookie = 'ASP.NET_SessionId';

  /// The sign-in paths the mock accepts.
  static const List<String> signInPaths = ['~api/logon', 'Logon.ashx'];

  @override
  String get name => 'Astra Schedule';

  @override
  CampusSource get source => CampusSource.astra;

  @override
  String get mountPrefix => '/astra';

  @override
  Map<String, String> get fakeCredentials => const {
    'username': 'mock-astra-user',
    'password': 'mock-astra-password',
  };

  @override
  Handler build(Simulation sim) {
    final sessions = <String, DateTime>{};
    var counter = 0;

    bool hasSession(Request request) {
      final token = _cookies(request)[authCookie];
      final issued = token == null ? null : sessions[token];
      if (issued == null) return false;
      if (sim.now.difference(issued) >= sessionLifetime) {
        sessions.remove(token);
        return false;
      }
      return true;
    }

    return (request) async {
      final path = request.url.path;
      final lower = path.toLowerCase();
      final method = request.method;

      if (signInPaths.any((p) => p.toLowerCase() == lower)) {
        if (method != 'POST') return _json(405, {'Message': 'Use POST.'});
        final creds = await _readCredentials(request);
        if (creds.$1 != fakeCredentials['username'] ||
            creds.$2 != fakeCredentials['password']) {
          return _json(401, {
            'Message': 'Invalid user name or password.',
            'ErrorCode': 'AuthenticationFailed',
          });
        }
        final token = 'mock-astra-auth-${++counter}';
        sessions[token] = sim.now;
        return Response.ok(
          jsonEncode({'Success': true}),
          headers: {
            'content-type': 'application/json',
            'set-cookie': [
              '$sessionCookie=mock-session-$counter; path=/; HttpOnly',
              '$authCookie=$token; path=/; HttpOnly',
            ],
          },
        );
      }

      if (lower == 'logon.aspx') {
        return Response.ok(
          '<html><body><form method="post" action="Logon.aspx">'
          '<input name="UserName"><input name="Password" type="password">'
          '</form></body></html>',
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      }

      if (!hasSession(request)) {
        final returnUrl = Uri.encodeQueryComponent(
          '${request.handlerPath}$path',
        );
        return Response.found(
          '${request.handlerPath}Logon.aspx?ReturnUrl=$returnUrl',
        );
      }
      if (method != 'GET' && method != 'HEAD') {
        return _json(405, {'Message': 'This mock is read-only.'});
      }
      if (lower == '~api/calendar/calendarlist') {
        return _calendarList(sim, request.url.queryParameters);
      }
      if (lower == '~api/query/room') {
        return _rooms(sim, request.url.queryParameters);
      }
      return _json(404, {'Message': 'No such API.', 'ErrorCode': 'NotFound'});
    };
  }

  Response _calendarList(Simulation sim, Map<String, String> query) {
    if (query['action']?.toLowerCase() != 'get') {
      return _json(400, {'Message': 'Unsupported action.'});
    }
    final specs = _fieldSpecs(query['fields']);
    final filter = query['filter'] ?? '';
    final from = _match(filter, r'StartDate\s*>=\s*"([^"]+)"');
    final to = _match(filter, r'StartDate\s*<\s*"([^"]+)"');
    final codes = _match(
      filter,
      r'ActivityTypeCode\s+in\s*\(([^)]*)\)',
    )?.split(',').map((c) => int.tryParse(c.trim())).whereType<int>().toSet();
    final states = _match(
      filter,
      r'CurrentState\s+in\s*\(([^)]*)\)',
    )?.split(',').map((s) => s.trim().replaceAll('"', '')).toSet();

    final eventsOnly = RegExp(
      r'ActivityTypeCode\s*!=\s*2\s*\)\s*\|\|\s*\(\s*CurrentState',
      caseSensitive: false,
    ).hasMatch(filter);

    bool stateOk(_AstraRow row) =>
        states == null ||
        (eventsOnly && row.isSection) ||
        states.contains(row.currentState);

    final rows = <_AstraRow>[
      for (final event in sim.campus.schedule)
        if (_inRange(event.start, from, to))
          if (codes == null || codes.contains(_AstraRow(event).typeCode))
            if (stateOk(_AstraRow(event))) _AstraRow(event),
    ];
    final start = int.tryParse(query['start'] ?? '') ?? 0;
    final limit = int.tryParse(query['limit'] ?? '') ?? 5000;
    final page = (start > 0 && !honourStartOffset)
        ? <_AstraRow>[]
        : rows.skip(start).take(limit).toList();

    final aliases = [for (final s in specs) s.$1];
    final leaked = leakPersonFields
        ? const ['ActivityName', 'InstructorName']
        : const <String>[];
    return _json(200, {
      'totalRecords': rows.length,
      if (includeFieldsKey) 'fields': [...aliases, ...leaked].join(','),
      'data': [
        for (final row in page)
          [
            for (final (_, path) in specs) row.value(path),
            if (leakPersonFields) ...[
              row.event.title,
              row.event.instructorName,
            ],
          ],
      ],
    });
  }

  Response _rooms(Simulation sim, Map<String, String> query) {
    final specs = _fieldSpecs(query['fields']);
    final rooms = sim.campus.roomsKnownTo(CampusSource.astra).toList();
    final start = int.tryParse(query['start'] ?? '') ?? 0;
    final limit = int.tryParse(query['limit'] ?? '') ?? 5000;
    Object? value(Room room, String path) => switch (path.toLowerCase()) {
      'id' => room.id,
      'roomnumber' => room.number,
      'name' => room.names[CampusSource.astra],
      'building.buildingcode' => room.building.codeFor(CampusSource.astra),
      'building.name' => room.building.name,
      'maxoccupancy' => room.capacity,
      'roomtype.name' => room.kind.name,
      _ => null,
    };
    return _json(200, {
      'totalRecords': rooms.length,
      if (includeFieldsKey) 'fields': [for (final s in specs) s.$1].join(','),
      'data': [
        for (final room in rooms.skip(start).take(limit))
          [for (final (_, path) in specs) value(room, path)],
      ],
    });
  }

  static List<(String, String)> _fieldSpecs(String? fields) => [
    for (final raw in (fields ?? '').split(','))
      if (raw.trim().isNotEmpty)
        switch (raw.trim().split(':')) {
          [final path] => (path, path),
          [final alias, final path, ...] => (alias, path),
          _ => (raw.trim(), raw.trim()),
        },
  ];

  static String? _match(String text, String pattern) =>
      RegExp(pattern, caseSensitive: false).firstMatch(text)?.group(1);

  static bool _inRange(DateTime start, String? from, String? to) {
    final day = _astraDate(start);
    if (from != null && day.compareTo(from) < 0) return false;
    if (to != null && day.compareTo(to) >= 0) return false;
    return true;
  }

  static Future<(String?, String?)> _readCredentials(Request request) async {
    final text = await request.readAsString();
    try {
      final body = jsonDecode(text);
      if (body is Map) {
        return (body['username'] as String?, body['password'] as String?);
      }
    } on FormatException {
      final form = Uri.splitQueryString(text);
      return (form['username'], form['password']);
    }
    return (null, null);
  }

  static Map<String, String> _cookies(Request request) {
    final header = request.headers['cookie'];
    if (header == null) return const {};
    return {
      for (final part in header.split(';'))
        if (part.contains('='))
          part.substring(0, part.indexOf('=')).trim(): part
              .substring(part.indexOf('=') + 1)
              .trim(),
    };
  }

  static Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

/// `YYYY-MM-DDT00:00:00` for the date of [t].
String _astraDate(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}T00:00:00';

/// One schedule event as Astra fields.
final class _AstraRow {
  _AstraRow(this.event);

  final ScheduleEvent event;

  bool get isSection => event.eventType != 'Meeting';

  int get typeCode => isSection ? 1 : 2;

  String? get currentState => isSection ? null : 'Scheduled';

  // A booking that ends at the next midnight is EndDate = StartDate with
  // EndMinute 1440; otherwise EndDate is the end's own date.
  bool get _endsAtNextMidnight =>
      event.end.difference(event.start) <= const Duration(days: 1) &&
      event.end.day != event.start.day &&
      event.end.hour == 0 &&
      event.end.minute == 0;

  String get activityId {
    final digits = event.id.replaceAll(RegExp(r'\D'), '').padLeft(12, '0');
    return 'a3d1c2e4-0000-4000-8000-$digits';
  }

  Object? value(String path) {
    final room = event.room;
    final p = path.toLowerCase();
    if (RegExp('instructor|person|contact|customer').hasMatch(p)) {
      return event.instructorName;
    }
    return switch (p) {
      'activityid' => activityId,
      'startdate' => _astraDate(event.start),
      'enddate' => _astraDate(_endsAtNextMidnight ? event.start : event.end),
      'startminute' => event.start.hour * 60 + event.start.minute,
      'endminute' =>
        _endsAtNextMidnight ? 1440 : event.end.hour * 60 + event.end.minute,
      'activitytypecode' => typeCode,
      'activityname' => event.title,
      'buildingcode' => room?.building.codeFor(CampusSource.astra),
      'roomnumber' => room?.number,
      'campusname' => 'Main',
      'currentstate' => currentState,
      'meetingtype' => switch (event.eventType) {
        'Class' => 'LEC',
        'Lab' => 'LAB',
        'Exam' => 'EXM',
        _ => null,
      },
      'eventmeetingbyactivityid.event.eventtype.name' =>
        isSection ? null : event.eventType,
      'sectionmeetinstancebyactivityid.iscancellation' =>
        isSection ? false : null,
      'sectionmeetinstancebyactivityid.sectionmeeting.enrollment' =>
        isSection ? event.expectedHeadcount : null,
      'sectionmeetinstancebyactivityid.sectionmeeting.maxenrollment' =>
        isSection ? (room?.capacity ?? event.expectedHeadcount) : null,
      'eventmeetingbyactivityid.maxattendance' =>
        isSection ? null : event.expectedHeadcount,
      _ => null,
    };
  }
}
