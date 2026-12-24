import 'dart:io';

import 'campus/fake_campus.dart';
import 'campus/models.dart';
import 'sim/simulation.dart';

/// File name [writeSampleCsv] writes.
const String sampleCsvFileName = 'sample-schedule.csv';

/// File name [writeSampleIcs] writes.
const String sampleIcsFileName = 'sample-schedule.ics';

/// The header [writeSampleCsv] writes, in column order.
///
/// It follows the unverified "25Live report export" guess, plus two person
/// columns (`Instructor`, `Event Name`) that the importer must drop.
const List<String> sampleCsvHeader = [
  'Event Name',
  'Location',
  'Date',
  'Start Time',
  'End Time',
  'Event Type',
  'Expected Head Count',
  'Instructor',
];

/// Writes the simulated day's schedule as a CSV export into [dir] and
/// returns the file.
///
/// One row per `sim.campus.schedule` event, with the location as the
/// schedule prints it (including `ONLINE` and `TBA`, which match no room),
/// dates as `M/d/yyyy` and times as `h:mm AM`. The fake title and the fake
/// instructor name are included on purpose, so tests can prove the import
/// drops them. Lines end in CRLF, as Excel writes them.
Future<File> writeSampleCsv(Simulation sim, Directory dir) async {
  final buffer = StringBuffer()
    ..write(sampleCsvHeader.map(_csvCell).join(','))
    ..write('\r\n');
  for (final event in sim.campus.schedule) {
    final cells = [
      event.title,
      event.location,
      _usDate(event.start),
      _clock12(event.start),
      _clock12(event.end),
      event.eventType,
      '${event.expectedHeadcount}',
      event.instructorName,
    ];
    buffer
      ..write(cells.map(_csvCell).join(','))
      ..write('\r\n');
  }
  await dir.create(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$sampleCsvFileName');
  return file.writeAsString(buffer.toString());
}

/// Writes the simulated day's schedule as an iCalendar file into [dir] and
/// returns the file.
///
/// One `VEVENT` per `sim.campus.schedule` event with `LOCATION`, `DTSTART`,
/// `DTEND`, `CATEGORIES`, a `UID`, and the person data a real export
/// carries and the importer must drop: `SUMMARY` (the fake title), an
/// `ORGANIZER` and an `ATTENDEE` with the fake instructor name, a
/// `DESCRIPTION` naming the instructor, and an `X-INSTRUCTOR` property.
///
/// Times are local wall-clock time. Even-numbered events use a `TZID`
/// (with a matching `VTIMEZONE` block), odd ones are floating, so both
/// forms are exercised. Long lines are folded at 75 octets as RFC 5545
/// requires, and lines end in CRLF.
Future<File> writeSampleIcs(Simulation sim, Directory dir) async {
  const tzid = 'Campus/Local';
  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//AV-Disaster-Response//Mock servers//EN',
    'CALSCALE:GREGORIAN',
    'X-WR-CALNAME:${_icsText('${FakeCampus.campusName} room schedule')}',
    'BEGIN:VTIMEZONE',
    'TZID:$tzid',
    'BEGIN:STANDARD',
    'DTSTART:19700101T000000',
    'TZOFFSETFROM:+0000',
    'TZOFFSETTO:+0000',
    'END:STANDARD',
    'END:VTIMEZONE',
  ];
  final stamp = '${_icsDateTime(sim.campus.now)}Z';
  var i = 0;
  for (final event in sim.campus.schedule) {
    final zone = (i++).isEven ? ';TZID=$tzid' : '';
    final email = event.instructorName.toLowerCase().replaceAll(' ', '.');
    lines.addAll([
      'BEGIN:VEVENT',
      'UID:${event.id}@mock.tallowmere.example',
      'DTSTAMP:$stamp',
      'DTSTART$zone:${_icsDateTime(event.start)}',
      'DTEND$zone:${_icsDateTime(event.end)}',
      'SUMMARY:${_icsText(event.title)}',
      'LOCATION:${_icsText(event.location)}',
      'CATEGORIES:${_icsText(event.eventType)}',
      'DESCRIPTION:${_icsText('Instructor: ${event.instructorName}. Expected '
      'attendance: ${event.expectedHeadcount}. Bring the room key from '
      'the front office; questions to the department, extension 5555.')}',
      'ORGANIZER;CN="${event.instructorName}":mailto:$email@mock.tallowmere.example',
      'ATTENDEE;CN="${event.instructorName}";ROLE=CHAIR:mailto:$email@mock.tallowmere.example',
      'X-INSTRUCTOR:${_icsText(event.instructorName)}',
      'BEGIN:VALARM',
      'ACTION:DISPLAY',
      'DESCRIPTION:${_icsText('Reminder for ${event.instructorName}')}',
      'TRIGGER:-PT10M',
      'END:VALARM',
      'END:VEVENT',
    ]);
  }
  lines.add('END:VCALENDAR');
  await dir.create(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$sampleIcsFileName');
  return file.writeAsString(lines.map(_fold).join());
}

String _csvCell(String value) => value.contains(RegExp(r'[",\r\n]'))
    ? '"${value.replaceAll('"', '""')}"'
    : value;

String _two(int n) => n.toString().padLeft(2, '0');

String _usDate(DateTime t) => '${t.month}/${t.day}/${t.year}';

String _clock12(DateTime t) {
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$hour:${_two(t.minute)} ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _icsDateTime(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}'
    'T${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';

String _icsText(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\n', r'\n');

// Folds a content line at 75 octets and ends it with CRLF. The sample text
// is ASCII, so characters and octets are the same.
String _fold(String line) {
  const width = 75;
  if (line.length <= width) return '$line\r\n';
  final out = StringBuffer(line.substring(0, width));
  for (var i = width; i < line.length; i += width - 1) {
    final end = i + width - 1 < line.length ? i + width - 1 : line.length;
    out
      ..write('\r\n ')
      ..write(line.substring(i, end));
  }
  out.write('\r\n');
  return out.toString();
}

/// Every fake person name in [sim]'s schedule, for privacy assertions in
/// tests: none may appear in parsed output.
Set<String> sampleInstructorNames(Simulation sim) => {
  for (final ScheduleEvent e in sim.campus.schedule) e.instructorName,
};
