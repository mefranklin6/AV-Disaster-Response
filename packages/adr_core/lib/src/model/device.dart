import 'package:meta/meta.dart';

import 'codec.dart';
import 'identity.dart';
import 'observation.dart';

/// A canonical device: the identities that different sources report for the
/// same physical box, merged by de-duplication.
@immutable
final class Device {
  /// Creates a device.
  Device({
    required this.id,
    List<DeviceIdentity> identities = const [],
    this.roomId,
    this.buildingId,
    required this.displayName,
    this.deviceType,
    this.retired = false,
    this.critical = false,
    this.manualRoomAssignment = false,
  }) : identities = List.unmodifiable(identities);

  /// Decodes a device written by [toJson].
  factory Device.fromJson(Object? json) {
    final map = asJsonMap(json, 'device');
    return Device(
      id: readString(map, 'id'),
      identities: readList(map, 'identities', DeviceIdentity.fromJson),
      roomId: readOptString(map, 'roomId'),
      buildingId: readOptString(map, 'buildingId'),
      displayName: readString(map, 'displayName'),
      deviceType: readOptString(map, 'deviceType'),
      retired: readBoolOr(map, 'retired', false),
      critical: readBoolOr(map, 'critical', false),
      manualRoomAssignment: readBoolOr(map, 'manualRoomAssignment', false),
    );
  }

  /// Stable identifier, kept across re-merges.
  final String id;

  /// One identity per reporting source.
  final List<DeviceIdentity> identities;

  /// The room the device is in, when matched.
  final String? roomId;

  /// The building the device is in, when known (possibly without a room).
  final String? buildingId;

  /// Name shown to the commander.
  final String displayName;

  /// Device type used for service-time defaults, such as "projector".
  final String? deviceType;

  /// Whether the commander retired the device; retired devices are not
  /// tracked or alerted on.
  final bool retired;

  /// Whether the commander flagged the device as critical.
  final bool critical;

  /// Whether [roomId] was set by hand; matching must not overwrite it.
  final bool manualRoomAssignment;

  /// The IDs of the sources that report this device.
  Set<String> get sourceIds => {for (final i in identities) i.sourceId};

  /// Every normalized MAC address across identities.
  Set<String> get macs => {for (final i in identities) ?i.macKey};

  /// Every IPv4 address across identities.
  Set<String> get ips => {for (final i in identities) ?i.ipKey};

  /// The identity from [sourceId], or `null`.
  DeviceIdentity? identityFrom(String sourceId) {
    for (final identity in identities) {
      if (identity.sourceId == sourceId) return identity;
    }
    return null;
  }

  /// Returns a copy with the given fields replaced. The `clear` flags set
  /// the matching optional field to `null`.
  Device copyWith({
    List<DeviceIdentity>? identities,
    String? roomId,
    bool clearRoomId = false,
    String? buildingId,
    bool clearBuildingId = false,
    String? displayName,
    String? deviceType,
    bool clearDeviceType = false,
    bool? retired,
    bool? critical,
    bool? manualRoomAssignment,
  }) => Device(
    id: id,
    identities: identities ?? this.identities,
    roomId: clearRoomId ? null : roomId ?? this.roomId,
    buildingId: clearBuildingId ? null : buildingId ?? this.buildingId,
    displayName: displayName ?? this.displayName,
    deviceType: clearDeviceType ? null : deviceType ?? this.deviceType,
    retired: retired ?? this.retired,
    critical: critical ?? this.critical,
    manualRoomAssignment: manualRoomAssignment ?? this.manualRoomAssignment,
  );

  /// Encodes this device as JSON.
  JsonMap toJson() => {
    'id': id,
    'identities': [for (final identity in identities) identity.toJson()],
    'roomId': ?roomId,
    'buildingId': ?buildingId,
    'displayName': displayName,
    'deviceType': ?deviceType,
    'retired': retired,
    'critical': critical,
    'manualRoomAssignment': manualRoomAssignment,
  };

  @override
  bool operator ==(Object other) =>
      other is Device &&
      other.id == id &&
      deepEquality.equals(other.identities, identities) &&
      other.roomId == roomId &&
      other.buildingId == buildingId &&
      other.displayName == displayName &&
      other.deviceType == deviceType &&
      other.retired == retired &&
      other.critical == critical &&
      other.manualRoomAssignment == manualRoomAssignment;

  @override
  int get hashCode => Object.hash(
    id,
    deepEquality.hash(identities),
    roomId,
    buildingId,
    displayName,
    deviceType,
    retired,
    critical,
    manualRoomAssignment,
  );

  @override
  String toString() => 'Device($id, $displayName)';
}

/// A device's state after fusing every source's reading.
enum DeviceState {
  /// Every usable source reports it working.
  online,

  /// Usable sources report it down.
  offline,

  /// Usable sources report a fault, but it responds.
  degraded,

  /// No usable reading: data is stale or every reporting source is down.
  /// A source outage gives Unknown, never Offline.
  unknown,

  /// Usable sources disagree.
  conflict,
}

/// The fused state of one device, with each source's reading for the detail
/// view.
@immutable
final class FusedStatus {
  /// Creates a fused status.
  FusedStatus({
    required this.deviceId,
    required this.state,
    Map<String, Observation> perSource = const {},
    required this.since,
  }) : perSource = Map.unmodifiable(perSource);

  /// Decodes a status written by [toJson].
  factory FusedStatus.fromJson(Object? json) {
    final map = asJsonMap(json, 'status');
    final perSource = readOptMap(map, 'perSource') ?? const {};
    return FusedStatus(
      deviceId: readString(map, 'deviceId'),
      state: readEnumOr(map, 'state', DeviceState.values, DeviceState.unknown),
      perSource: {
        for (final MapEntry(:key, :value) in perSource.entries)
          key: Observation.fromJson(value),
      },
      since: readDate(map, 'since'),
    );
  }

  /// The device.
  final String deviceId;

  /// The fused state.
  final DeviceState state;

  /// The latest reading from each source, keyed by source ID.
  final Map<String, Observation> perSource;

  /// When the device entered [state].
  final DateTime since;

  /// Encodes this status as JSON.
  JsonMap toJson() => {
    'deviceId': deviceId,
    'state': state.name,
    'perSource': {
      for (final MapEntry(:key, :value) in perSource.entries)
        key: value.toJson(),
    },
    'since': encodeDate(since),
  };

  @override
  bool operator ==(Object other) =>
      other is FusedStatus &&
      other.deviceId == deviceId &&
      other.state == state &&
      deepEquality.equals(other.perSource, perSource) &&
      sameMoment(other.since, since);

  @override
  int get hashCode => Object.hash(
    deviceId,
    state,
    deepEquality.hash(perSource),
    momentHash(since),
  );

  @override
  String toString() => 'FusedStatus($deviceId, ${state.name})';
}
