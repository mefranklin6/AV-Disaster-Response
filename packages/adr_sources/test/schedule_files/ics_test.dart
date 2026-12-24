import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:test/test.dart';

/// Wraps VEVENT bodies in a calendar with CRLF line endings.
String calendar(List<String> events) => [
  'BEGIN:VCALENDAR',
  'VERSION:2.0',
  'PRODID:-//Test//EN',
  for (final e in events) ...[
    'BEGIN:VEVENT',
    ...e.trim().split('\n'),
    'END:VEVENT',
  ],
  'END:VCALENDAR',
  '',
].join('\r\n');

List<ScheduleEntry> on(String ics, DateTime day) =>
    parseIcs(ics).entriesOn(day, sourceId: 'ics');

void main() {
  final jan11 = DateTime(2027, 1, 11, 12);

  group('basic events', () {
    test('LOCATION, DTSTART, DTEND and CATEGORIES', () {
      final ics = calendar([
        '''
UID:one@example.edu
DTSTART:20270111T090000
DTEND:20270111T095000
LOCATION:Science Hall\\, Room 124
CATEGORIES:Lecture,Exam
''',
      ]);
      final e = on(ics, jan11).single;
      expect(e.sourceId, 'ics');
      expect(e.locationText, 'Science Hall, Room 124');
      expect(e.start, DateTime(2027, 1, 11, 9));
      expect(e.end, DateTime(2027, 1, 11, 9, 50));
      expect(e.eventType, 'Lecture');
      expect(e.headcount, isNull);
    });

    test('categories can be turned off', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'CATEGORIES:Lecture',
      ]);
      final cal = parseIcs(ics, useCategoriesAsEventType: false);
      expect(cal.entriesOn(jan11, sourceId: 's').single.eventType, isNull);
    });

    test('folded lines are unfolded (space and tab)', () {
      const ics =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\n'
          'DTSTART:20270111T0\r\n'
          ' 90000\r\n'
          'DTEND:20270111T100000\r\n'
          'LOCATION:Science H\r\n'
          '\tall 124\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';
      final e = on(ics, jan11).single;
      expect(e.start, DateTime(2027, 1, 11, 9));
      expect(e.locationText, 'Science Hall 124');
    });

    test('LF-only files and lower-case values', () {
      const ics =
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\ndtstart:20270111t090000\n'
          'DTEND:20270111T100000\nLOCATION:A\nEND:VEVENT\nEND:VCALENDAR\n';
      expect(on(ics, jan11), hasLength(1));
    });

    test('TZID times are read as this PC\'s wall-clock time', () {
      // No time zone database: the TZID is not converted. Correct when the
      // campus and the PC share a zone (documented in parseIcs).
      final ics = calendar([
        'DTSTART;TZID=America/New_York:20270111T090000\n'
            'DTEND;TZID="America/New_York":20270111T100000\n'
            'LOCATION:A',
      ]);
      final e = on(ics, jan11).single;
      expect(e.start.isUtc, isFalse);
      expect(e.start, DateTime(2027, 1, 11, 9));
      expect(e.end, DateTime(2027, 1, 11, 10));
    });

    test('UTC times are exact moments', () {
      final ics = calendar([
        'DTSTART:20270111T170000Z\nDTEND:20270111T180000Z\nLOCATION:A',
      ]);
      final utc = DateTime.utc(2027, 1, 11, 17);
      final e = on(ics, utc.toLocal()).single;
      expect(e.start.isAtSameMomentAs(utc), isTrue);
      expect(e.end.difference(e.start), const Duration(hours: 1));
    });

    test('DURATION, and no end at all', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDURATION:PT1H15M\nLOCATION:A',
        'DTSTART:20270111T130000\nLOCATION:B',
        'DTSTART:20270111T220000\nDURATION:P1DT2H\nLOCATION:C',
      ]);
      final entries = on(ics, jan11);
      expect(entries[0].end, DateTime(2027, 1, 11, 10, 15));
      expect(entries[1].end, entries[1].start);
      expect(entries[2].end, DateTime(2027, 1, 13, 0));
    });

    test('all-day events are counted and ignored', () {
      final ics = calendar([
        'DTSTART;VALUE=DATE:20270111\nDTEND;VALUE=DATE:20270112\n'
            'LOCATION:Campus',
        'DTSTART:20270111\nLOCATION:Campus',
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A',
      ]);
      final cal = parseIcs(ics);
      expect(cal.ignoredAllDay, 2);
      expect(cal.issues, isEmpty);
      expect(cal.entriesOn(jan11, sourceId: 's'), hasLength(1));
    });

    test('cancelled events are skipped', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'STATUS:CANCELLED',
      ]);
      final cal = parseIcs(ics);
      expect(cal.cancelled, 1);
      expect(cal.entriesOn(jan11, sourceId: 's'), isEmpty);
    });

    test('an event over midnight shows on both days', () {
      final ics = calendar([
        'DTSTART:20270111T220000\nDTEND:20270112T010000\nLOCATION:A',
      ]);
      expect(on(ics, jan11), hasLength(1));
      expect(on(ics, DateTime(2027, 1, 12)), hasLength(1));
      expect(on(ics, DateTime(2027, 1, 13)), isEmpty);
    });

    test('problems are reported with the BEGIN line', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000',
        'DTEND:20270111T100000\nLOCATION:B',
        'DTSTART:2027-01-11\nLOCATION:C',
        'DTSTART:20270111T090000\nDTEND:20270111T080000\nLOCATION:D',
      ]);
      final issues = parseIcs(ics).issues;
      expect(issues.map((i) => i.line), [4, 8, 12, 16]);
      expect(issues[0].reason, contains('LOCATION'));
      expect(issues[1].reason, contains('DTSTART'));
    });

    test('an unclosed VALARM does not swallow the next events', () {
      const ics =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\nDTSTART:20270111T090000\r\nLOCATION:A\r\n'
          'BEGIN:VALARM\r\nDESCRIPTION:Remind Quill Example\r\n'
          'LOCATION:Quill Example office\r\n'
          'END:VEVENT\r\n'
          'BEGIN:VEVENT\r\nDTSTART:20270111T100000\r\nLOCATION:B\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';
      final cal = parseIcs(ics);
      expect(cal.issues, isEmpty);
      expect(on(ics, jan11).map((e) => e.locationText), ['A', 'B']);
    });

    test('an unclosed VEVENT is reported, not mixed into the next', () {
      const ics =
          'BEGIN:VCALENDAR\r\n'
          'BEGIN:VEVENT\r\nDTSTART:20270111T090000\r\nLOCATION:A\r\n'
          'BEGIN:VEVENT\r\nDTSTART:20270111T100000\r\n'
          'DTEND:20270111T110000\r\nLOCATION:B\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR\r\n';
      final cal = parseIcs(ics);
      expect(cal.issues.single.line, 2);
      expect(cal.issues.single.reason, contains('not closed'));
      final e = on(ics, jan11).single;
      expect(e.locationText, 'B');
      expect(e.start, DateTime(2027, 1, 11, 10));
      expect(e.end, DateTime(2027, 1, 11, 11));
    });

    test('a long CATEGORIES value is dropped, not shortened', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'CATEGORIES:Retirement reception for Quill Example and friends',
      ]);
      expect(on(ics, jan11).single.eventType, isNull);
    });

    test('a file that is not iCalendar says so', () {
      final cal = parseIcs('Location,Start\nA,9:00\n');
      expect(cal.events, isEmpty);
      expect(cal.issues.single.reason, contains('not an iCalendar'));
    });
  });

  group('recurrence', () {
    test('WEEKLY with BYDAY and UNTIL', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T095000\nLOCATION:A\n'
            'RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;UNTIL=20270129T235959',
      ]);
      final cal = parseIcs(ics);
      List<int> days(int from, int to) => [
        for (var d = from; d <= to; d++)
          if (cal.entriesOn(DateTime(2027, 1, d), sourceId: 's').isNotEmpty) d,
      ];
      expect(days(1, 31), [11, 13, 15, 18, 20, 22, 25, 27, 29]);
      final e = cal.entriesOn(DateTime(2027, 1, 20), sourceId: 's').single;
      expect(e.start, DateTime(2027, 1, 20, 9));
      expect(e.end, DateTime(2027, 1, 20, 9, 50));
    });

    test('WEEKLY with INTERVAL and COUNT', () {
      final ics = calendar([
        'DTSTART:20270112T140000\nDTEND:20270112T150000\nLOCATION:A\n'
            'RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;COUNT=5',
      ]);
      final cal = parseIcs(ics);
      final days = [
        for (
          var d = DateTime(2027, 1, 1);
          d.isBefore(DateTime(2027, 3, 1));
          d = DateTime(d.year, d.month, d.day + 1)
        )
          if (cal.entriesOn(d, sourceId: 's').isNotEmpty) '${d.month}/${d.day}',
      ];
      expect(days, ['1/12', '1/14', '1/26', '1/28', '2/9']);
    });

    test('DAILY with COUNT, a DATE UNTIL and BYDAY as a filter', () {
      final ics = calendar([
        'DTSTART:20270111T080000\nDTEND:20270111T083000\nLOCATION:A\n'
            'RRULE:FREQ=DAILY;COUNT=3',
        'DTSTART:20270111T100000\nDTEND:20270111T103000\nLOCATION:B\n'
            'RRULE:FREQ=DAILY;UNTIL=20270115;BYDAY=MO,TU,WE,TH,FR',
      ]);
      final cal = parseIcs(ics);
      String at(int day) => cal
          .entriesOn(DateTime(2027, 1, day), sourceId: 's')
          .map((e) => e.locationText)
          .join();
      expect(
        [for (var d = 10; d <= 19; d++) at(d)],
        ['', 'AB', 'AB', 'AB', 'B', 'B', '', '', '', ''],
      );
    });

    test('EXDATE removes instances, by time or by date', () {
      final ics = calendar([
        'DTSTART;TZID=Campus/Local:20270111T090000\n'
            'DTEND;TZID=Campus/Local:20270111T100000\nLOCATION:A\n'
            'RRULE:FREQ=DAILY;COUNT=5\n'
            'EXDATE;TZID=Campus/Local:20270112T090000,20270113T090000\n'
            'EXDATE;VALUE=DATE:20270114',
      ]);
      final cal = parseIcs(ics);
      final days = [
        for (var d = 11; d <= 16; d++)
          if (cal.entriesOn(DateTime(2027, 1, d), sourceId: 's').isNotEmpty) d,
      ];
      expect(days, [11, 15]);
    });

    test('RECURRENCE-ID moves one instance; a cancelled one hides it', () {
      final ics = calendar([
        'UID:series-1@example.edu\nDTSTART:20270111T090000\n'
            'DTEND:20270111T100000\nLOCATION:A\nRRULE:FREQ=DAILY;COUNT=4',
        'UID:series-1@example.edu\nRECURRENCE-ID:20270112T090000\n'
            'DTSTART:20270112T140000\nDTEND:20270112T150000\nLOCATION:B',
        'UID:series-1@example.edu\nRECURRENCE-ID:20270113T090000\n'
            'DTSTART:20270113T090000\nDTEND:20270113T100000\nLOCATION:A\n'
            'STATUS:CANCELLED',
      ]);
      final cal = parseIcs(ics);
      final moved = cal.entriesOn(DateTime(2027, 1, 12), sourceId: 's');
      expect(moved.map((e) => (e.locationText, e.start.hour)), [('B', 14)]);
      expect(cal.entriesOn(DateTime(2027, 1, 13), sourceId: 's'), isEmpty);
      expect(cal.entriesOn(DateTime(2027, 1, 14), sourceId: 's'), hasLength(1));
      expect(cal.events.every((e) => e.uidHash?.length == 64), isTrue);
    });

    test('RDATE adds instances', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'RDATE:20270120T130000',
      ]);
      final e = on(ics, DateTime(2027, 1, 20)).single;
      expect(e.start, DateTime(2027, 1, 20, 13));
      expect(e.end, DateTime(2027, 1, 20, 14));
    });

    test('an RDATE equal to a rule occurrence counts once', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'RRULE:FREQ=DAILY;COUNT=3\nRDATE:20270112T090000',
      ]);
      expect(on(ics, DateTime(2027, 1, 12)), hasLength(1));
    });

    test('unsupported rules keep only the first occurrence', () {
      final ics = calendar([
        'DTSTART:20270111T090000\nDTEND:20270111T100000\nLOCATION:A\n'
            'RRULE:FREQ=MONTHLY;BYDAY=2MO',
        'DTSTART:20270111T110000\nDTEND:20270111T120000\nLOCATION:B\n'
            'RRULE:FREQ=WEEKLY;BYSETPOS=1;BYDAY=MO',
      ]);
      final cal = parseIcs(ics);
      expect(cal.issues, hasLength(2));
      expect(cal.issues.every((i) => !i.skipped), isTrue);
      expect(cal.entriesOn(jan11, sourceId: 's'), hasLength(2));
      expect(cal.entriesOn(DateTime(2027, 1, 18), sourceId: 's'), isEmpty);
    });

    test('wall-clock time holds across a daylight-saving change', () {
      // 2027-03-14 is a US changeover; wherever the PC is, a local 09:00
      // series stays at 09:00.
      final ics = calendar([
        'DTSTART:20270312T090000\nDTEND:20270312T100000\nLOCATION:A\n'
            'RRULE:FREQ=DAILY;COUNT=5',
      ]);
      for (var d = 12; d <= 16; d++) {
        final e = on(ics, DateTime(2027, 3, d)).single;
        expect((e.start.day, e.start.hour, e.start.minute), (d, 9, 0));
      }
    });

    test('a long-running series is expanded quickly', () {
      final ics = calendar([
        'DTSTART:19900101T080000\nDTEND:19900101T090000\nLOCATION:A\n'
            'RRULE:FREQ=DAILY',
      ]);
      final watch = Stopwatch()..start();
      expect(on(ics, jan11), hasLength(1));
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('privacy', () {
    test('people, titles, descriptions, alarms and X- data are dropped', () {
      const names = ['Dana Fictional', 'Lee Sample', 'Quill Example'];
      final ics = calendar([
        '''
UID:priv-1@mail.example.edu
DTSTART:20270111T090000
DTEND:20270111T100000
SUMMARY:Office hours with Dana Fictional
DESCRIPTION:Contact Lee Sample for access
ORGANIZER;CN="Dana Fictional":mailto:dana@example.edu
ATTENDEE;CN=Lee Sample;ROLE=REQ-PARTICIPANT:mailto:lee@example.edu
CONTACT:Quill Example\\, ext. 5555
COMMENT:Quill Example will lock up
URL:https://example.edu/people/dana
X-INSTRUCTOR:Dana Fictional
LOCATION:SCI 124
BEGIN:VALARM
ACTION:DISPLAY
DESCRIPTION:Remind Lee Sample
LOCATION:Lee Sample's office
END:VALARM
''',
      ]);
      final cal = parseIcs(ics);
      final entries = cal.entriesOn(jan11, sourceId: 's');
      expect(entries.single.locationText, 'SCI 124');
      final text = [
        jsonEncode([for (final e in entries) e.toJson()]),
        ...entries.map((e) => '$e'),
        ...cal.issues.map((i) => '$i'),
        for (final e in cal.events) '${e.location} ${e.eventType} ${e.uidHash}',
      ].join('\n');
      for (final name in [...names, 'Office hours', 'mail.example.edu']) {
        expect(text, isNot(contains(name)));
      }
    });

    test('issue reasons never quote the file', () {
      final ics = calendar([
        'DTSTART:Dana Fictional\nLOCATION:A',
        'DTSTART:20270111T090000\nDURATION:Lee Sample\nLOCATION:B',
        'DTSTART:20270111T090000\nLOCATION:C\nRRULE:FREQ=Quill',
        'DTSTART:20270111T090000\nLOCATION:D\nRRULE:FREQ=DAILY;DANA=1',
      ]);
      final cal = parseIcs(ics);
      expect(cal.issues, hasLength(4));
      final issues = cal.issues.map((i) => '$i').join().toLowerCase();
      expect(issues, isNot(contains('dana')));
      expect(issues, isNot(contains('lee')));
      expect(issues, isNot(contains('quill')));
    });
  });
}
