import 'dart:convert';

import 'package:adr_sources/adr_sources.dart';
import 'package:test/test.dart';

void main() {
  group('DateTimeFormat', () {
    DateTimeParts? p(String pattern, String text) =>
        DateTimeFormat(pattern).parse(text);

    test('dates', () {
      expect(p('M/d/yyyy', '1/11/2027')?.day, 11);
      expect(p('M/d/yyyy', '01/11/2027')?.month, 1);
      expect(p('M/d/yy', '1/11/27')?.year, 2027);
      expect(p('yyyy-MM-dd', '2027-01-11')?.month, 1);
      expect(p('d-MMM-yyyy', '11-Jan-2027')?.month, 1);
      expect(p('MMM d, yyyy', 'Sept. 3, 2027')?.month, 9);
      expect(p('EEE, MMM d, yyyy', 'Mon, Jan 11, 2027')?.day, 11);
      expect(p('M/d/yyyy', '2/30/2027'), isNull);
      expect(p('M/d/yyyy', '13/1/2027'), isNull);
      expect(p('yyyy-MM-dd', '2027-1-11'), isNull);
      expect(
        parseWithFormats(
          '03.02.2027',
          ScheduleFormats.defaultDateFormats,
        )?.month,
        2,
      );
    });

    test('times', () {
      expect(p('h:mm a', '8:05 AM')?.minuteOfDay, 485);
      expect(p('h:mm a', '8:05pm')?.minuteOfDay, 20 * 60 + 5);
      expect(p('h:mm a', '12:00 AM')?.minuteOfDay, 0);
      expect(p('h:mm a', '12:30 p.m.')?.minuteOfDay, 12 * 60 + 30);
      expect(p('h a', '9 AM')?.minuteOfDay, 540);
      expect(p('H:mm', '08:00')?.minuteOfDay, 480);
      expect(p('H:mm', '24:00')?.minuteOfDay, 1440);
      expect(p('HHmm', '0800')?.minuteOfDay, 480);
      expect(p('HHmm', '800'), isNull);
      expect(p('h:mm a', '13:00 PM'), isNull);
      expect(p('H:mm', '8:75'), isNull);
    });

    test('iso and minutes', () {
      expect(p('iso', '2027-01-11T00:00:00')?.hour, 0);
      expect(p('iso', '2027-01-11')?.hasTime, isFalse);
      final utc = p('iso', '2027-01-11T16:00:00Z')!;
      expect(utc.instant, DateTime.utc(2027, 1, 11, 16));
      expect(p('minutes', '480')?.minuteOfDay, 480);
      expect(p('minutes', '1441'), isNull);
      expect(p('minutes', '8:00'), isNull);
    });

    test('quoted literals', () {
      expect(
        p("yyyy-MM-dd'T'HH:mm", '2027-01-11T08:30')?.minuteOfDay,
        8 * 60 + 30,
      );
    });

    test('combined formats come from date and time lists', () {
      const formats = ScheduleFormats(
        dateFormats: ['M/d/yyyy'],
        timeFormats: ['h:mm a'],
      );
      expect(formats.dateTimeFormats, ['iso', 'M/d/yyyy h:mm a']);
      expect(ScheduleFormats.fromJson(formats.toJson()), formats);
    });
  });

  group('reader', () {
    test('quotes, doubled quotes, embedded newlines and line numbers', () {
      const text =
          'a,b,c\r\n'
          '"x, y","say ""hi""","two\r\nlines"\r\n'
          'p,q,r\n';
      final records = readCsv(text, ',');
      expect(records.map((r) => r.line), [1, 2, 4]);
      expect(records[1].cells, ['x, y', 'say "hi"', 'two\nlines']);
      expect(records[2].cells, ['p', 'q', 'r']);
    });

    test('delimiter detection', () {
      expect(detectCsvDelimiter('a;b;c\n1;2;3\n'), ';');
      expect(detectCsvDelimiter('a\tb\tc\n1\t2\t3\n'), '\t');
      expect(detectCsvDelimiter('a,b,c\n"1;2",2,3\n'), ',');
    });

    test('decoding: BOM, UTF-8 and Windows-1252', () {
      expect(decodeScheduleBytes([0xEF, 0xBB, 0xBF, 0x41]), 'A');
      expect(decodeScheduleBytes(utf8.encode('Caf\u00e9')), 'Caf\u00e9');
      // 0xE9 then a space is not UTF-8; 0x93/0x94 are curly quotes in 1252.
      expect(
        decodeScheduleBytes([0x43, 0xE9, 0x20, 0x93, 0x94]),
        'C\u00e9 \u201c\u201d',
      );
      expect(decodeScheduleBytes([0xFF, 0xFE, 0x41, 0x00]), 'A');
    });
  });

  group('sniffing and presets', () {
    test('25Live-style headers pick the 25Live preset', () {
      const text =
          'Event Name,Location,Date,Start Time,End Time,Event Type,'
          'Expected Head Count,Instructor\n'
          'Lecture,SCI 101,1/11/2027,8:00 AM,8:50 AM,Class,40,Pat Example\n';
      final sniff = sniffScheduleCsv(text);
      expect(sniff.preset, CsvPresets.liveReport25);
      final m = sniff.mapping!;
      expect(m.location, 'Location');
      expect(m.date, 'Date');
      expect(m.start, 'Start Time');
      expect(m.end, 'End Time');
      expect(m.eventType, 'Event Type');
      expect(m.headcount, 'Expected Head Count');
      expect(sniff.personColumns, ['Event Name', 'Instructor']);
      expect(sniff.unmappedColumns, ['Event Name', 'Instructor']);
    });

    test('Astra field names pick the Astra preset with minutes', () {
      const text =
          'ActivityId,StartDate,StartMinute,EndMinute,BuildingCode,'
          'RoomNumber,MeetingType,Enrollment,InstructorName\n'
          'a1,2027-01-11T00:00:00,480,530,SCI,101,LEC,42,Pat Example\n';
      final sniff = sniffScheduleCsv(text);
      expect(sniff.preset, CsvPresets.astraReport);
      final m = sniff.mapping!;
      expect(m.building, 'BuildingCode');
      expect(m.room, 'RoomNumber');
      expect(m.location, isNull);
      expect(m.start, 'StartMinute');
      final result = parseScheduleCsv(text, m, sourceId: 'f');
      final entry = result.entries.single;
      expect(entry.locationText, 'SCI 101');
      expect(entry.start, DateTime(2027, 1, 11, 8));
      expect(entry.end, DateTime(2027, 1, 11, 8, 50));
      expect(entry.eventType, 'LEC');
      expect(entry.headcount, 42);
      expect(sniff.personColumns, ['InstructorName']);
    });

    test('generic names, a lone room column, and title lines above', () {
      const text =
          'Room bookings report\n'
          'Generated for the AV team\n'
          'Room,Date,Start,End,Type\n'
          'LIB 210,2027-01-11,13:00,14:15,Meeting\n';
      final sniff = sniffScheduleCsv(text);
      expect(sniff.headerRow, 2);
      expect(sniff.preset, CsvPresets.generic);
      expect(sniff.mapping!.location, 'Room');
      final result = parseScheduleCsv(text, sniff.mapping!, sourceId: 'f');
      expect(result.entries.single.start, DateTime(2027, 1, 11, 13));
    });

    test('day-first dates are noticed', () {
      const text =
          'Location,Date,Start,End\n'
          'SCI 101,25/01/2027,08:00,09:00\n'
          'SCI 102,03/02/2027,08:00,09:00\n';
      final sniff = sniffScheduleCsv(text);
      expect(sniff.mapping!.formats.dateFormats.first, 'd/M/yyyy');
      final result = parseScheduleCsv(text, sniff.mapping!, sourceId: 'f');
      expect(result.entries.map((e) => e.start), [
        DateTime(2027, 1, 25, 8),
        DateTime(2027, 2, 3, 8),
      ]);
    });

    test('presets are all marked unverified', () {
      for (final preset in CsvPresets.all) {
        expect(preset.verified, isFalse);
      }
      expect(CsvPresets.liveReport25.label, contains('unverified'));
      expect(CsvPresets.astraReport.label, contains('unverified'));
      expect(CsvPresets.byId('astra-report'), CsvPresets.astraReport);
    });

    test('a file no preset can map has no suggestion', () {
      final sniff = sniffScheduleCsv('Foo,Bar\n1,2\n');
      expect(sniff.mapping, isNull);
      expect(sniff.preset, isNull);
    });

    test('the mapping round-trips through JSON', () {
      const mapping = ColumnMapping(
        building: 'Bldg',
        room: 'Rm',
        date: 'Day',
        start: 'From',
        end: 'To',
        headcount: 'Count',
        headerRow: 1,
        formats: ScheduleFormats(dateFormats: ['d/M/yyyy']),
      );
      final json = jsonDecode(jsonEncode(mapping.toJson()));
      expect(ColumnMapping.fromJson(json), mapping);
      expect(
        () => ColumnMapping.fromJson({'location': 'x'}),
        throwsFormatException,
      );
    });
  });

  group('parsing', () {
    const mapping = ColumnMapping(
      location: 'Location',
      date: 'Date',
      start: 'Start',
      end: 'End',
      eventType: 'Type',
      headcount: 'Headcount',
    );

    CsvParseResult parse(String rows, {ColumnMapping m = mapping}) =>
        parseScheduleCsv(
          'Location,Date,Start,End,Type,Headcount,Instructor\n$rows',
          m,
          sourceId: 'file',
        );

    test('a good row', () {
      final r = parse('SCI 101,1/11/2027,9:00 AM,9:50 AM,Class,"1,200",Pat\n');
      final e = r.entries.single;
      expect(e.sourceId, 'file');
      expect(e.locationText, 'SCI 101');
      expect(e.start, DateTime(2027, 1, 11, 9));
      expect(e.end, DateTime(2027, 1, 11, 9, 50));
      expect(e.eventType, 'Class');
      expect(e.headcount, 1200);
      expect(r.issues, isEmpty);
      expect(r.rowsRead, 1);
      expect(r.droppedColumns, ['Instructor']);
      expect(r.personColumns, ['Instructor']);
    });

    test('a time-only end before the start runs past midnight', () {
      final r = parse('SCI 101,1/11/2027,10:00 PM,1:00 AM,,,\n');
      expect(r.entries.single.end, DateTime(2027, 1, 12, 1));
    });

    test('date-times in the start and end columns', () {
      const m = ColumnMapping(location: 'Location', start: 'Start', end: 'End');
      final r = parse(
        'SCI 101,,1/11/2027 8:00 AM,2027-01-11T09:15:00,,,\n'
        'SCI 102,,2027-01-11T16:00:00Z,2027-01-11T17:00:00Z,,,\n',
        m: m,
      );
      expect(r.entries[0].start, DateTime(2027, 1, 11, 8));
      expect(r.entries[0].end, DateTime(2027, 1, 11, 9, 15));
      expect(
        r.entries[1].start.isAtSameMomentAs(DateTime.utc(2027, 1, 11, 16)),
        isTrue,
      );
    });

    test('row errors carry the line and never the cell values', () {
      const secretish = 'Professor Quill Example';
      final r = parse(
        'SCI 101,1/11/2027,9:00 AM,9:50 AM,Class,40,$secretish\n'
        ',1/11/2027,9:00 AM,9:50 AM,,,$secretish\n'
        'SCI 102,$secretish,9:00 AM,9:50 AM,,,\n'
        'SCI 103,1/11/2027,$secretish,9:50 AM,,,\n'
        'SCI 104,MWF,9:00 AM,9:50 AM,,,\n'
        'SCI 105,1/11/2027,MWF 9:00,9:50 AM,,,\n'
        'SCI 106,1/11/2027,9:00 AM,,,,\n'
        'SCI 107,1/11/2027,9:00 AM,9:50 AM,,$secretish,\n'
        '\n'
        'SCI 108,1/11/2027,9:00 AM,9:50 AM,,,\n',
      );
      expect(r.entries.map((e) => e.locationText), [
        'SCI 101',
        'SCI 107',
        'SCI 108',
      ]);
      expect(r.entries[1].headcount, isNull);
      expect(r.rowsRead, 9);
      expect(r.issues.map((i) => (i.line, i.skipped)), [
        (3, true),
        (4, true),
        (5, true),
        (6, true),
        (7, true),
        (8, true),
        (9, false),
      ]);
      expect(r.issues[3].reason, contains('repeating meeting pattern'));
      expect(r.issues[4].reason, contains('repeating meeting pattern'));
      for (final issue in r.issues) {
        expect('$issue', isNot(contains('Quill')));
        expect('$issue', isNot(contains('Professor')));
      }
      final output = jsonEncode([for (final e in r.entries) e.toJson()]);
      expect(output, isNot(contains('Quill')));
    });

    test('only mapped columns are read', () {
      final r = parse('SCI 101,1/11/2027,9:00 AM,9:50 AM,,,Dana Sample\n');
      expect(jsonEncode(r.entries.single.toJson()), isNot(contains('Dana')));
      expect('${r.entries.single}', isNot(contains('Dana')));
    });

    test('a mapped column missing from the header stops the import', () {
      final r = parseScheduleCsv(
        'Where,Date,Start,End\nSCI 101,1/11/2027,9:00 AM,9:50 AM\n',
        mapping,
        sourceId: 'f',
      );
      expect(r.mappingFailed, isTrue);
      expect(r.entries, isEmpty);
      expect(r.issues.single.reason, contains('location'));
    });

    test('a long event type is dropped, not shortened', () {
      // Shortening would keep the name in a misplaced title.
      const title = 'Retirement reception for Quill Example, all welcome';
      final r = parse('SCI 101,1/11/2027,9:00 AM,9:50 AM,"$title",,\n');
      expect(title.length, greaterThan(maxEventTypeLength));
      expect(r.entries.single.eventType, isNull);
      final issue = r.issues.single;
      expect(issue.skipped, isFalse);
      expect('$issue', isNot(contains('Quill')));
      expect(jsonEncode(r.entries.single.toJson()), isNot(contains('Quill')));
    });

    test('a person-like column cannot be mapped', () {
      const m = ColumnMapping(
        location: 'Location',
        date: 'Date',
        start: 'Start',
        end: 'End',
        eventType: 'Instructor',
      );
      expect(m.problems.single, contains('may contain names'));
      expect(m.problems.single, isNot(contains('Instructor')));
      final r = parse(
        'SCI 101,1/11/2027,9:00 AM,9:50 AM,,,Quill Example\n',
        m: m,
      );
      expect(r.mappingFailed, isTrue);
      expect(r.entries, isEmpty);
      expect(r.issues.map((i) => '$i').join(), isNot(contains('Quill')));
      // No built-in preset maps a person-like column.
      for (final preset in CsvPresets.all) {
        for (final names in preset.headers.values) {
          for (final name in names) {
            expect(isPersonColumn(name), isFalse, reason: name);
          }
        }
      }
    });

    test('an unreadable format is a mapping problem, not a crash', () {
      const m = ColumnMapping(
        location: 'Location',
        date: 'Date',
        start: 'Start',
        end: 'End',
        formats: ScheduleFormats(dateFormats: ["yyyy-MM-dd'T"]),
      );
      expect(m.problems.single, contains('unclosed quote'));
      final r = parse('SCI 101,2027-01-11,9:00 AM,9:50 AM,,,\n', m: m);
      expect(r.mappingFailed, isTrue);
      expect(parseWithFormats('2027-01-11', ["yyyy-MM-dd'T"]), isNull);
    });

    test('a date column holding date-times uses the date part', () {
      final r = parse(
        'SCI 101,1/11/2027 0:00,9:00 AM,9:50 AM,,,\n'
        'SCI 102,2027-01-11T00:00:00,1:00 PM,2:00 PM,,,\n',
      );
      expect(r.issues, isEmpty);
      expect(r.entries.map((e) => e.start), [
        DateTime(2027, 1, 11, 9),
        DateTime(2027, 1, 11, 13),
      ]);
    });

    test('semicolon files with a building and room', () {
      const m = ColumnMapping(
        building: 'Building',
        room: 'Room',
        date: 'Date',
        start: 'Start',
        end: 'End',
      );
      final r = parseScheduleCsv(
        'Building;Room;Date;Start;End;Organizer\n'
        'SCI;101;2027-01-11;0800;0850;Lee Example\n',
        m,
        sourceId: 'f',
      );
      expect(r.delimiter, ';');
      expect(r.entries.single.locationText, 'SCI 101');
      expect(r.entries.single.start, DateTime(2027, 1, 11, 8));
      expect(r.personColumns, ['Organizer']);
    });

    test('entriesOnDay keeps bookings that overlap the local day', () {
      final r = parse(
        'A,1/10/2027,11:00 PM,1:00 AM,,,\n'
        'B,1/11/2027,9:00 AM,10:00 AM,,,\n'
        'C,1/12/2027,9:00 AM,10:00 AM,,,\n'
        'D,1/11/2027,11:59 PM,11:59 PM,,,\n',
      );
      final day = entriesOnDay(r.entries, DateTime(2027, 1, 11, 15));
      expect(day.map((e) => e.locationText), ['A', 'B', 'D']);
    });
  });
}
