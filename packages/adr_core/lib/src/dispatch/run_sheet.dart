import 'package:meta/meta.dart';

import '../comms/plain_text.dart';
import '../model/campus.dart';
import 'plan.dart';

/// Facts about one room for its run-sheet line. The caller builds these
/// from the fused device states and today's schedule; they never hold
/// person names.
@immutable
final class RoomFacts {
  /// Creates room facts.
  const RoomFacts({this.offline, this.inSessionUntil, this.nextClassStart});

  /// What is offline, such as `Projector and touch panel offline (2 of 3
  /// devices)`.
  final String? offline;

  /// When the class in session ends, if one is in session.
  final DateTime? inSessionUntil;

  /// When the next class starts, if one is booked later.
  final DateTime? nextClassStart;
}

/// Renders a [Plan] as plain text for pasting into Teams or email.
///
/// Each technician's sheet lists, in order, the building, the rooms low to
/// high with what is offline and class timing, and the expected arrival.
/// The sheet holds no person names: only the technician label the
/// commander entered, building and room names, and device facts.
final class RunSheet {
  /// Creates a renderer.
  ///
  /// [buildings] supply names and acronyms; [roomFacts] is keyed by room
  /// ID. [formatTime] defaults to local `HH:mm`.
  RunSheet({
    Iterable<Building> buildings = const [],
    Map<String, RoomFacts> roomFacts = const {},
    TimeFormatter? formatTime,
  }) : _buildings = {for (final b in buildings) b.id: b},
       _facts = Map.unmodifiable(roomFacts),
       _time = formatTime ?? PlainText.clockTime;

  final Map<String, Building> _buildings;
  final Map<String, RoomFacts> _facts;
  final TimeFormatter _time;

  String _buildingLabel(String id) {
    final building = _buildings[id];
    if (building == null) return PlainText.clean(id, singleLine: true);
    final name = PlainText.clean(building.name, singleLine: true);
    final acronym = building.acronym == null
        ? ''
        : PlainText.clean(building.acronym!, singleLine: true);
    return acronym.isEmpty || acronym == name ? name : '$name ($acronym)';
  }

  /// The sheet for one technician's [route], planned at [plannedAt].
  String route(TechnicianRoute route, {DateTime? plannedAt}) {
    final out = StringBuffer();
    final label = PlainText.clean(route.label, singleLine: true);
    out.write('$label: run sheet');
    if (plannedAt != null) out.write(', planned ${_time(plannedAt)}');
    out.writeln();
    if (route.stops.isEmpty) {
      out.writeln('No rooms assigned.');
      return out.toString().trimRight();
    }
    for (var i = 0; i < route.stops.length; i++) {
      final stop = route.stops[i];
      out.write('${i + 1}. ${_buildingLabel(stop.buildingId)}, ');
      out.write('ETA ${_time(stop.arrival)}');
      if (stop.kept) {
        out.write(', in progress');
      } else if (stop.travelMinutes >= 0.5) {
        out.write(', ${PlainText.minutes(stop.travelMinutes)} walk');
      }
      out.writeln();
      for (var k = 0; k < stop.rooms.length; k++) {
        out.writeln('   ${_letter(k)}. ${_roomLine(stop.rooms[k])}');
      }
    }
    return out.toString().trimRight();
  }

  String _roomLine(PlannedRoom room) {
    final tags = [
      room.priority.label,
      if (room.inProgress) 'in progress',
      if (room.addedWhileThere) 'while there',
    ];
    final line = StringBuffer(
      'Room ${PlainText.clean(room.roomNumber, singleLine: true)} '
      '(${tags.join(', ')}), ETA ${_time(room.eta)}',
    );
    final facts = _facts[room.roomId];
    final details = <String>[
      if (facts?.offline case final offline?
          when PlainText.clean(offline, singleLine: true).isNotEmpty)
        _sentence(PlainText.clean(offline, singleLine: true)),
      if (facts?.inSessionUntil case final until?)
        'Class in session until ${_time(until)}.',
      if (facts?.nextClassStart case final start?)
        'Class starts ${_time(start)}.',
    ];
    if (details.isNotEmpty) line.write(': ${details.join(' ')}');
    return line.toString();
  }

  /// The whole plan: a header, every technician's sheet, and the rooms not
  /// assigned.
  String plan(Plan plan) {
    final out = StringBuffer();
    final rooms = plan.routes.fold(0, (n, r) => n + r.rooms.length);
    final buildings = {
      for (final route in plan.routes)
        for (final stop in route.stops) stop.buildingId,
    };
    out.writeln('Dispatch plan, ${_time(plan.createdAt)}');
    out.writeln(
      '${PlainText.count(plan.routes.length, 'technician')}, '
      '${PlainText.count(rooms, 'room')} in '
      '${PlainText.count(buildings.length, 'building')}.',
    );
    for (final route in plan.routes) {
      out.writeln();
      out.writeln(this.route(route));
    }
    if (plan.unassigned.isNotEmpty) {
      out.writeln();
      out.writeln('Not assigned:');
      final sorted = [...plan.unassigned]
        ..sort((a, b) {
          final byPriority = a.priority.compareTo(b.priority);
          if (byPriority != 0) return byPriority;
          final byBuilding = a.buildingId.compareTo(b.buildingId);
          return byBuilding != 0 ? byBuilding : a.roomId.compareTo(b.roomId);
        });
      for (final job in sorted) {
        out.writeln(
          '- ${_buildingLabel(job.buildingId)} room '
          '${PlainText.clean(job.roomNumber, singleLine: true)} '
          '(${job.priority.label}): ${job.reasonText}',
        );
      }
    }
    return out.toString().trimRight();
  }

  static String _letter(int index) {
    const letters = 'abcdefghijklmnopqrstuvwxyz';
    return index < letters.length ? letters[index] : '${index + 1}';
  }

  static String _sentence(String text) =>
      text.endsWith('.') || text.endsWith('!') || text.endsWith('?')
      ? text
      : '$text.';
}
