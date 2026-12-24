import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  const astra = AstraMockSource();
  late MockServersHandle mocks;
  late Uri base;

  Future<MockServersHandle> start([AstraMockSource source = astra]) async {
    final handle = await startMockServers(sources: [source]);
    addTearDown(handle.close);
    return handle;
  }

  setUp(() async {
    mocks = await start();
    base = mocks.uriFor(astra).replace(path: '${astra.mountPrefix}/');
  });

  Future<String> signIn({String path = '~api/logon'}) async {
    final res = await http.post(
      base.resolve(path),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(astra.fakeCredentials),
    );
    expect(res.statusCode, 200, reason: res.body);
    final cookies = res.headers['set-cookie']!;
    expect(cookies, contains(AstraMockSource.authCookie));
    expect(cookies, contains(AstraMockSource.sessionCookie));
    final auth = RegExp(r'\.ASPXAUTH=([^;]+)').firstMatch(cookies)![1]!;
    return '${AstraMockSource.authCookie}=$auth';
  }

  Uri calendar({
    String fields = 'ActivityId,StartDate,StartMinute,BuildingCode',
    String? filter,
    int start = 0,
    int limit = 5000,
  }) => base
      .resolve('~api/calendar/calendarList')
      .replace(
        queryParameters: {
          'action': 'get',
          'fields': fields,
          'filter': ?filter,
          'start': '$start',
          'limit': '$limit',
        },
      );

  final day = defaultSimStart;
  String date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}T00:00:00';
  final dayFilter =
      '(StartDate>="${date(day)}")&&'
      '(StartDate<"${date(day.add(const Duration(days: 1)))}")';

  Future<Map<String, Object?>> getJson(Uri url, String cookie) async {
    final res = await http.get(url, headers: {'cookie': cookie});
    expect(res.statusCode, 200, reason: res.body);
    return jsonDecode(res.body) as Map<String, Object?>;
  }

  test('both sign-in paths set session cookies', () async {
    await signIn();
    await signIn(path: 'Logon.ashx');
  });

  test('wrong password is 401 with a JSON message', () async {
    final res = await http.post(
      base.resolve('~api/logon'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'username': 'mock-astra-user', 'password': 'wrong'}),
    );
    expect(res.statusCode, 401);
    expect(jsonDecode(res.body), containsPair('Message', isA<String>()));
    expect(res.headers['set-cookie'], isNull);
  });

  test('without a session, API calls redirect to Logon.aspx', () async {
    final client = http.Client();
    addTearDown(client.close);
    final request = http.Request('GET', calendar())..followRedirects = false;
    final res = await client.send(request);
    expect(res.statusCode, 302);
    expect(res.headers['location'], startsWith('/astra/Logon.aspx'));
  });

  test('calendarList returns the day in requested field order', () async {
    final cookie = await signIn();
    final body = await getJson(calendar(filter: dayFilter), cookie);
    final data = body['data'] as List;
    expect(body['totalRecords'], data.length);
    expect(data, hasLength(mocks.sim.campus.schedule.length));
    final fields = (body['fields'] as String).split(',');
    expect(fields.take(4), [
      'ActivityId',
      'StartDate',
      'StartMinute',
      'BuildingCode',
    ]);
    final first = data.first as List;
    final event = mocks.sim.campus.schedule.first;
    expect(first[1], date(event.start));
    expect(first[2], event.start.hour * 60 + event.start.minute);
  });

  test('aliases rename joined fields', () async {
    final cookie = await signIn();
    final body = await getJson(
      calendar(
        fields:
            'ActivityTypeCode,'
            'Enrollment:SectionMeetInstanceByActivityId.SectionMeeting.Enrollment,'
            'EventType:EventMeetingByActivityId.Event.EventType.Name',
        filter: dayFilter,
      ),
      cookie,
    );
    expect((body['fields'] as String).split(',').take(3), [
      'ActivityTypeCode',
      'Enrollment',
      'EventType',
    ]);
    final rows = (body['data'] as List).cast<List>();
    final sections = rows.where((r) => r[0] == 1);
    final events = rows.where((r) => r[0] == 2);
    expect(sections, isNotEmpty);
    expect(events, isNotEmpty);
    expect(sections.every((r) => r[1] is int && r[2] == null), isTrue);
    expect(events.every((r) => r[1] == null && r[2] == 'Meeting'), isTrue);
  });

  test('rows carry unrequested fake person columns by default', () async {
    final cookie = await signIn();
    final body = await getJson(calendar(filter: dayFilter), cookie);
    expect(
      (body['fields'] as String).split(','),
      containsAll(['ActivityName', 'InstructorName']),
    );
    final names = sampleInstructorNames(mocks.sim);
    final rows = (body['data'] as List).cast<List>();
    expect(rows.every((r) => r.length == 6), isTrue);
    expect(rows.where((r) => names.contains(r.last)), hasLength(rows.length));
  });

  test('filters by day and activity type', () async {
    final cookie = await signIn();
    final other = day.add(const Duration(days: 1));
    final empty = await getJson(
      calendar(
        filter:
            '(StartDate>="${date(other)}")&&'
            '(StartDate<"${date(other.add(const Duration(days: 1)))}")',
      ),
      cookie,
    );
    expect(empty['data'], isEmpty);
    final meetings = await getJson(
      calendar(
        fields: 'ActivityTypeCode',
        filter: '$dayFilter&&(ActivityTypeCode in (2))',
      ),
      cookie,
    );
    final rows = (meetings['data'] as List).cast<List>();
    expect(rows, isNotEmpty);
    expect(rows.every((r) => r.first == 2), isTrue);
  });

  test(
    'a state clause drops stateless sections unless scoped to events',
    () async {
      final cookie = await signIn();
      Future<List<List>> rows(String stateClause) async {
        final body = await getJson(
          calendar(
            fields: 'ActivityTypeCode',
            filter: '$dayFilter&&$stateClause',
          ),
          cookie,
        );
        return (body['data'] as List).cast<List>();
      }

      final bare = await rows('(CurrentState in ("Scheduled"))');
      expect(bare, isNotEmpty);
      expect(bare.every((r) => r.first == 2), isTrue);

      final scoped = await rows(
        '((ActivityTypeCode!=2)||(CurrentState in ("Tentative")))',
      );
      expect(scoped, isNotEmpty);
      expect(scoped.every((r) => r.first == 1), isTrue);
    },
  );

  test('start and limit page the rows', () async {
    final cookie = await signIn();
    final all = await getJson(calendar(filter: dayFilter), cookie);
    final page = await getJson(
      calendar(filter: dayFilter, start: 10, limit: 10),
      cookie,
    );
    expect(page['totalRecords'], all['totalRecords']);
    expect(page['data'], (all['data'] as List).sublist(10, 20));
  });

  test('ignoring start returns nothing past the first page', () async {
    const quirky = AstraMockSource(honourStartOffset: false);
    final handle = await start(quirky);
    base = handle.uriFor(quirky).replace(path: '/astra/');
    final cookie = await signIn();
    final page = await getJson(
      calendar(filter: dayFilter, start: 10, limit: 10),
      cookie,
    );
    expect(page['data'], isEmpty);
    expect(page['totalRecords'], greaterThan(10));
  });

  test('sessions end after the simulated lifetime', () async {
    final cookie = await signIn();
    mocks.sim.advance(const Duration(minutes: 61));
    final client = http.Client();
    addTearDown(client.close);
    final request = http.Request('GET', calendar())
      ..followRedirects = false
      ..headers['cookie'] = cookie;
    final res = await client.send(request);
    expect(res.statusCode, 302);
  });

  test('writes are refused even with a session', () async {
    final cookie = await signIn();
    final res = await http.post(
      base.resolve('~api/entity/room'),
      headers: {'cookie': cookie},
      body: '{}',
    );
    expect(res.statusCode, 405);
  });

  test('query/room lists the rooms Astra knows', () async {
    final cookie = await signIn();
    final body = await getJson(
      base
          .resolve('~api/query/room')
          .replace(
            queryParameters: {
              'fields': 'RoomNumber,Building.BuildingCode',
              'start': '0',
              'limit': '5000',
            },
          ),
      cookie,
    );
    expect(
      body['data'],
      hasLength(mocks.sim.campus.roomsKnownTo(CampusSource.astra).length),
    );
  });
}
