import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime opened = DateTime.utc(2026, 9, 1, 13, 0);

String utc(DateTime t) =>
    t.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ');

Incident sampleIncident() => Incident(
  id: 'inc-1',
  state: IncidentState.closed,
  kind: IncidentKind.power,
  openedAt: opened,
  closedAt: opened.add(const Duration(minutes: 95)),
  trigger: const AutoTrigger('minNewOffline'),
  patternHints: [
    PatternHint(
      kind: PatternKind.buildingWide,
      text: '12 of 14 devices in Science Hall are offline.',
    ),
  ],
  affectedDeviceIds: const {'d1', 'd2', 'd3'},
  technicians: const [
    Technician(id: 't1', label: 'Alex Rivera'),
    Technician(id: 't2', label: 'Tech 2'),
  ],
  roomWork: {
    'sci-210': RoomWork(
      roomId: 'sci-210',
      state: RoomWorkState.done,
      technicianId: 't1',
      updatedAt: opened.add(const Duration(minutes: 40)),
    ),
    'sci-101': RoomWork(
      roomId: 'sci-101',
      state: RoomWorkState.done,
      technicianId: 't2',
      updatedAt: opened.add(const Duration(minutes: 20)),
      note: 'Projector reset; told Alex Rivera token=abc123',
    ),
    'lib-12': RoomWork(
      roomId: 'lib-12',
      state: RoomWorkState.blocked,
      technicianId: 't1',
      updatedAt: opened.add(const Duration(minutes: 30)),
      note: '=HYPERLINK("x") locked | exam',
    ),
  },
  timeline: [
    TimelineEntry(
      at: opened.add(const Duration(minutes: 5)),
      kind: TimelineKind.technician,
      text: 'alex rivera sent to Science Hall',
    ),
    TimelineEntry(
      at: opened,
      kind: TimelineKind.detection,
      text: 'Rule minNewOffline fired: 30 devices offline in 5 min.',
    ),
  ],
);

AfterActionReport report({bool labels = false}) => AfterActionReport(
  sampleIncident(),
  rooms: [
    Room(id: 'sci-101', buildingId: 'sci', number: '101'),
    Room(id: 'sci-210', buildingId: 'sci', number: '210'),
    Room(id: 'lib-12', buildingId: 'lib', number: '12'),
  ],
  buildings: [
    Building(id: 'sci', name: 'Science Hall'),
    Building(id: 'lib', name: 'Library'),
  ],
  includeTechnicianLabels: labels,
  now: opened.add(const Duration(hours: 3)),
  formatDateTime: utc,
);

void main() {
  test('Markdown has the summary, room work and timeline', () {
    final md = report().toMarkdown();
    expect(md, startsWith('# After-action report\n\n## Summary\n'));
    expect(md, contains('- State: Closed\n'));
    expect(md, contains("- Commander's label: Power\n"));
    expect(md, contains('- Opened by: detection rule minNewOffline\n'));
    expect(md, contains('- Opened: 2026-09-01 13:00\n'));
    expect(md, contains('- Closed: 2026-09-01 14:35\n'));
    expect(md, contains('- Duration: 1 h 35 min\n'));
    expect(md, contains('- Devices affected: 3\n'));
    expect(md, contains('- Rooms: 3 (2 done, 1 blocked)\n'));
    expect(md, contains('- Time to done: median 30 min, last room 40 min\n'));
    expect(md, contains('## Patterns noted\n\n- 12 of 14 devices'));
    // Rooms sort by building, then low to high.
    final library = md.indexOf('| Library | 12 |');
    final sci101 = md.indexOf('| Science Hall | 101 |');
    final sci210 = md.indexOf('| Science Hall | 210 |');
    expect(library, greaterThan(0));
    expect(sci101, greaterThan(library));
    expect(sci210, greaterThan(sci101));
    // The timeline is in time order.
    expect(
      md.indexOf('Rule minNewOffline fired'),
      lessThan(md.indexOf('sent to Science Hall')),
    );
    // Pipes in notes cannot break the table.
    expect(md, contains(r'locked \| exam'));
  });

  test('technician labels are hidden by default, even in free text', () {
    final md = report().toMarkdown();
    expect(md.toLowerCase(), isNot(contains('alex')));
    expect(md, isNot(contains('Tech 2')));
    expect(md, contains('| Technician 1 |'));
    expect(md, contains('Technician 1 sent to Science Hall'));
    expect(md, contains('told Technician 1'));
    final csv = report().roomWorkCsv() + report().timelineCsv();
    expect(csv.toLowerCase(), isNot(contains('alex')));
  });

  test('a technician who moves keeps their number', () {
    // Marking a room done moves its technician; that must not renumber.
    final moved = sampleIncident().withTechnician(
      const Technician(id: 't1', label: 'Alex Rivera').movedTo('sci', opened),
    );
    expect(moved.technicians.map((t) => t.id), ['t1', 't2']);
    final csv = AfterActionReport(
      moved,
      now: opened,
      formatDateTime: utc,
    ).roomWorkCsv();
    final sci210 = csv.split('\n').firstWhere((l) => l.contains('sci-210'));
    expect(sci210, contains(',Technician 1,'));
  });

  test('technician labels appear when asked for', () {
    final md = report(labels: true).toMarkdown();
    expect(md, contains('| Alex Rivera |'));
    expect(md, contains('| Tech 2 |'));
  });

  test('secrets in free text are redacted', () {
    final md = report().toMarkdown();
    final csv = report().roomWorkCsv();
    expect(md, isNot(contains('abc123')));
    expect(csv, isNot(contains('abc123')));
    expect(csv, contains('token=<redacted>'));
  });

  test('CSV is quoted and guarded against formulas', () {
    final csv = report().roomWorkCsv();
    final lines = csv.split('\r\n');
    expect(
      lines.first,
      'building,room,outcome,technician,last_update,'
      'minutes_from_opening,note',
    );
    expect(lines[1], startsWith('Library,12,Blocked,Technician 1,'));
    expect(lines[1], contains(',30,'));
    expect(lines[1], endsWith('"\'=HYPERLINK(""x"") locked | exam"'));
    expect(lines.last, isEmpty, reason: 'ends with CRLF');
    expect(lines, hasLength(5));

    final timeline = report().timelineCsv().split('\r\n');
    expect(timeline.first, 'time,minutes_from_opening,kind,event');
    expect(timeline[1], startsWith('2026-09-01 13:00,0,Detection,'));
    expect(timeline[2], startsWith('2026-09-01 13:05,5,Technician,'));
  });

  test('an open incident runs to now', () {
    final open = AfterActionReport(
      Incident(
        id: 'inc-2',
        state: IncidentState.active,
        openedAt: opened,
        trigger: const ManualTrigger(),
      ),
      now: opened.add(const Duration(minutes: 50)),
      formatDateTime: utc,
    );
    final md = open.toMarkdown();
    expect(md, contains('- Opened by: the commander\n'));
    expect(md, contains('- Closed: not yet (report made 2026-09-01 13:50)\n'));
    expect(md, contains('- Duration: 50 min\n'));
    expect(md, contains('No room work was recorded.'));
    expect(md, contains('No timeline entries.'));
    expect(
      open.roomWorkCsv(),
      'building,room,outcome,technician,'
      'last_update,minutes_from_opening,note\r\n',
    );
  });

  test('an incident with no room work says so in the summary', () {
    final md = AfterActionReport(
      Incident(id: 'inc-3', openedAt: opened, trigger: const ManualTrigger()),
      now: opened,
      formatDateTime: utc,
    ).toMarkdown();
    expect(md, contains('- Rooms: 0\n'));
    expect(md, isNot(contains('()')));
  });

  test('entries at the same moment keep their recorded order', () {
    final at = opened.add(const Duration(minutes: 10));
    final md = AfterActionReport(
      Incident(
        id: 'inc-4',
        openedAt: opened,
        trigger: const ManualTrigger(),
        timeline: [
          for (var i = 0; i < 60; i++)
            TimelineEntry(at: at, kind: TimelineKind.note, text: 'Step $i.'),
        ],
      ),
      now: at,
      formatDateTime: utc,
    ).toMarkdown();
    final positions = [for (var i = 0; i < 60; i++) md.indexOf('Step $i.')];
    expect(positions, everyElement(greaterThan(0)));
    expect(positions, [...positions]..sort());
  });

  test('labels are replaced in one pass, longest first', () {
    final md = AfterActionReport(
      Incident(
        id: 'inc-5',
        openedAt: opened,
        trigger: const ManualTrigger(),
        technicians: const [
          Technician(id: 'a', label: 'Sam'),
          Technician(id: 'b', label: 'Samantha Lee'),
          Technician(id: 'c', label: 'Technician'),
        ],
        timeline: [
          TimelineEntry(
            at: opened,
            kind: TimelineKind.note,
            text: 'Samantha Lee and sam met Technician.',
          ),
        ],
      ),
      now: opened,
      formatDateTime: utc,
    ).toMarkdown();
    expect(md, contains('| Technician 2 and Technician 1 met Technician 3. |'));
  });

  test('labels of technicians no longer on the incident are hidden too', () {
    final report = AfterActionReport(
      Incident(
        id: 'inc-6',
        openedAt: opened,
        trigger: const ManualTrigger(),
        technicians: const [Technician(id: 't1', label: 'Robin')],
        roomWork: {
          'r1': RoomWork(
            roomId: 'r1',
            state: RoomWorkState.done,
            technicianId: 'gone',
            updatedAt: opened,
          ),
        },
        timeline: [
          TimelineEntry(
            at: opened,
            kind: TimelineKind.technician,
            text: 'Jordan Park removed from the incident.',
          ),
        ],
      ),
      otherTechnicians: const [
        Technician(id: 'gone', label: 'Jordan Park'),
        Technician(id: 't1', label: 'Robin'),
      ],
      now: opened,
      formatDateTime: utc,
    );
    final text =
        report.toMarkdown() + report.timelineCsv() + report.roomWorkCsv();
    expect(text, isNot(contains('Jordan')));
    expect(text, contains('Technician 2 removed from the incident.'));
    expect(report.roomWorkCsv(), contains(',Technician 2,'));
  });

  test('technicians removed during the incident are remembered and hidden', () {
    final start = Incident(
      id: 'inc-7',
      openedAt: opened,
      trigger: const ManualTrigger(),
      technicians: const [
        Technician(id: 't1', label: 'Robin'),
        Technician(id: 't2', label: 'Sam Lee'),
        Technician(id: 't3', label: 'Kai'),
      ],
    );
    // One removed by ID, one dropped by a new list (as setting a count does).
    final incident = start
        .withoutTechnician('t2')
        .copyWith(
          technicians: const [Technician(id: 't1', label: 'Robin')],
        )
        .withTimelineEntry(
          TimelineEntry(
            at: opened,
            kind: TimelineKind.technician,
            text: 'Technician Sam Lee left. Kai left.',
          ),
        );
    expect(incident.formerTechnicians.map((t) => t.id), ['t2', 't3']);
    expect(Incident.fromJson(incident.toJson()), incident);

    final text = AfterActionReport(
      incident,
      now: opened,
      formatDateTime: utc,
    ).toMarkdown();
    expect(text, isNot(contains('Sam')));
    expect(text, isNot(contains('Kai')));
    expect(text, contains('Technician Technician 2 left. Technician 3 left.'));

    // Rejoining moves them back.
    final back = incident.withTechnician(
      const Technician(id: 't2', label: 'Sam Lee'),
    );
    expect(back.formerTechnicians.map((t) => t.id), ['t3']);
  });

  test('a technician whose label was changed has the old label hidden', () {
    final start = Incident(
      id: 'inc-8',
      openedAt: opened,
      trigger: const ManualTrigger(),
      technicians: const [
        Technician(id: 't1', label: 'Robin'),
        Technician(id: 't2', label: 'Sam Lee'),
      ],
    );
    final incident = start
        .withTimelineEntry(
          TimelineEntry(
            at: opened,
            kind: TimelineKind.technician,
            text: 'Technician Sam Lee joined.',
          ),
        )
        // Relabelled on the incident: same ID, new label.
        .withTechnician(const Technician(id: 't2', label: 'Tech B'));
    expect(incident.technicians.map((t) => t.label), ['Robin', 'Tech B']);
    expect(incident.formerTechnicians.map((t) => t.label), ['Sam Lee']);
    expect(Incident.fromJson(incident.toJson()), incident);

    // A move keeps the label, so nothing is added.
    final moved = incident.withTechnician(
      const Technician(id: 't2', label: 'Tech B', currentBuildingId: 'sci'),
    );
    expect(moved.formerTechnicians.map((t) => t.label), ['Sam Lee']);

    final text = AfterActionReport(
      moved,
      now: opened,
      formatDateTime: utc,
    ).toMarkdown();
    expect(text, isNot(contains('Sam')));
    expect(text, isNot(contains('Tech B')));
    expect(text, contains('Technician Technician 2 joined.'));
    expect(text, contains('- Technicians: 2'));

    // Changing the label back takes the old entry off the former list.
    final back = moved.withTechnician(
      const Technician(id: 't2', label: 'Sam Lee'),
    );
    expect(back.formerTechnicians.map((t) => t.label), ['Tech B']);
  });
}
