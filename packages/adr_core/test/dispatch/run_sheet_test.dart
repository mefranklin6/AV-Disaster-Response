import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'dispatch_fixtures.dart';

String utcClock(DateTime moment) {
  final utc = moment.toUtc();
  return '${utc.hour.toString().padLeft(2, '0')}:'
      '${utc.minute.toString().padLeft(2, '0')}';
}

void main() {
  final science = Building(
    id: 'sci',
    name: 'Science Hall',
    acronym: 'SCI',
    entrance: at(1, 0),
  );
  final arts = Building(id: 'art', name: 'Arts Center', entrance: at(3, 0));

  Plan samplePlan() => planFor(
    technicians: [PlanTechnician(id: 't1', label: 'Tech 1', origin: shop)],
    jobs: [
      job('sci', '210', priority: Priority.p1, deadlineInMinutes: 50),
      job('sci', '101', priority: Priority.p1, deadlineInMinutes: 50),
      job('art', '12', priority: Priority.p3, deadlineInMinutes: 60),
    ],
    buildings: [science, arts],
  );

  test('renders a numbered run sheet with facts and ETAs', () {
    final plan = samplePlan();
    final sheet = RunSheet(
      buildings: [science, arts],
      roomFacts: {
        'sci-101': RoomFacts(
          offline: 'Projector and touch panel offline (2 of 3 devices)',
          inSessionUntil: now.add(const Duration(minutes: 50)),
        ),
        'art-12': RoomFacts(
          offline: 'Display offline',
          nextClassStart: now.add(const Duration(minutes: 60)),
        ),
      },
      formatTime: utcClock,
    );
    final text = sheet.route(plan.routes.single, plannedAt: plan.createdAt);
    final lines = text.split('\n');
    expect(lines.first, 'Tech 1: run sheet, planned 14:00');
    expect(lines[1], startsWith('1. Science Hall (SCI), ETA 14:0'));
    expect(lines[1], endsWith('min walk'));
    expect(
      lines[2],
      matches(
        RegExp(
          r'^   a\. Room 101 \(P1\), ETA 14:\d\d: Projector and touch panel '
          r'offline \(2 of 3 devices\)\. Class in session until 14:50\.$',
        ),
      ),
    );
    expect(lines[3], startsWith('   b. Room 210 (P1), ETA 14:'));
    expect(lines[4], startsWith('2. Arts Center, ETA'));
    expect(
      lines[5],
      matches(
        RegExp(
          r'^   a\. Room 12 \(P3\), ETA 14:\d\d: Display offline\. '
          r'Class starts 15:00\.$',
        ),
      ),
    );
    expect(lines, hasLength(6));
  });

  test('strips control characters and line breaks from inputs', () {
    final plan = planFor(
      technicians: [
        PlanTechnician(id: 't1', label: 'Tech\n1\u202E', origin: shop),
      ],
      jobs: [job('sci', '101')],
      buildings: [science],
    );
    final text = RunSheet(
      buildings: [science],
      roomFacts: {
        'sci-101': const RoomFacts(offline: 'Projector\r\noffline\u0007'),
      },
      formatTime: utcClock,
    ).route(plan.routes.single);
    expect(text, startsWith('Tech 1: run sheet\n'));
    expect(text, contains('Projector offline.'));
    expect(text.contains('\u0007'), isFalse);
    expect(text.contains('\u202E'), isFalse);
    expect(text.contains('\r'), isFalse);
  });

  test('renders the whole plan with unassigned rooms', () {
    final plan = samplePlan();
    final text = RunSheet(
      buildings: [science, arts],
      formatTime: utcClock,
    ).plan(plan);
    expect(text, startsWith('Dispatch plan, 14:00\n'));
    expect(text, contains('1 technician, 3 rooms in 2 buildings.'));
    expect(text, contains('Tech 1: run sheet\n1. Science Hall (SCI)'));

    final none = planFor(
      technicians: const [],
      jobs: [job('sci', '101', priority: Priority.p2)],
      buildings: [science],
    );
    final empty = RunSheet(buildings: [science], formatTime: utcClock);
    expect(
      empty.plan(none),
      'Dispatch plan, 14:00\n'
      '0 technicians, 0 rooms in 0 buildings.\n'
      '\n'
      'Not assigned:\n'
      '- Science Hall (SCI) room 101 (P2): No technicians are available.',
    );
  });

  test('says so when a technician has nothing assigned', () {
    final plan = planFor(
      technicians: [tech('t1', shop), tech('t2', shop)],
      jobs: [job('sci', '101')],
      buildings: [science],
    );
    final idle = plan.routes.firstWhere((r) => r.stops.isEmpty);
    expect(
      RunSheet(formatTime: utcClock).route(idle),
      '${idle.label}: run sheet\nNo rooms assigned.',
    );
  });

  test('marks in-progress and while-there rooms', () {
    final plan = planFor(
      technicians: [tech('t1', shop, inBuilding: 'sci')],
      jobs: [
        job(
          'sci',
          '101',
          priority: Priority.p1,
          state: RoomWorkState.inProgress,
          technicianId: 't1',
        ),
        job('sci', '105', priority: Priority.p5, service: 2),
      ],
      buildings: [science],
    );
    final text = RunSheet(
      buildings: [science],
      formatTime: utcClock,
    ).route(plan.routes.single);
    expect(text, contains('1. Science Hall (SCI), ETA 14:00, in progress'));
    expect(text, contains('Room 101 (P1, in progress)'));
    expect(text, contains('Room 105 (P5, while there)'));
  });
}
