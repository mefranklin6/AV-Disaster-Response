import 'dart:io';

import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

void main() {
  late MockServersHandle mocks;
  late Directory dir;

  setUp(() async {
    mocks = await startMockServers();
    dir = await Directory.systemTemp.createTemp('adr_mock_schedule_');
  });

  tearDown(() async {
    await mocks.close();
    await dir.delete(recursive: true);
  });

  test('CSV has a header and one row per event, with CRLF lines', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    final text = await file.readAsString();
    expect(file.path, endsWith(sampleCsvFileName));
    final lines = text.split('\r\n')..removeLast();
    expect(lines.first, sampleCsvHeader.join(','));
    expect(lines, hasLength(mocks.sim.campus.schedule.length + 1));
    final event = mocks.sim.campus.schedule.first;
    expect(lines[1], contains(event.location));
    expect(lines[1], contains('${event.start.month}/${event.start.day}/'));
  });

  test('CSV includes the fake instructor names for privacy tests', () async {
    final text = await (await writeSampleCsv(mocks.sim, dir)).readAsString();
    for (final name in sampleInstructorNames(mocks.sim)) {
      expect(text, contains(name));
    }
  });

  test('ICS has one VEVENT per event with person properties', () async {
    final file = await writeSampleIcs(mocks.sim, dir);
    final text = await file.readAsString();
    expect(file.path, endsWith(sampleIcsFileName));
    expect(text, startsWith('BEGIN:VCALENDAR\r\n'));
    expect(text.trimRight(), endsWith('END:VCALENDAR'));
    expect(
      'BEGIN:VEVENT'.allMatches(text),
      hasLength(mocks.sim.campus.schedule.length),
    );
    for (final property in [
      'ORGANIZER;CN=',
      'ATTENDEE;CN=',
      'SUMMARY:',
      'X-INSTRUCTOR:',
    ]) {
      expect(text, contains(property));
    }
    expect(text, contains('DTSTART;TZID=Campus/Local:'));
    expect(RegExp(r'\r\nDTSTART:\d{8}T\d{6}\r\n').hasMatch(text), isTrue);
  });

  test('ICS lines are folded at 75 octets', () async {
    final text = await (await writeSampleIcs(mocks.sim, dir)).readAsString();
    final lines = text.split('\r\n');
    expect(lines.every((l) => l.length <= 75), isTrue);
    expect(lines.where((l) => l.startsWith(' ')), isNotEmpty);
  });

  test('the same seed writes the same files', () async {
    final a = await (await writeSampleCsv(mocks.sim, dir)).readAsString();
    final other = await startMockServers();
    addTearDown(other.close);
    final dir2 = await dir.createTemp('again');
    final b = await (await writeSampleCsv(other.sim, dir2)).readAsString();
    expect(b, a);
  });
}
