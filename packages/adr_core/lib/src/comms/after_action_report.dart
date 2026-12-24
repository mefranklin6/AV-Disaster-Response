import '../model/campus.dart';
import '../model/incident.dart';
import '../model/redaction.dart';
import '../model/room.dart';
import '../model/technician.dart';
import 'plain_text.dart';

/// Renders an [Incident] as an after-action report in Markdown or CSV.
///
/// The report holds the incident's timeline, each room's outcome, durations
/// and counts. It holds no secrets and no person names:
/// 1. Free text (timeline entries, room notes) passes through
///    `Redaction.redactText`.
/// 2. Technician labels are user-entered and may be names, so by default
///    they are replaced with `Technician 1`, `Technician 2` and so on, also
///    inside free text. Set [includeTechnicianLabels] to keep them.
///
/// Free text can only be checked for the labels the report knows: the
/// incident's technicians, those who left it (`Incident.formerTechnicians`)
/// and `otherTechnicians`, such as the roster.
final class AfterActionReport {
  /// Creates a report for [incident].
  ///
  /// [rooms] and [buildings] supply labels; unknown IDs print as the ID.
  /// [now] ends the duration of an incident that is still open.
  /// [formatDateTime] defaults to local `yyyy-MM-dd HH:mm`.
  /// [otherTechnicians], such as the whole roster, have their labels
  /// hidden too, numbered after the incident's own technicians and those
  /// who left it.
  AfterActionReport(
    this.incident, {
    Iterable<Room> rooms = const [],
    Iterable<Building> buildings = const [],
    Iterable<Technician> otherTechnicians = const [],
    this.includeTechnicianLabels = false,
    required this.now,
    TimeFormatter? formatDateTime,
  }) : _rooms = {for (final room in rooms) room.id: room},
       _buildings = {for (final b in buildings) b.id: b},
       _everyLabel = [
         ...incident.technicians,
         ...incident.formerTechnicians,
         ...otherTechnicians,
       ],
       _time = formatDateTime ?? PlainText.dateTime;

  static List<Technician> _distinct(List<Technician> technicians) {
    final seen = <String>{};
    return [
      for (final t in technicians)
        if (seen.add(t.id)) t,
    ];
  }

  /// The incident reported on.
  final Incident incident;

  /// Whether to print technician labels as entered.
  final bool includeTechnicianLabels;

  /// The moment an open incident's duration runs to.
  final DateTime now;

  final Map<String, Room> _rooms;
  final Map<String, Building> _buildings;
  // Every technician entry known, in numbering order. One ID can appear
  // more than once, under each label it has had.
  final List<Technician> _everyLabel;

  // One entry per ID, in numbering order: `Technician 1` is the first.
  late final List<Technician> _technicians = _distinct(_everyLabel);

  late final Map<String, int> _numberOf = {
    for (var i = 0; i < _technicians.length; i++) _technicians[i].id: i + 1,
  };
  final TimeFormatter _time;

  late final Map<String, String> _techNames = {
    for (var i = 0; i < _technicians.length; i++)
      _technicians[i].id: includeTechnicianLabels
          ? _clean(_technicians[i].label)
          : 'Technician ${i + 1}',
  };

  // Each label to hide inside free text, lower-cased, with its stand-in.
  // A label shared by two people maps to the first of them. A technician
  // whose label changed has each of their labels hidden under one number.
  late final Map<String, String> _labelStandIns = {
    for (final t in _everyLabel.reversed)
      if (_clean(t.label).isNotEmpty)
        _clean(t.label).toLowerCase(): 'Technician ${_numberOf[t.id]}',
  };

  // One pattern for every label, longest first so "Tech 10" wins over
  // "Tech 1". Replacing in a single pass means a stand-in is never matched
  // again by a shorter label.
  late final RegExp? _labelPattern = _buildLabelPattern();

  RegExp? _buildLabelPattern() {
    if (includeTechnicianLabels || _labelStandIns.isEmpty) return null;
    final labels = _labelStandIns.keys.toList()
      ..sort((a, b) {
        final byLength = b.length.compareTo(a.length);
        return byLength != 0 ? byLength : a.compareTo(b);
      });
    final alternatives = labels.map(RegExp.escape).join('|');
    return RegExp(
      r'(?<![\w])(?:' + alternatives + r')(?![\w])',
      caseSensitive: false,
    );
  }

  static String _clean(String text) => PlainText.clean(text, singleLine: true);

  String _freeText(String text) {
    final result = Redaction.redactText(_clean(text));
    final pattern = _labelPattern;
    if (pattern == null) return result;
    return result.replaceAllMapped(
      pattern,
      (m) => _labelStandIns[m[0]!.toLowerCase()] ?? 'Technician',
    );
  }

  String _technician(String? id) {
    if (id == null) return '';
    return _techNames[id] ?? 'Technician (not on roster)';
  }

  String _buildingOf(String roomId) {
    final buildingId = _rooms[roomId]?.buildingId;
    if (buildingId == null) return '';
    return _clean(_buildings[buildingId]?.name ?? buildingId);
  }

  String _roomLabel(String roomId) {
    final room = _rooms[roomId];
    return _clean(room == null ? roomId : room.number);
  }

  DateTime get _end => incident.closedAt ?? now;

  double _minutesSinceOpen(DateTime at) =>
      at.difference(incident.openedAt).inSeconds / Duration.secondsPerMinute;

  static String _outcome(RoomWorkState state) => switch (state) {
    RoomWorkState.pending => 'Not started',
    RoomWorkState.assigned => 'Assigned, not started',
    RoomWorkState.inProgress => 'In progress',
    RoomWorkState.done => 'Done',
    RoomWorkState.blocked => 'Blocked',
  };

  static String _stateLabel(IncidentState state) => switch (state) {
    IncidentState.suspected => 'Suspected',
    IncidentState.active => 'Active',
    IncidentState.recovering => 'Recovering',
    IncidentState.closed => 'Closed',
  };

  static String _kindLabel(IncidentKind kind) => switch (kind) {
    IncidentKind.unspecified => 'Unspecified',
    IncidentKind.power => 'Power',
    IncidentKind.network => 'Network',
    IncidentKind.firmware => 'Firmware',
    IncidentKind.dataSource => 'Data source',
    IncidentKind.other => 'Other',
  };

  static String _timelineKind(TimelineKind kind) => switch (kind) {
    TimelineKind.stateChange => 'State change',
    TimelineKind.detection => 'Detection',
    TimelineKind.roomUpdate => 'Room update',
    TimelineKind.plan => 'Plan',
    TimelineKind.technician => 'Technician',
    TimelineKind.message => 'Message',
    TimelineKind.note => 'Note',
  };

  /// Room work records sorted by building, then room number.
  List<RoomWork> get _work {
    final list = incident.roomWork.values.toList();
    list.sort((a, b) {
      final byBuilding = _buildingOf(a.roomId).compareTo(_buildingOf(b.roomId));
      if (byBuilding != 0) return byBuilding;
      final byNumber = RoomNumber.parse(_roomLabel(a.roomId))
          .compareTo(RoomNumber.parse(_roomLabel(b.roomId)));
      return byNumber != 0 ? byNumber : a.roomId.compareTo(b.roomId);
    });
    return list;
  }

  /// Timeline entries by time; entries at the same moment keep their
  /// recorded order (`List.sort` alone is not stable).
  List<TimelineEntry> get _timeline {
    final indexed = [
      for (var i = 0; i < incident.timeline.length; i++)
        (i, incident.timeline[i]),
    ];
    indexed.sort((a, b) {
      final byTime = a.$2.at.compareTo(b.$2.at);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });
    return [for (final (_, entry) in indexed) entry];
  }

  /// Rooms per outcome, in [RoomWorkState] order.
  Map<RoomWorkState, int> get outcomeCounts => {
    for (final state in RoomWorkState.values)
      state: incident.roomWork.values.where((w) => w.state == state).length,
  };

  /// Minutes from opening to each done room's last update, in room order.
  List<double> get minutesToDone => [
    for (final work in _work)
      if (work.state == RoomWorkState.done) _minutesSinceOpen(work.updatedAt),
  ];

  /// The report as Markdown.
  String toMarkdown() {
    final out = StringBuffer();
    final counts = outcomeCounts;
    final done = minutesToDone;
    final sortedDone = [...done]..sort();
    out.writeln('# After-action report');
    out.writeln();
    out.writeln('## Summary');
    out.writeln();
    out.writeln('- Incident: ${_md(incident.id)}');
    out.writeln('- State: ${_stateLabel(incident.state)}');
    out.writeln("- Commander's label: ${_kindLabel(incident.kind)}");
    out.writeln(
      '- Opened by: ${switch (incident.trigger) {
        AutoTrigger(:final ruleId) => 'detection rule ${_md(_clean(ruleId))}',
        ManualTrigger() => 'the commander',
      }}',
    );
    out.writeln('- Opened: ${_time(incident.openedAt)}');
    out.writeln(
      incident.closedAt == null
          ? '- Closed: not yet (report made ${_time(now)})'
          : '- Closed: ${_time(incident.closedAt!)}',
    );
    out.writeln('- Duration: ${PlainText.minutes(_minutesSinceOpen(_end))}');
    out.writeln('- Devices affected: ${incident.affectedDeviceIds.length}');
    final outcomes = [
      for (final s in RoomWorkState.values)
        if (counts[s]! > 0) '${counts[s]} ${_outcome(s).toLowerCase()}',
    ];
    out.writeln(
      outcomes.isEmpty
          ? '- Rooms: 0'
          : '- Rooms: ${incident.roomWork.length} (${outcomes.join(', ')})',
    );
    out.writeln('- Technicians: ${incident.technicians.length}');
    if (sortedDone.isNotEmpty) {
      final median = sortedDone.length.isOdd
          ? sortedDone[sortedDone.length ~/ 2]
          : (sortedDone[sortedDone.length ~/ 2 - 1] +
                    sortedDone[sortedDone.length ~/ 2]) /
                2;
      out.writeln(
        '- Time to done: median ${PlainText.minutes(median)}, '
        'last room ${PlainText.minutes(sortedDone.last)}',
      );
    }

    if (incident.patternHints.isNotEmpty) {
      out.writeln();
      out.writeln('## Patterns noted');
      out.writeln();
      for (final hint in incident.patternHints) {
        out.writeln('- ${_md(_freeText(hint.text))}');
      }
    }

    out.writeln();
    out.writeln('## Room work');
    out.writeln();
    if (incident.roomWork.isEmpty) {
      out.writeln('No room work was recorded.');
    } else {
      out.writeln(
        '| Building | Room | Outcome | Technician | Last update '
        '| Minutes from opening | Note |',
      );
      out.writeln('| --- | --- | --- | --- | --- | --- | --- |');
      for (final work in _work) {
        out.writeln(
          '| ${_md(_buildingOf(work.roomId))} '
          '| ${_md(_roomLabel(work.roomId))} '
          '| ${_outcome(work.state)} '
          '| ${_md(_technician(work.technicianId))} '
          '| ${_time(work.updatedAt)} '
          '| ${_minutesSinceOpen(work.updatedAt).round()} '
          '| ${_md(work.note == null ? '' : _freeText(work.note!))} |',
        );
      }
    }

    out.writeln();
    out.writeln('## Timeline');
    out.writeln();
    if (incident.timeline.isEmpty) {
      out.writeln('No timeline entries.');
    } else {
      out.writeln('| Time | Kind | Event |');
      out.writeln('| --- | --- | --- |');
      for (final entry in _timeline) {
        out.writeln(
          '| ${_time(entry.at)} | ${_timelineKind(entry.kind)} '
          '| ${_md(_freeText(entry.text))} |',
        );
      }
    }
    return out.toString();
  }

  /// One row per room: building, room, outcome, technician, last update,
  /// minutes from opening and note.
  String roomWorkCsv() {
    final rows = <List<String>>[
      [
        'building',
        'room',
        'outcome',
        'technician',
        'last_update',
        'minutes_from_opening',
        'note',
      ],
      for (final work in _work)
        [
          _buildingOf(work.roomId),
          _roomLabel(work.roomId),
          _outcome(work.state),
          _technician(work.technicianId),
          _time(work.updatedAt),
          _minutesSinceOpen(work.updatedAt).round().toString(),
          work.note == null ? '' : _freeText(work.note!),
        ],
    ];
    return _csv(rows, numericColumns: const {5});
  }

  /// One row per timeline entry: time, minutes from opening, kind and
  /// event.
  String timelineCsv() {
    final rows = <List<String>>[
      ['time', 'minutes_from_opening', 'kind', 'event'],
      for (final entry in _timeline)
        [
          _time(entry.at),
          _minutesSinceOpen(entry.at).round().toString(),
          _timelineKind(entry.kind),
          _freeText(entry.text),
        ],
    ];
    return _csv(rows, numericColumns: const {1});
  }

  static final RegExp _mdSpecial = RegExp(r'[\\|`*_\[\]<>]');

  // Escapes text for a Markdown table cell or list item.
  static String _md(String text) =>
      _clean(text).replaceAllMapped(_mdSpecial, (m) => '\\${m[0]}');

  static final RegExp _formulaStart = RegExp(r'^[=+\-@\t\r]');

  // RFC 4180 CSV with CRLF line ends. Text cells that a spreadsheet would
  // run as a formula get a leading apostrophe.
  static String _csv(
    List<List<String>> rows, {
    Set<int> numericColumns = const {},
  }) {
    final out = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      final cells = <String>[];
      for (var c = 0; c < rows[r].length; c++) {
        var cell = PlainText.clean(rows[r][c], singleLine: true);
        if (r > 0 &&
            !numericColumns.contains(c) &&
            _formulaStart.hasMatch(cell)) {
          cell = "'$cell";
        }
        if (cell.contains(RegExp('[",\r\n]'))) {
          cell = '"${cell.replaceAll('"', '""')}"';
        }
        cells.add(cell);
      }
      out.write('${cells.join(',')}\r\n');
    }
    return out.toString();
  }
}
