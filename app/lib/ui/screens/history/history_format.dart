import 'package:adr_core/adr_core.dart';
import 'package:intl/intl.dart';

import '../../../services/incident_service.dart';
import '../../widgets/time_text.dart';

/// Plain words and counts for the History screen, kept apart from the
/// widgets so they can be tested on their own.
abstract final class HistoryFormat {
  /// A date and clock time, such as "9 Mar 2026, 10:05".
  static String dateTime(DateTime moment, TimeText time) =>
      '${DateFormat('d MMM yyyy').format(moment.toLocal())}, '
      '${time.clock(moment)}';

  /// A length of time, such as "45 min", "2 h 5 min" or "3 d 4 h".
  static String duration(Duration d) {
    final minutes = d.isNegative ? 0 : d.inMinutes;
    if (minutes < 1) return 'Under 1 min';
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final restMinutes = minutes % 60;
    if (hours < 24) {
      return restMinutes == 0 ? '$hours h' : '$hours h $restMinutes min';
    }
    final days = hours ~/ 24;
    final restHours = hours % 24;
    return restHours == 0 ? '$days d' : '$days d $restHours h';
  }

  /// How long [incident] lasted, or has lasted so far at [now].
  static Duration lengthOf(Incident incident, DateTime now) =>
      (incident.closedAt ?? now).difference(incident.openedAt);

  /// The duration cell text: "2 h 5 min", or "2 h 5 min so far" while open.
  static String durationText(Incident incident, DateTime now) {
    final text = duration(lengthOf(incident, now));
    return incident.closedAt == null ? '$text so far' : text;
  }

  /// The commander's label for what kind of incident it was, in the same
  /// words as the Incident screen and the timeline ("Not sure").
  static String kind(IncidentKind kind) => incidentKindLabel(kind);

  /// How the incident was opened.
  static String openedBy(IncidentTrigger trigger) => switch (trigger) {
    AutoTrigger() => 'Detection rule, confirmed by the commander',
    ManualTrigger() => 'Declared by the commander',
  };

  /// What kind of timeline entry it is.
  static String timelineKind(TimelineKind kind) => switch (kind) {
    TimelineKind.stateChange => 'State change',
    TimelineKind.detection => 'Detection',
    TimelineKind.roomUpdate => 'Room update',
    TimelineKind.plan => 'Plan',
    TimelineKind.technician => 'Technician',
    TimelineKind.message => 'Message',
    TimelineKind.note => 'Note',
  };

  /// The rooms [incident] touched: rooms with recorded work, plus the rooms
  /// of its affected devices that [roomOfDevice] knows.
  static Set<String> affectedRooms(
    Incident incident, {
    String? Function(String deviceId)? roomOfDevice,
  }) {
    final rooms = <String>{...incident.roomWork.keys};
    if (roomOfDevice != null) {
      for (final id in incident.affectedDeviceIds) {
        final room = roomOfDevice(id);
        if (room != null) rooms.add(room);
      }
    }
    return rooms;
  }

  /// How many rooms of [incident] ended in [state].
  static int roomsIn(Incident incident, RoomWorkState state) =>
      incident.roomWork.values.where((w) => w.state == state).length;

  /// A room's label, such as "SCI 101", from [config]; the ID when the
  /// room is no longer configured.
  static String roomLabel(AppConfig? config, String roomId) {
    final room = config?.roomById(roomId);
    if (room == null) return roomId;
    return '${buildingCode(config, room.buildingId)} ${room.label}';
  }

  /// A building's short name, such as "SCI".
  static String buildingCode(AppConfig? config, String buildingId) {
    final building = config?.buildingById(buildingId);
    return building?.acronym ?? building?.name ?? buildingId;
  }

  /// A building's full name, or its ID when it is no longer configured.
  static String buildingName(AppConfig? config, String buildingId) =>
      config?.buildingById(buildingId)?.name ?? buildingId;

  /// The building of [roomId], or an empty string.
  static String buildingOfRoom(AppConfig? config, String roomId) {
    final room = config?.roomById(roomId);
    return room == null ? '' : buildingName(config, room.buildingId);
  }

  /// The room's number alone, such as "101".
  static String roomNumber(AppConfig? config, String roomId) =>
      config?.roomById(roomId)?.label ?? roomId;

  /// The format's name in the export dialog.
  static String formatLabel(AfterActionFormat format) => switch (format) {
    AfterActionFormat.markdown => 'Full report as Markdown (.md)',
    AfterActionFormat.roomWorkCsv => 'Room outcomes as CSV (.csv)',
    AfterActionFormat.timelineCsv => 'Timeline as CSV (.csv)',
  };

  /// What the format holds.
  static String formatHint(AfterActionFormat format) => switch (format) {
    AfterActionFormat.markdown =>
      'Summary, room outcomes and timeline in one document.',
    AfterActionFormat.roomWorkCsv => 'One row per room, for a spreadsheet.',
    AfterActionFormat.timelineCsv =>
      'One row per timeline entry, for a spreadsheet.',
  };

  /// The file extension, without the dot.
  static String extension(AfterActionFormat format) =>
      format == AfterActionFormat.markdown ? 'md' : 'csv';

  /// The suggested file name, such as `after-action-2026-03-09-1005.md`.
  static String fileName(Incident incident, AfterActionFormat format) {
    final stamp = DateFormat('yyyy-MM-dd-HHmm')
        .format(incident.openedAt.toLocal());
    final part = switch (format) {
      AfterActionFormat.markdown => '',
      AfterActionFormat.roomWorkCsv => '-rooms',
      AfterActionFormat.timelineCsv => '-timeline',
    };
    return 'after-action-$stamp$part.${extension(format)}';
  }

  /// [path] with the format's extension added when it has none.
  static String withExtension(String path, AfterActionFormat format) {
    final name = path.split(RegExp(r'[\\/]')).last;
    return name.contains('.') ? path : '$path.${extension(format)}';
  }

  /// The last part of [path], for messages.
  static String baseName(String path) => path.split(RegExp(r'[\\/]')).last;

  /// The retention note under the heading.
  static String retentionNote(RetentionSettings retention) =>
      'Closed incidents are deleted automatically '
      '${plural(retention.incidentDays, 'day')} after they close. '
      'Open incidents are never deleted automatically. '
      'Change this in Settings.';
}
