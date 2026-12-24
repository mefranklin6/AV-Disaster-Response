import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime opened = DateTime.utc(2026, 9, 1, 13, 5);
final DateTime asOf = DateTime.utc(2026, 9, 1, 14, 17);

String utcTime(DateTime t) {
  final u = t.toUtc();
  return '${u.hour.toString().padLeft(2, '0')}:'
      '${u.minute.toString().padLeft(2, '0')}';
}

String utcDate(DateTime t) => t.toUtc().toIso8601String().substring(0, 10);

ImpactSummary sample({bool restored = true}) => ImpactSummary.build(
  state: IncidentState.active,
  kind: IncidentKind.power,
  openedAt: opened,
  asOf: asOf,
  buildings: const [
    BuildingImpactInput(
      buildingId: 'sci',
      name: 'Science Hall',
      offlineDevices: 12,
      totalDevices: 14,
    ),
    BuildingImpactInput(
      buildingId: 'lib',
      name: 'Library',
      offlineDevices: 20,
      totalDevices: 40,
    ),
    BuildingImpactInput(
      buildingId: 'art',
      name: 'Arts Center',
      offlineDevices: 0,
      totalDevices: 10,
    ),
  ],
  affectedRooms: const [
    ImpactRoomInput(
      roomId: 'sci-210',
      buildingId: 'sci',
      label: '210',
      priority: Priority.p3,
    ),
    ImpactRoomInput(
      roomId: 'sci-101',
      buildingId: 'sci',
      label: '101',
      priority: Priority.p1,
    ),
    ImpactRoomInput(
      roomId: 'lib-12',
      buildingId: 'lib',
      label: '12',
      priority: Priority.p4,
    ),
  ],
  restoredRooms: restored
      ? const [ImpactRoomInput(roomId: 'art-5', buildingId: 'art', label: '5')]
      : const [],
  technicianCount: 3,
);

void main() {
  group('ImpactSummary', () {
    test('counts and sorts buildings by impact', () {
      final s = sample();
      expect(s.devicesOffline, 32);
      expect(s.devicesTotal, 64);
      expect(s.roomCount, 3);
      expect(s.urgentRoomCount, 1);
      expect(s.buildings.map((b) => b.buildingId), ['sci', 'lib', 'art']);
      expect(
        s.buildings.first.line,
        'Science Hall: 12 of 14 devices offline; 2 rooms affected (1 P1, 1 P3)',
      );
      expect(s.buildings.first.rooms.map((r) => r.label), ['101', '210']);
      expect(s.buildings.first.percentOffline, 86);
      expect(
        s.buildings[1].line,
        'Library: 20 of 40 devices offline; 1 room affected (1 P4)',
      );
      expect(
        s.buildings.last.line,
        'Arts Center: 0 of 10 devices offline; 1 room restored',
      );
    });

    test('the total is never below the offline count', () {
      final s = ImpactSummary.build(
        state: IncidentState.active,
        openedAt: opened,
        asOf: asOf,
        buildings: const [
          BuildingImpactInput(
            buildingId: 'sci',
            name: 'Science Hall',
            offlineDevices: 12,
            totalDevices: 10,
          ),
          BuildingImpactInput(
            buildingId: 'lib',
            name: 'Library',
            offlineDevices: 3,
            totalDevices: -1,
          ),
        ],
      );
      expect(s.devicesOffline, 15);
      expect(s.devicesTotal, 15);
      final sci = s.buildings.firstWhere((b) => b.buildingId == 'sci');
      expect(sci.totalDevices, 12);
      expect(sci.percentOffline, 100);
      expect(sci.line, 'Science Hall: 12 of 12 devices offline');
      expect(
        s.buildings.firstWhere((b) => b.buildingId == 'lib').line,
        'Library: 3 of 3 devices offline',
      );
    });

    test('leaves out buildings with nothing to report', () {
      final s = sample(restored: false);
      expect(s.buildings.map((b) => b.buildingId), ['sci', 'lib']);
      expect(s.devicesTotal, 64);
    });

    test('repeated entries count once and rooms sort by number', () {
      ImpactRoomInput room(
        String id,
        String label, [
        Priority p = Priority.p3,
      ]) => ImpactRoomInput(
        roomId: id,
        buildingId: 'sci',
        label: label,
        priority: p,
      );
      final s = ImpactSummary.build(
        state: IncidentState.active,
        openedAt: opened,
        asOf: asOf,
        buildings: const [
          BuildingImpactInput(
            buildingId: 'sci',
            name: 'Science Hall',
            offlineDevices: 4,
            totalDevices: 10,
          ),
          BuildingImpactInput(
            buildingId: 'sci',
            name: 'Science Hall again',
            offlineDevices: 4,
            totalDevices: 10,
          ),
        ],
        affectedRooms: [
          room('sci-100', '100'),
          room('sci-9', '9'),
          room('sci-9', '9'),
          room('sci-20', '20'),
        ],
        restoredRooms: [room('sci-20', '20'), room('sci-5', '5')],
      );
      expect(s.devicesOffline, 4);
      expect(s.devicesTotal, 10);
      expect(s.roomCount, 3);
      expect(s.buildings.single.rooms.map((r) => r.label), ['9', '20', '100']);
      expect(s.restored.map((r) => r.room.label), ['5']);
      expect(
        s.buildings.single.line,
        'Science Hall: 4 of 10 devices offline; 3 rooms affected (3 P3); '
        '1 room restored',
      );
    });

    test('the template context matches the schema exactly', () {
      final context = sample().toTemplateContext(
        formatTime: utcTime,
        formatDate: utcDate,
      );
      expect(context.keys.toSet(), ImpactSummary.schema.keys.toSet());
      expect(context['elapsed'], '1 h 12 min');
      expect(context['asOf'], '14:17');
      expect(context['asOfDate'], '2026-09-01');
      expect(context['incidentKind'], 'Power');
      final building = (context['buildings']! as List).first as Map;
      final itemSchema =
          (ImpactSummary.schema['buildings']! as TemplateListField).fields;
      expect(building.keys.toSet(), itemSchema.keys.toSet());
      // JSON-safe, so it can be shown in a preview or logged.
      expect(() => jsonEncode(context), returnsNormally);
    });

    test('the schema has no person fields', () {
      final names = <String>[];
      void collect(TemplateSchema schema) {
        for (final MapEntry(:key, :value) in schema.entries) {
          names.add(key.toLowerCase());
          if (value is TemplateListField) collect(value.fields);
        }
      }

      collect(ImpactSummary.schema);
      for (final word in [
        'instructor',
        'organizer',
        'contact',
        'attendee',
        'person',
        'owner',
        'email',
        'phone',
        'label',
      ]) {
        expect(names.where((n) => n.contains(word)), isEmpty, reason: word);
      }
    });
  });

  group('MessageTemplate', () {
    test('every default template validates', () {
      for (final template in MessageTemplate.defaults) {
        expect(template.validate(), isEmpty, reason: template.id);
      }
      expect(MessageTemplate.defaults.map((t) => t.name), [
        'Campus status update',
        'Faculty notice',
        'Leadership update',
      ]);
    });

    test('campus status update reads as facts', () {
      final message = MessageTemplate.campusStatus.render(
        sample(),
        formatTime: utcTime,
      );
      expect(message.subject, 'AV status update, 14:17');
      expect(
        message.body,
        'AV status update as of 14:17\n'
        '\n'
        'Devices offline: 32 in 2 buildings\n'
        'Rooms affected: 3\n'
        'Rooms restored: 1\n'
        '\n'
        '- Science Hall: 12 of 14 devices offline; 2 rooms affected '
        '(1 P1, 1 P3)\n'
        '- Library: 20 of 40 devices offline; 1 room affected (1 P4)\n'
        '- Arts Center: 0 of 10 devices offline; 1 room restored\n'
        '\n'
        'Technicians responding: 3\n'
        'We will send another update when the status changes.',
      );
    });

    test('campus status update with nothing offline', () {
      final quiet = ImpactSummary.build(
        state: IncidentState.recovering,
        openedAt: opened,
        asOf: asOf,
        restoredRooms: const [
          ImpactRoomInput(roomId: 'art-5', buildingId: 'art', label: '5'),
        ],
      );
      final body = MessageTemplate.campusStatus
          .render(quiet, formatTime: utcTime)
          .body;
      expect(body, contains('No AV devices are reported offline.\n'));
      expect(body, contains('Rooms restored: 1\n'));
      expect(body, contains('- art: 1 room restored'));
      expect(body, isNot(contains('Devices offline')));
    });

    test('faculty notice lists rooms per building', () {
      final body = MessageTemplate.facultyNotice
          .render(sample(), formatTime: utcTime)
          .body;
      expect(
        body,
        startsWith(
          'As of 14:17, classroom AV equipment is offline in the rooms '
          'below.\n\n',
        ),
      );
      expect(body, contains('- Science Hall: 101, 210\n- Library: 12\n'));
      expect(body, contains('Working again:\n- Arts Center 5'));
      expect(body, isNot(contains('\n\n\n')));
    });

    test('leadership update gives the totals', () {
      final message = MessageTemplate.leadershipUpdate.render(
        sample(),
        formatTime: utcTime,
        formatDate: utcDate,
      );
      expect(
        message.body,
        startsWith(
          'Incident status: Active, opened 2026-09-01 at 13:05 '
          '(1 h 12 min ago)\n\n'
          '- Buildings affected: 2\n'
          '- Devices offline: 32 of 64 monitored\n'
          '- Rooms affected: 3 (1 at P1 or P2)\n',
        ),
      );
      expect(message.body, contains('Most affected buildings:\n- Science'));
      expect(message.text, startsWith('AV incident summary, 14:17\n\n'));
    });

    test('user edits round-trip through JSON and are validated', () {
      final edited = MessageTemplate.facultyNotice.copyWith(
        name: 'Faculty notice (short)',
        body: 'Rooms out: {{roomCount}}. Instructor: {{instructorName}}',
      );
      final copy = MessageTemplate.fromJson(
        jsonDecode(jsonEncode(edited.toJson())),
      );
      expect(copy, edited);
      expect(copy.validate().map((i) => '$i'), [
        'body, Line 1: {{instructorName}} is not a known placeholder.',
      ]);
      // Unknown placeholders render as nothing, so nothing outside the
      // schema can leak into a message.
      expect(copy.render(sample()).body, 'Rooms out: 3. Instructor:');
    });

    test('a multi-line subject is reported', () {
      final bad = MessageTemplate.campusStatus.copyWith(subject: 'a\nb');
      expect(bad.validate().map((i) => i.field), contains('subject'));
      for (final subject in ['a\rb', 'a\u2028b']) {
        final other = MessageTemplate.campusStatus.copyWith(subject: subject);
        expect(other.validate().map((i) => i.field), contains('subject'));
      }
    });

    test('building names with control characters are cleaned', () {
      final summary = ImpactSummary.build(
        state: IncidentState.active,
        openedAt: opened,
        asOf: asOf,
        buildings: const [
          BuildingImpactInput(
            buildingId: 'x',
            name: 'North\nHall\u0007',
            offlineDevices: 1,
            totalDevices: 2,
          ),
        ],
      );
      final body = MessageTemplate.campusStatus
          .render(summary, formatTime: utcTime)
          .body;
      expect(body, contains('- North Hall: 1 of 2 devices offline'));
    });
  });
}
