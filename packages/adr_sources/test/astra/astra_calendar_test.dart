import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:test/test.dart';

void main() {
  const requested = AstraApi.calendarFields;

  AstraCalendarPage parse(Object? body) =>
      parseAstraCalendarPage(body, requested: requested, sourceId: 'astra');

  // A row in calendarFields order.
  List<Object?> row({
    String id = 'a1',
    String date = '2027-01-11T00:00:00',
    String? endDate,
    Object start = 480,
    Object end = 530,
    Object type = 1,
    String? building = 'SCI',
    Object? room = '101',
    String? state,
    String? meeting = 'LEC',
    String? eventType,
    Object? cancelled = false,
    Object? enrollment = 42,
    Object? max = 45,
    Object? attendance,
  }) => [
    id,
    date,
    endDate ?? date,
    start,
    end,
    type,
    building,
    room,
    state,
    meeting,
    eventType,
    cancelled,
    enrollment,
    max,
    attendance,
  ];

  test('the documented example rows', () {
    final page = parse({
      'totalRecords': 2,
      'data': [
        row(),
        row(
          id: 'a2',
          start: 720,
          end: 840,
          type: 2,
          building: 'LIB',
          room: '210',
          state: 'Scheduled',
          meeting: null,
          eventType: 'Meeting',
          cancelled: null,
          enrollment: null,
          max: null,
          attendance: 30,
        ),
      ],
    });
    expect(page.totalRecords, 2);
    expect(page.rowCount, 2);
    final (id1, first) = page.entries[0];
    expect(id1, 'a1');
    expect(first.locationText, 'SCI 101');
    expect(first.start, DateTime(2027, 1, 11, 8));
    expect(first.end, DateTime(2027, 1, 11, 8, 50));
    expect(first.eventType, 'LEC');
    expect(first.headcount, 42);
    final (_, second) = page.entries[1];
    expect(second.locationText, 'LIB 210');
    expect(second.eventType, 'Meeting');
    expect(second.headcount, 30);
  });

  test('cancelled rows (true or 1) and cancelled states are skipped', () {
    final page = parse({
      'data': [
        row(cancelled: true),
        row(cancelled: 1),
        row(cancelled: '1'),
        row(type: 2, state: 'Cancelled', cancelled: null),
        row(cancelled: 0),
      ],
    });
    expect(page.skippedCancelled, 4);
    expect(page.entries, hasLength(1));
  });

  test('rows with no location or bad times are counted, not kept', () {
    final page = parse({
      'data': [
        row(building: null, room: null),
        row(date: 'soon'),
        row(start: 'eight'),
        row(start: 600, end: 500),
        row(start: 2000),
        'not a row',
      ],
    });
    expect(page.entries, isEmpty);
    expect(page.skippedNoLocation, 1);
    expect(page.skippedInvalid, 5);
  });

  test('numeric room numbers and a lone room are kept', () {
    final page = parse({
      'data': [row(room: 124), row(building: null, room: 'B05')],
    });
    expect(page.entries.map((e) => e.$2.locationText), ['SCI 124', 'B05']);
  });

  test('minute 1440 ends at the next midnight', () {
    final page = parse({
      'data': [row(start: 1320, end: 1440)],
    });
    expect(page.entries.single.$2.end, DateTime(2027, 1, 12));
  });

  test('times are wall-clock local, also on daylight-saving days', () {
    // 2027-03-14 and 2027-11-07 are US changeover days; the wall-clock
    // hour must hold whatever the PC's zone.
    for (final date in ['2027-03-14T00:00:00', '2027-11-07T00:00:00']) {
      final page = parse({
        'data': [row(date: date, start: 480, end: 600)],
      });
      final entry = page.entries.single.$2;
      expect(entry.start.isUtc, isFalse);
      expect((entry.start.hour, entry.start.minute), (8, 0));
      expect((entry.end.hour, entry.end.minute), (10, 0));
    }
  });

  test('headcount falls back from enrollment to the cap', () {
    final page = parse({
      'data': [
        row(enrollment: null, max: 45),
        row(enrollment: '0', max: '30'),
        row(enrollment: null, max: null),
      ],
    });
    expect(page.entries.map((e) => e.$2.headcount), [45, 30, null]);
  });

  test('a fields key maps columns by alias or full spec', () {
    final names = [for (final f in requested) f.spec].reversed.toList();
    final values = row(meeting: 'LAB').reversed.toList();
    final page = parse({
      'fields': ['Instructor', ...names].join(','),
      'data': [
        ['Pat Example', ...values],
      ],
    });
    final entry = page.entries.single.$2;
    expect(entry.locationText, 'SCI 101');
    expect(entry.eventType, 'LAB');
  });

  test('person columns sent unasked never reach the entries', () {
    const names = ['Dana Fictional', 'Retirement reception for Lee Sample'];
    final page = parse({
      'fields': [
        ...requested.map((f) => f.alias),
        'InstructorName',
        'ActivityName',
      ].join(','),
      'data': [
        [...row(), ...names],
      ],
    });
    final asObjects = parse({
      'data': [
        {
          for (var i = 0; i < requested.length; i++)
            requested[i].alias: row()[i],
          'InstructorName': names[0],
          'ActivityName': names[1],
          'Description': 'Taught by ${names[0]}',
        },
      ],
    });
    final noFieldsKey = parse({
      'data': [
        [...row(), ...names],
      ],
    });
    for (final result in [page, asObjects, noFieldsKey]) {
      final entry = result.entries.single.$2;
      final text = '${jsonEncode(entry.toJson())} $entry';
      for (final name in names) {
        expect(text, isNot(contains(name)));
      }
      expect(text, isNot(contains('Fictional')));
      expect(text, isNot(contains('Lee Sample')));
    }
  });

  test('a body without a data list is a protocol error', () {
    for (final body in [
      {'Message': 'Session expired', 'ErrorCode': 'Auth'},
      '<html>error</html>',
      null,
      [1, 2],
    ]) {
      expect(() => parse(body), throwsA(isA<SourceProtocolException>()));
    }
  });

  test('the day filter matches the documented form', () {
    expect(
      AstraApi.dayFilter(DateTime(2027, 1, 11), DateTime(2027, 1, 12)),
      '(StartDate>="2027-01-11T00:00:00")&&(StartDate<"2027-01-12T00:00:00")'
      '&&(ActivityTypeCode in (1,2))',
    );
  });

  test('event states limit events only, never class sections', () {
    // A bare `&&(CurrentState in (...))` would drop every section whose
    // state is empty.
    expect(
      AstraApi.dayFilter(
        DateTime(2027, 1, 11),
        DateTime(2027, 1, 12),
        states: ['Scheduled', 'Say "hi"'],
      ),
      endsWith(
        '&&((ActivityTypeCode!=2)||'
        '(CurrentState in ("Scheduled","Say \\"hi\\"")))',
      ),
    );
  });

  test('denied paths cover spelling variants of the Entity API', () {
    final base = Uri.parse('https://schedule.example.edu/Astra/');
    bool denied(String path) =>
        AstraApi.deniedPaths.any((d) => d.matches(base.resolve(path).path));
    for (final path in [
      '~api/entity',
      '~api//entity/room',
      '~api/entity;x',
      '~api/entity.json',
      '~api/entity%2Froom',
      '%7Eapi/Entity',
      '~api//query/user',
      '~api/query/users;x',
      '~api/query/account',
    ]) {
      expect(denied(path), isTrue, reason: path);
    }
    for (final path in [
      '~api/calendar/calendarList',
      '~api/query/room',
      '~api/logon',
      'Logon.ashx',
    ]) {
      expect(denied(path), isFalse, reason: path);
    }
  });
}
