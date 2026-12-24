import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mock_servers/mock_servers.dart' hide SourceStatus;
import 'package:test/test.dart';

/// Passes requests to a real client and records each one.
final class RecordingClient extends http.BaseClient {
  RecordingClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;
  final List<http.BaseRequest> requests = [];

  Iterable<http.BaseRequest> get posts =>
      requests.where((r) => r.method == 'POST');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

const astraMock = AstraMockSource();
const secretRef = 'astra-main';
const password = 'mock-astra-password';

SourceConfig astraConfig(
  Uri? base, {
  Map<String, Object?> options = const {},
  String? ref = secretRef,
}) => SourceConfig(
  id: 'astra-main',
  kind: SourceKind.astra,
  label: 'Astra',
  baseUrl: base,
  options: {'username': 'mock-astra-user', ...options},
  secretRef: ref,
);

void main() {
  group('against the mock', () {
    late MockServersHandle mocks;
    late RecordingClient recorder;
    late Set<String> personText;

    Future<AstraSource> source({
      AstraMockSource mock = astraMock,
      Map<String, Object?> options = const {},
      String secret = password,
    }) async {
      mocks = await startMockServers(sources: [mock]);
      addTearDown(mocks.close);
      personText = {
        ...sampleInstructorNames(mocks.sim),
        for (final e in mocks.sim.campus.schedule) e.title,
      };
      recorder = RecordingClient();
      final s = createAstraSource(
        astraConfig(mocks.uriFor(mock), options: options),
        InMemorySecretResolver({secretRef: secret}),
        inner: recorder,
        allowInsecureLoopback: true,
      );
      addTearDown(s.close);
      return s;
    }

    List<ScheduleEvent> roomEvents() => [
      for (final e in mocks.sim.campus.schedule)
        if (e.room != null) e,
    ];

    test('reads the day: location, times, type and headcount', () async {
      final astra = await source();
      final entries = await astra.entriesFor(defaultSimStart);
      final events = roomEvents();
      expect(entries, hasLength(events.length));
      for (final event in events) {
        final room = event.room!;
        final match = entries.where(
          (e) =>
              e.locationText ==
                  '${room.building.codeFor(CampusSource.astra)} '
                      '${room.number}' &&
              e.start == event.start,
        );
        expect(match, hasLength(1), reason: event.id);
        final entry = match.single;
        expect(entry.end, event.end);
        expect(entry.sourceId, 'astra-main');
        expect(entry.headcount, event.expectedHeadcount);
        expect(entry.eventType, switch (event.eventType) {
          'Class' => 'LEC',
          'Lab' => 'LAB',
          'Exam' => 'EXM',
          _ => 'Meeting',
        });
      }
      expect(astra.health.status, SourceStatus.ok);
      expect(astra.lastReport!.truncated, isFalse);
      expect(
        astra.lastReport!.skippedNoLocation,
        mocks.sim.campus.schedule.length - events.length,
      );
    });

    test('asks only for allow-listed fields, never person fields', () async {
      final astra = await source();
      await astra.entriesFor(defaultSimStart);
      final gets = recorder.requests.where((r) => r.method == 'GET');
      expect(gets, isNotEmpty);
      for (final request in gets) {
        final fields = request.url.queryParameters['fields']!.split(',');
        for (final f in fields) {
          expect(
            AstraApi.calendarFields.map((c) => c.spec),
            contains(f),
            reason: f,
          );
          final path = f.contains(':') ? f.split(':').last : f;
          expect(
            RegExp(
              'instructor|person|customer|contact|activityname|description|'
              'owner|notes',
              caseSensitive: false,
            ).hasMatch(path),
            isFalse,
            reason: f,
          );
        }
      }
    });

    for (final includeFieldsKey in [true, false]) {
      test('drops person columns the server sends unasked '
          '(fields key: $includeFieldsKey)', () async {
        final astra = await source(
          mock: AstraMockSource(includeFieldsKey: includeFieldsKey),
        );
        final entries = await astra.entriesFor(defaultSimStart);
        expect(entries, hasLength(roomEvents().length));
        final output = jsonEncode([for (final e in entries) e.toJson()]);
        final described = entries.map((e) => '$e').join();
        for (final text in personText) {
          expect(output, isNot(contains(text)));
          expect(described, isNot(contains(text)));
        }
      });
    }

    test('signs in with one POST to the configured path only', () async {
      final astra = await source(options: {'signInPath': 'Logon.ashx'});
      await astra.entriesFor(defaultSimStart);
      await astra.entriesFor(defaultSimStart);
      expect(recorder.posts, hasLength(1));
      expect(recorder.posts.single.url.path, '/astra/Logon.ashx');
      expect(recorder.requests.map((r) => r.method).toSet(), {'GET', 'POST'});
    });

    test('signs in again once when the session has ended', () async {
      final astra = await source();
      await astra.entriesFor(defaultSimStart);
      mocks.sim.advance(const Duration(hours: 2));
      final entries = await astra.entriesFor(defaultSimStart);
      expect(entries, hasLength(roomEvents().length));
      expect(recorder.posts, hasLength(2));
    });

    test('pages with start when the server allows it', () async {
      // About 270 rows: 6 pages, under AstraApi.maxPages.
      final astra = await source(options: {'pageSize': 50});
      final entries = await astra.entriesFor(defaultSimStart);
      expect(entries, hasLength(roomEvents().length));
      expect(astra.lastReport!.truncated, isFalse);
      expect(astra.lastReport!.rowsReceived, mocks.sim.campus.schedule.length);
    });

    test('marks the day truncated when paging returns nothing', () async {
      final astra = await source(
        mock: const AstraMockSource(honourStartOffset: false),
        options: {'pageSize': 10},
      );
      final entries = await astra.entriesFor(defaultSimStart);
      expect(entries.length, lessThanOrEqualTo(10));
      expect(astra.lastReport!.truncated, isTrue);
      expect(astra.health.status, SourceStatus.degraded);
      expect(astra.health.message, contains('10 were read'));
    });

    test('event states filter events but keep class sections', () async {
      final scheduled = await source(
        options: {
          'eventStates': ['Scheduled'],
        },
      );
      expect(
        await scheduled.entriesFor(defaultSimStart),
        hasLength(roomEvents().length),
      );
      final tentative = await source(
        options: {
          'eventStates': ['Tentative'],
        },
      );
      final entries = await tentative.entriesFor(defaultSimStart);
      final sections = roomEvents().where((e) => e.eventType != 'Meeting');
      expect(sections, isNotEmpty);
      expect(entries, hasLength(sections.length));
      expect(entries.where((e) => e.eventType == 'Meeting'), isEmpty);
    });

    test('another day has no bookings', () async {
      final astra = await source();
      final entries = await astra.entriesFor(
        defaultSimStart.add(const Duration(days: 1)),
      );
      expect(entries, isEmpty);
    });

    test('testConnection signs in and reports ok', () async {
      final astra = await source();
      final health = await astra.testConnection();
      expect(health.status, SourceStatus.ok);
      expect(astra.isSignedIn, isTrue);
    });

    test('a wrong password is not retried for 30 minutes', () async {
      var now = DateTime(2026, 12, 23, 10);
      await withClock(Clock(() => now), () async {
        final astra = await source(secret: 'wrong-Pa55word!');
        await expectLater(
          astra.entriesFor(defaultSimStart),
          throwsA(isA<SourceAuthException>()),
        );
        expect(recorder.posts, hasLength(1));

        now = now.add(const Duration(minutes: 29));
        final health = await astra.testConnection();
        expect(health.status, SourceStatus.authFailed);
        expect(health.message, contains('will not be tried again'));
        expect(health.message, isNot(contains('wrong-Pa55word!')));
        expect(recorder.posts, hasLength(1));

        now = now.add(const Duration(minutes: 2));
        await astra.testConnection();
        expect(recorder.posts, hasLength(2));
      });
    });

    test('an unreachable server is reported, not thrown', () async {
      final astra = createAstraSource(
        astraConfig(Uri.parse('http://127.0.0.1:9/astra/')),
        InMemorySecretResolver({secretRef: password}),
        allowInsecureLoopback: true,
      );
      addTearDown(astra.close);
      final health = await astra.testConnection();
      expect(health.status, SourceStatus.unreachable);
    });
  });

  group('configuration', () {
    Future<SourceHealth> healthOf(SourceConfig config) async {
      final astra = createAstraSource(
        config,
        InMemorySecretResolver({secretRef: password}),
        inner: MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(astra.close);
      return astra.testConnection();
    }

    final base = Uri.parse('https://schedule.example.edu/Astra/');

    test('missing URL, user, secret or bad sign-in path', () async {
      for (final config in [
        astraConfig(null),
        astraConfig(base, ref: null),
        astraConfig(base, options: {'username': ''}),
        astraConfig(base, options: {'signInPath': '~api/entity/x'}),
      ]) {
        final health = await healthOf(config);
        expect(health.status, SourceStatus.misconfigured, reason: '$config');
      }
    });

    test('option keys do not look secret, so config export keeps them', () {
      for (final key in [
        'username',
        'signInPath',
        'activityTypeCodes',
        'eventStates',
        'pageSize',
        'userAgent',
        ScheduleFileOptions.path,
        ScheduleFileOptions.format,
        ScheduleFileOptions.csvMapping,
        ScheduleFileOptions.csvPreset,
        ScheduleFileOptions.useCategories,
      ]) {
        expect(Redaction.isSecretKey(key), isFalse, reason: key);
      }
    });

    test('plain http to a real host is refused', () async {
      final health = await healthOf(
        astraConfig(Uri.parse('http://schedule.example.edu/Astra/')),
      );
      expect(health.status, SourceStatus.misconfigured);
    });

    test('a missing keychain entry is a configuration problem', () async {
      final astra = createAstraSource(
        astraConfig(base),
        InMemorySecretResolver(),
        inner: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(astra.close);
      final health = await astra.testConnection();
      expect(health.status, SourceStatus.misconfigured);
    });

    test('a URL without a trailing slash keeps its directory', () async {
      final seen = <Uri>[];
      final astra = createAstraSource(
        astraConfig(Uri.parse('https://schedule.example.edu/Astra')),
        InMemorySecretResolver({secretRef: password}),
        inner: MockClient((request) async {
          seen.add(request.url);
          return http.Response('{"data": []}', 200, request: request);
        }),
      );
      addTearDown(astra.close);
      await astra.testConnection();
      expect(seen.first.path, '/Astra/~api/logon');
      expect(seen.last.path, '/Astra/~api/calendar/calendarList');
    });
  });

  group('read-only rules', () {
    final base = Uri.parse('https://schedule.example.edu/Astra/');

    ReadOnlyHttpClient client() => ReadOnlyHttpClient(
      inner: MockClient((r) async => http.Response('{}', 200)),
      // Even a mistaken allow-list cannot reach the denied paths.
      allowedWrites: [
        AllowedWrite('POST', '/Astra/~api/entity/room'),
        AllowedWrite('POST', '/Astra/~api/logon'),
      ],
      deniedPaths: AstraApi.deniedPaths,
    );

    for (final path in [
      '~api/entity/room',
      '~api/entity',
      '~api/entity/instructor/1',
      '~api/entity/person/1',
      '~api/query/instructor',
      '~api/query/person',
      '~api/query/user',
      '%7Eapi/entity/room',
    ]) {
      for (final method in ['GET', 'POST']) {
        test('$method $path is denied', () {
          expect(
            () => client().checkAllowed(method, base.resolve(path)),
            throwsA(isA<ReadOnlyViolation>()),
          );
        });
      }
    }

    test('the sign-in POST and calendar GET are allowed', () {
      client().checkAllowed('POST', base.resolve('~api/logon'));
      client().checkAllowed('GET', base.resolve('~api/calendar/calendarList'));
      client().checkAllowed('GET', base.resolve('~api/query/room'));
    });

    test('the adapter sends nothing but its sign-in POST', () async {
      final methods = <String>[];
      final astra = AstraSource(
        id: 'astra',
        baseUrl: base,
        username: 'svc',
        secretRef: secretRef,
        secrets: InMemorySecretResolver({secretRef: password}),
        inner: MockClient((request) async {
          methods.add('${request.method} ${request.url.path}');
          return http.Response('{"data": []}', 200, request: request);
        }),
      );
      addTearDown(astra.close);
      await astra.entriesFor(DateTime(2027, 1, 11));
      expect(methods.where((m) => !m.startsWith('GET ')), [
        'POST /Astra/~api/logon',
      ]);
    });

    test('the requested fields pass the person-field guard', () {
      AstraApi.checkNoPersonFields(AstraApi.calendarFields);
      expect(
        () => AstraApi.checkNoPersonFields([
          const AstraField(
            'Teacher',
            'SectionMeetInstanceByActivityId.SectionMeeting.PrimaryInstructor'
                '.Name',
          ),
        ]),
        throwsStateError,
      );
      for (final path in [
        'ActivityName',
        'Description',
        'EventMeetingByActivityId.Event.Customer.Name',
        'CreatedBy',
      ]) {
        expect(
          () => AstraApi.checkNoPersonFields([AstraField.plain(path)]),
          throwsStateError,
          reason: path,
        );
      }
    });
  });

  group('session handling with a fake server', () {
    final base = Uri.parse('https://schedule.example.edu/Astra/');

    AstraSource astraWith(
      Future<http.Response> Function(http.Request) handler, {
      List<Duration>? slept,
    }) {
      final s = AstraSource(
        id: 'astra',
        baseUrl: base,
        username: 'svc',
        secretRef: secretRef,
        secrets: InMemorySecretResolver({secretRef: password}),
        inner: MockClient(handler),
        sleep: (d) async => slept?.add(d),
      );
      addTearDown(s.close);
      return s;
    }

    http.Response ok(http.Request r, Object body, {String? cookie}) =>
        http.Response(
          jsonEncode(body),
          200,
          request: r,
          headers: {'content-type': 'application/json', 'set-cookie': ?cookie},
        );

    test('keeps cookies and sends them on queries', () async {
      final cookies = <String?>[];
      final astra = astraWith((r) async {
        if (r.method == 'POST') {
          return ok(
            r,
            {'ok': true},
            cookie:
                'ASP.NET_SessionId=abc; path=/; HttpOnly, '
                '.ASPXAUTH=xyz; expires=Wed, 01-Jan-2031 00:00:00 GMT; path=/',
          );
        }
        cookies.add(r.headers['cookie']);
        return ok(r, {'data': <Object>[]});
      });
      await astra.entriesFor(DateTime(2027, 1, 11));
      expect(cookies, everyElement('ASP.NET_SessionId=abc; .ASPXAUTH=xyz'));
    });

    test('an HTML sign-in page means the session ended', () async {
      var posts = 0;
      var gets = 0;
      final astra = astraWith((r) async {
        if (r.method == 'POST') {
          posts++;
          return ok(r, {});
        }
        gets++;
        // The probe after sign-in passes; the day query gets a SAML page
        // once, then data.
        if (gets == 2) {
          return http.Response(
            '<html><form><input name="SAMLRequest"></form></html>',
            200,
            request: r,
            headers: {'content-type': 'text/html'},
          );
        }
        return ok(r, {'data': <Object>[]});
      });
      await astra.entriesFor(DateTime(2027, 1, 11));
      expect(posts, 2);
    });

    test('a sign-in redirect to another host is an SSO problem', () async {
      final astra = astraWith(
        (r) async => http.Response(
          '',
          302,
          request: r,
          headers: {'location': 'https://idp.example.edu/idp/profile/SAML2'},
        ),
      );
      final health = await astra.testConnection();
      expect(health.status, SourceStatus.authFailed);
      expect(health.message, contains('local Astra account'));
    });

    test('retries 429 and 5xx after 2 and 6 seconds', () async {
      final slept = <Duration>[];
      var gets = 0;
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        gets++;
        if (gets == 2 || gets == 3) {
          return http.Response('busy', gets == 2 ? 429 : 503, request: r);
        }
        return ok(r, {'data': <Object>[]});
      }, slept: slept);
      await astra.entriesFor(DateTime(2027, 1, 11));
      expect(slept, [const Duration(seconds: 2), const Duration(seconds: 6)]);
    });

    test('a JSON error without data is a failed fetch', () async {
      var gets = 0;
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        gets++;
        if (gets == 1) return ok(r, {'data': <Object>[]});
        return ok(r, {'Message': 'Bad filter', 'ErrorCode': 'X'});
      });
      await expectLater(
        astra.entriesFor(DateTime(2027, 1, 11)),
        throwsA(isA<SourceProtocolException>()),
      );
      expect(astra.health.status, SourceStatus.degraded);
    });

    // A calendarList row as a JSON object keyed by alias.
    Map<String, Object?> row(
      String id, {
      String room = '101',
      Object start = 480,
    }) => {
      'ActivityId': id,
      'StartDate': '2027-01-11T00:00:00',
      'EndDate': '2027-01-11T00:00:00',
      'StartMinute': start,
      'EndMinute': 530,
      'ActivityTypeCode': 1,
      'BuildingCode': 'SCI',
      'RoomNumber': room,
      'MeetingType': 'LEC',
    };

    test('JSON sent as text/html is data, not a sign-in page', () async {
      // Older ASP.NET handlers label JSON as text/html.
      var posts = 0;
      final astra = astraWith((r) async {
        if (r.method == 'POST') {
          posts++;
          return ok(r, {});
        }
        return http.Response(
          jsonEncode({
            'data': [row('a1')],
          }),
          200,
          request: r,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final entries = await astra.entriesFor(DateTime(2027, 1, 11));
      expect(entries.single.locationText, 'SCI 101');
      expect(posts, 1);
      expect(astra.health.status, SourceStatus.ok);
    });

    test('a server that ignores start is not read twice', () async {
      var queries = 0;
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        if (r.url.queryParameters['filter'] == null) {
          return ok(r, {'data': <Object>[]});
        }
        queries++;
        // Always the first two rows, whatever `start` says.
        return ok(r, {
          'totalRecords': 5,
          'data': [row('a1'), row('a2', room: '102')],
        });
      });
      final entries = await astra.entriesFor(DateTime(2027, 1, 11));
      expect(entries, hasLength(2));
      expect(queries, 2);
      final report = astra.lastReport!;
      expect(report.truncated, isTrue);
      expect(report.rowsReceived, 2);
      expect(astra.health.status, SourceStatus.degraded);
      expect(astra.health.message, contains('2 were read'));
    });

    test('one activity in two rooms keeps both rooms', () async {
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        return ok(r, {
          'data': [row('a1'), row('a1', room: '102'), row('a1')],
        });
      });
      final entries = await astra.entriesFor(DateTime(2027, 1, 11));
      expect(entries.map((e) => e.locationText), ['SCI 101', 'SCI 102']);
    });

    test('rows with unreadable times make the health degraded', () async {
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        return ok(r, {
          'data': [row('a1'), row('a2', start: 'soon')],
        });
      });
      final entries = await astra.entriesFor(DateTime(2027, 1, 11));
      expect(entries, hasLength(1));
      expect(astra.health.status, SourceStatus.degraded);
      expect(astra.health.message, contains('1 of 2 bookings'));
    });

    test('a UTC day is read as the local day it falls on', () async {
      final filters = <String>[];
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        final filter = r.url.queryParameters['filter'];
        if (filter != null) filters.add(filter);
        return ok(r, {'data': <Object>[]});
      });
      await astra.entriesFor(DateTime(2027, 1, 11, 23, 59).toUtc());
      expect(filters.single, contains('(StartDate>="2027-01-11T00:00:00")'));
    });

    test('requests the local day as a half-open StartDate range', () async {
      final filters = <String>[];
      final astra = astraWith((r) async {
        if (r.method == 'POST') return ok(r, {});
        final filter = r.url.queryParameters['filter'];
        if (filter != null) filters.add(filter);
        return ok(r, {'data': <Object>[]});
      });
      await astra.entriesFor(DateTime(2027, 1, 11, 23, 59));
      expect(filters.single, contains('(StartDate>="2027-01-11T00:00:00")'));
      expect(filters.single, contains('(StartDate<"2027-01-12T00:00:00")'));
      expect(filters.single, contains('(ActivityTypeCode in (1,2))'));
    });
  });
}
