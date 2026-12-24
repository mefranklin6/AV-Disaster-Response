import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:mock_servers/mock_servers.dart' hide SourceStatus;
import 'package:test/test.dart';

void main() {
  late MockServersHandle mocks;
  late Directory dir;
  late Set<String> personText;

  setUp(() async {
    mocks = await startMockServers();
    dir = await Directory.systemTemp.createTemp('adr_schedule_files_');
    personText = {
      ...sampleInstructorNames(mocks.sim),
      for (final e in mocks.sim.campus.schedule) e.title,
    };
  });

  tearDown(() async {
    await mocks.close();
    await dir.delete(recursive: true);
  });

  SourceConfig config(String path, [Map<String, Object?> extra = const {}]) =>
      SourceConfig(
        id: 'sched-file',
        kind: SourceKind.scheduleFile,
        label: 'Schedule file',
        options: {ScheduleFileOptions.path: path, ...extra},
      );

  ScheduleSource sourceFor(SourceConfig c) {
    final s = createScheduleFileSource(c, InMemorySecretResolver());
    addTearDown(s.close);
    return s;
  }

  void expectNoPersonText(Iterable<String> texts) {
    final all = texts.join('\n');
    for (final text in personText) {
      expect(all, isNot(contains(text)));
    }
  }

  void expectMatchesSchedule(List<ScheduleEntry> entries, {bool types = true}) {
    final events = mocks.sim.campus.schedule;
    expect(entries, hasLength(events.length));
    for (final event in events) {
      final match = entries.where(
        (e) => e.locationText == event.location && e.start == event.start,
      );
      expect(match, isNotEmpty, reason: event.id);
      expect(match.first.end, event.end);
      if (types) expect(match.first.eventType, event.eventType);
    }
  }

  test('the sample CSV is sniffed, read, and stripped of people', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    final source = sourceFor(config(file.path)) as CsvScheduleSource;
    final entries = await source.entriesFor(defaultSimStart);
    expectMatchesSchedule(entries);
    final first = mocks.sim.campus.schedule.first;
    expect(
      entries.firstWhere((e) => e.start == first.start).headcount,
      isNotNull,
    );
    final result = source.lastResult!;
    expect(result.issues, isEmpty);
    expect(result.personColumns, ['Event Name', 'Instructor']);
    expect(source.health.status, SourceStatus.ok);
    expectNoPersonText([
      jsonEncode([for (final e in entries) e.toJson()]),
      ...entries.map((e) => '$e'),
      '${source.health.message}',
    ]);
  });

  test('the sample ICS is read and stripped of people', () async {
    final file = await writeSampleIcs(mocks.sim, dir);
    final source = sourceFor(config(file.path)) as IcsScheduleSource;
    final entries = await source.entriesFor(defaultSimStart);
    expectMatchesSchedule(entries);
    final calendar = source.lastCalendar!;
    expect(calendar.issues, isEmpty);
    expectNoPersonText([
      jsonEncode([for (final e in entries) e.toJson()]),
      ...entries.map((e) => '$e'),
      ...calendar.events.map((e) => '${e.location} ${e.eventType}'),
      '${source.health.message}',
    ]);
  });

  test('another day has no bookings', () async {
    final csv = sourceFor(config((await writeSampleCsv(mocks.sim, dir)).path));
    final ics = sourceFor(config((await writeSampleIcs(mocks.sim, dir)).path));
    final tomorrow = defaultSimStart.add(const Duration(days: 1));
    expect(await csv.entriesFor(tomorrow), isEmpty);
    expect(await ics.entriesFor(tomorrow), isEmpty);
  });

  test('testConnection reports what was read, without the path', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    final health = await sourceFor(config(file.path)).testConnection();
    expect(health.status, SourceStatus.ok);
    expect(health.message, startsWith('Read '));
    expect(health.message, isNot(contains(dir.path)));
  });

  test('a missing file is unreachable and the path is not shown', () async {
    final path = '${dir.path}${Platform.pathSeparator}gone.csv';
    final source = sourceFor(config(path));
    final health = await source.testConnection();
    expect(health.status, SourceStatus.unreachable);
    expect(health.message, isNot(contains(dir.path)));
    expect(
      () => source.entriesFor(defaultSimStart),
      throwsA(isA<SourceUnreachableException>()),
    );
  });

  test('a file over the size limit is refused before it is read', () async {
    final file = File('${dir.path}${Platform.pathSeparator}huge.ics');
    final raf = await file.open(mode: FileMode.write);
    await raf.truncate(maxScheduleFileBytes + 1);
    await raf.close();
    final source = sourceFor(config(file.path));
    final health = await source.testConnection();
    expect(health.status, SourceStatus.misconfigured);
    expect(health.message, contains('larger than 20 MB'));
    expect(health.message, isNot(contains(dir.path)));
    expect(
      () => source.entriesFor(defaultSimStart),
      throwsA(isA<SourceConfigException>()),
    );
  });

  test('no path, or an invalid stored mapping, is misconfigured', () async {
    final noPath = sourceFor(
      SourceConfig(
        id: 'x',
        kind: SourceKind.scheduleFile,
        label: 'x',
        options: const {},
      ),
    );
    expect((await noPath.testConnection()).status, SourceStatus.misconfigured);
    final file = await writeSampleCsv(mocks.sim, dir);
    final badMapping = sourceFor(
      config(file.path, {
        ScheduleFileOptions.csvMapping: {'location': 'Location'},
      }),
    );
    expect(
      (await badMapping.testConnection()).status,
      SourceStatus.misconfigured,
    );
  });

  test('a stored mapping is used and must fit the file', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    const mapping = ColumnMapping(
      location: 'Location',
      date: 'Date',
      start: 'Start Time',
      end: 'End Time',
    );
    final source = sourceFor(
      config(file.path, {ScheduleFileOptions.csvMapping: mapping.toJson()}),
    );
    final entries = await source.entriesFor(defaultSimStart);
    expectMatchesSchedule(entries, types: false);
    expect(entries.every((e) => e.eventType == null), isTrue);

    const wrong = ColumnMapping(location: 'Room', start: 'From', end: 'To');
    final mismatched = sourceFor(
      config(file.path, {ScheduleFileOptions.csvMapping: wrong.toJson()}),
    );
    expect(
      () => mismatched.entriesFor(defaultSimStart),
      throwsA(isA<SourceConfigException>()),
    );
  });

  test('a mapping stored as a JSON string is read', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    const mapping = ColumnMapping(
      location: 'Location',
      date: 'Date',
      start: 'Start Time',
      end: 'End Time',
    );
    final source = sourceFor(
      config(file.path, {
        ScheduleFileOptions.csvMapping: jsonEncode(mapping.toJson()),
      }),
    );
    expectMatchesSchedule(
      await source.entriesFor(defaultSimStart),
      types: false,
    );
  });

  test('a mapping onto a person-like column is refused', () async {
    final file = await writeSampleCsv(mocks.sim, dir);
    const mapping = ColumnMapping(
      location: 'Location',
      date: 'Date',
      start: 'Start Time',
      end: 'End Time',
      eventType: 'Event Name',
    );
    final source = sourceFor(
      config(file.path, {ScheduleFileOptions.csvMapping: mapping.toJson()}),
    );
    final health = await source.testConnection();
    expect(health.status, SourceStatus.misconfigured);
    expectNoPersonText(['${health.message}']);
  });

  test('rows with problems make testConnection degraded', () async {
    final file = File('${dir.path}${Platform.pathSeparator}rows.csv');
    await file.writeAsString(
      'Location,Date,Start,End\r\n'
      'SCI 101,1/11/2027,8:00 AM,9:00 AM\r\n'
      'SCI 102,1/11/2027,soon,9:00 AM\r\n',
    );
    final health = await sourceFor(config(file.path)).testConnection();
    expect(health.status, SourceStatus.degraded);
    expect(health.message, contains('1 entry could not be fully read'));
  });

  test('the format option overrides the extension', () async {
    final ics = await writeSampleIcs(mocks.sim, dir);
    final renamed = await ics.copy('${dir.path}${Platform.pathSeparator}x.txt');
    final source = sourceFor(
      config(renamed.path, {ScheduleFileOptions.format: ' ICS '}),
    );
    expect(source, isA<IcsScheduleSource>());
    expect(await source.entriesFor(defaultSimStart), isNotEmpty);
    expect(scheduleFileFormatFor('a.ICS'), ScheduleFileFormat.ics);
    expect(scheduleFileFormatFor('a.csv'), ScheduleFileFormat.csv);
  });

  test('a file that is not a calendar fails with a safe message', () async {
    final file = File('${dir.path}${Platform.pathSeparator}bad.ics');
    await file.writeAsString('Instructor,Dana Fictional\n');
    final source = sourceFor(config(file.path));
    final health = await source.testConnection();
    expect(health.status, SourceStatus.degraded);
    expect(health.message, isNot(contains('Dana')));
  });

  test('a Windows-1252 CSV with semicolons is read', () async {
    final file = File('${dir.path}${Platform.pathSeparator}latin.csv');
    final text =
        'Location;Date;Start;End;Contact\r\n'
        'Caf\u00e9 Hall 101;1/11/2027;8:00 AM;9:00 AM;Ren\u00e9e Example\r\n';
    await file.writeAsBytes(latin1.encode(text));
    final source = sourceFor(config(file.path));
    final entries = await source.entriesFor(DateTime(2027, 1, 11));
    expect(entries.single.locationText, 'Caf\u00e9 Hall 101');
    expect(jsonEncode(entries.single.toJson()), isNot(contains('Example')));
  });
}
