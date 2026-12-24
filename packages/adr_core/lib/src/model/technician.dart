import 'package:meta/meta.dart';

import 'campus.dart';
import 'codec.dart';
import 'geo.dart';

/// Where a technician starts their run: a named campus place or a point.
@immutable
sealed class TechnicianStart {
  const TechnicianStart();

  /// Starts at the campus place with [placeId].
  const factory TechnicianStart.place(String placeId) = StartAtPlace;

  /// Starts at [point].
  const factory TechnicianStart.point(GeoPoint point) = StartAtPoint;

  /// Decodes a start written by [toJson].
  factory TechnicianStart.fromJson(Object? json) {
    final map = asJsonMap(json, 'start');
    return switch (readString(map, 'type')) {
      'place' => StartAtPlace(readString(map, 'placeId')),
      'point' => StartAtPoint(GeoPoint.fromJson(map['point'])),
      _ => throw const FormatException('Unknown technician start type.'),
    };
  }

  /// The start point on [campus], or `null` when it names an unknown place.
  GeoPoint? resolve(Campus campus);

  /// Encodes this start as JSON.
  JsonMap toJson();
}

/// Starts at a named campus place, such as the AV shop.
final class StartAtPlace extends TechnicianStart {
  /// Creates a start at the place with [placeId].
  const StartAtPlace(this.placeId);

  /// The `NamedPlace.id`.
  final String placeId;

  @override
  GeoPoint? resolve(Campus campus) => campus.placeById(placeId)?.point;

  @override
  JsonMap toJson() => {'type': 'place', 'placeId': placeId};

  @override
  bool operator ==(Object other) =>
      other is StartAtPlace && other.placeId == placeId;

  @override
  int get hashCode => placeId.hashCode;

  @override
  String toString() => 'StartAtPlace($placeId)';
}

/// Starts at a point, such as where the technician is now.
final class StartAtPoint extends TechnicianStart {
  /// Creates a start at [point].
  const StartAtPoint(this.point);

  /// Where the technician starts.
  final GeoPoint point;

  @override
  GeoPoint? resolve(Campus campus) => point;

  @override
  JsonMap toJson() => {'type': 'point', 'point': point.toJson()};

  @override
  bool operator ==(Object other) =>
      other is StartAtPoint && other.point == point;

  @override
  int get hashCode => point.hashCode;

  @override
  String toString() => 'StartAtPoint($point)';
}

/// A technician the planner can assign rooms to.
///
/// [label] is what the commander calls them on the radio. Prefer a call
/// sign such as "Tech 1" or a first name over a full name: it appears on
/// run sheets and in config exports.
///
/// The roster in `AppConfig` holds where each technician normally starts.
/// During an incident the commander updates [currentBuildingId] as people
/// report in, and replanning starts each run from there (see [origin]).
@immutable
final class Technician {
  /// Creates a technician.
  const Technician({
    required this.id,
    required this.label,
    this.start,
    this.available = true,
    this.currentBuildingId,
    this.positionUpdatedAt,
  });

  /// Decodes a technician written by [toJson].
  factory Technician.fromJson(Object? json) {
    final map = asJsonMap(json, 'technician');
    final start = map['start'];
    return Technician(
      id: readString(map, 'id'),
      label: readString(map, 'label'),
      start: start == null ? null : TechnicianStart.fromJson(start),
      available: readBoolOr(map, 'available', true),
      currentBuildingId: readOptString(map, 'currentBuildingId'),
      positionUpdatedAt: readOptDate(map, 'positionUpdatedAt'),
    );
  }

  /// Stable identifier.
  final String id;

  /// Name or call sign.
  final String label;

  /// Where they start; `null` means the campus default shop.
  final TechnicianStart? start;

  /// Whether they can take work.
  final bool available;

  /// The building the technician last reported from during an incident, or
  /// `null` when they have not left their start yet.
  final String? currentBuildingId;

  /// When [currentBuildingId] was last set.
  final DateTime? positionUpdatedAt;

  /// The start point on [campus], falling back to the default shop.
  GeoPoint? startPoint(Campus campus) =>
      start?.resolve(campus) ?? campus.defaultShop?.point;

  /// Where the next plan should start this technician's run: the travel
  /// point of [currentBuildingId] when it is set and known, else
  /// [startPoint].
  GeoPoint? origin(Campus campus, Building? Function(String id) buildingById) {
    final current = currentBuildingId;
    final here = current == null ? null : buildingById(current)?.travelPoint;
    return here ?? startPoint(campus);
  }

  /// Returns a copy that reports being in [buildingId] at [at].
  Technician movedTo(String buildingId, DateTime at) =>
      copyWith(currentBuildingId: buildingId, positionUpdatedAt: at);

  /// Returns a copy with the given fields replaced. Set [clearStart] to use
  /// the default shop, and [clearPosition] to forget the current building.
  Technician copyWith({
    String? label,
    TechnicianStart? start,
    bool clearStart = false,
    bool? available,
    String? currentBuildingId,
    DateTime? positionUpdatedAt,
    bool clearPosition = false,
  }) => Technician(
    id: id,
    label: label ?? this.label,
    start: clearStart ? null : start ?? this.start,
    available: available ?? this.available,
    currentBuildingId: clearPosition
        ? null
        : currentBuildingId ?? this.currentBuildingId,
    positionUpdatedAt: clearPosition
        ? null
        : positionUpdatedAt ?? this.positionUpdatedAt,
  );

  /// Encodes this technician as JSON.
  JsonMap toJson() => {
    'id': id,
    'label': label,
    'start': ?start?.toJson(),
    'available': available,
    'currentBuildingId': ?currentBuildingId,
    if (positionUpdatedAt != null)
      'positionUpdatedAt': encodeDate(positionUpdatedAt!),
  };

  @override
  bool operator ==(Object other) =>
      other is Technician &&
      other.id == id &&
      other.label == label &&
      other.start == start &&
      other.available == available &&
      other.currentBuildingId == currentBuildingId &&
      sameMoment(other.positionUpdatedAt, positionUpdatedAt);

  @override
  int get hashCode => Object.hash(
    id,
    label,
    start,
    available,
    currentBuildingId,
    momentHash(positionUpdatedAt),
  );

  @override
  String toString() => 'Technician($id, $label)';
}
