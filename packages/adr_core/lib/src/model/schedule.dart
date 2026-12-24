import 'package:meta/meta.dart';

import 'codec.dart';

/// One booking of one room, reduced to what the priority engine needs.
///
/// There are deliberately no person fields: no instructor, organizer,
/// contact or event title (titles often contain names, such as "Office
/// hours - Dr. Example"). Schedule parsers drop those columns while reading,
/// so personal data never reaches memory, the database, logs or run sheets.
/// The priority rules only need where and when a room is in use, and,
/// optionally, how many people are expected.
///
/// [start] and [end] are instants: compare them with [DateTime.isBefore]
/// and friends, never by their fields. Decoded entries hold UTC values; use
/// [DateTime.toLocal] before asking which calendar day an entry is on.
@immutable
final class ScheduleEntry {
  /// Creates an entry. Throws [ArgumentError] when [end] is before [start].
  ScheduleEntry({
    required this.sourceId,
    required this.locationText,
    this.roomId,
    required this.start,
    required this.end,
    this.eventType,
    this.headcount,
  }) {
    if (end.isBefore(start)) {
      throw ArgumentError.value(end, 'end', 'must not be before start');
    }
    if (headcount != null && headcount! < 0) {
      throw ArgumentError.value(headcount, 'headcount', 'must not be negative');
    }
  }

  /// Decodes an entry written by [toJson].
  factory ScheduleEntry.fromJson(Object? json) {
    final map = asJsonMap(json, 'scheduleEntry');
    try {
      return ScheduleEntry(
        sourceId: readString(map, 'sourceId'),
        locationText: readString(map, 'locationText'),
        roomId: readOptString(map, 'roomId'),
        start: readDate(map, 'start'),
        end: readDate(map, 'end'),
        eventType: readOptString(map, 'eventType'),
        headcount: readOptInt(map, 'headcount'),
      );
    } on ArgumentError catch (e) {
      throw FormatException('Invalid schedule entry: ${e.message}');
    }
  }

  /// The schedule source this came from.
  final String sourceId;

  /// The location exactly as the schedule gives it, such as "SCI 124", for
  /// the matching pipeline.
  final String locationText;

  /// The matched room, once matching has run.
  final String? roomId;

  /// When the booking starts.
  final DateTime start;

  /// When the booking ends.
  final DateTime end;

  /// A category such as "Lecture" or "Exam"; never a free-text title.
  final String? eventType;

  /// Expected attendance, when the source provides it.
  final int? headcount;

  /// Whether the room is in use at [at] (start inclusive, end exclusive).
  bool isInSessionAt(DateTime at) => !at.isBefore(start) && at.isBefore(end);

  /// Time left in the booking at [at]; zero once it has ended.
  Duration remainingAt(DateTime at) =>
      at.isBefore(end) ? end.difference(at) : Duration.zero;

  /// Returns a copy with the given fields replaced. Set [clearRoomId] to
  /// remove the room match.
  ScheduleEntry copyWith({
    String? locationText,
    String? roomId,
    bool clearRoomId = false,
    DateTime? start,
    DateTime? end,
    String? eventType,
    int? headcount,
  }) => ScheduleEntry(
    sourceId: sourceId,
    locationText: locationText ?? this.locationText,
    roomId: clearRoomId ? null : roomId ?? this.roomId,
    start: start ?? this.start,
    end: end ?? this.end,
    eventType: eventType ?? this.eventType,
    headcount: headcount ?? this.headcount,
  );

  /// Encodes this entry as JSON.
  JsonMap toJson() => {
    'sourceId': sourceId,
    'locationText': locationText,
    'roomId': ?roomId,
    'start': encodeDate(start),
    'end': encodeDate(end),
    'eventType': ?eventType,
    'headcount': ?headcount,
  };

  @override
  bool operator ==(Object other) =>
      other is ScheduleEntry &&
      other.sourceId == sourceId &&
      other.locationText == locationText &&
      other.roomId == roomId &&
      sameMoment(other.start, start) &&
      sameMoment(other.end, end) &&
      other.eventType == eventType &&
      other.headcount == headcount;

  @override
  int get hashCode => Object.hash(
    sourceId,
    locationText,
    roomId,
    momentHash(start),
    momentHash(end),
    eventType,
    headcount,
  );

  @override
  String toString() => 'ScheduleEntry($locationText, $start - $end)';
}
