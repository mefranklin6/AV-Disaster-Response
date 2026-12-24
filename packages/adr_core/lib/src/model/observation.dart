import 'package:meta/meta.dart';

import 'codec.dart';
import 'identity.dart';
import 'source.dart';

/// What one source says about a device's state.
enum ObservedState {
  /// The source reports the device working.
  online,

  /// The source reports the device unreachable or powered off.
  offline,

  /// The source reports a fault, but the device still responds.
  degraded,

  /// The source has no current reading.
  unknown,
}

/// One source's reading of one device at one time.
@immutable
final class Observation {
  /// Creates an observation.
  const Observation({
    required this.sourceId,
    required this.nativeId,
    required this.state,
    required this.observedAt,
    this.detail,
  });

  /// Decodes an observation written by [toJson].
  factory Observation.fromJson(Object? json) {
    final map = asJsonMap(json, 'observation');
    return Observation(
      sourceId: readString(map, 'sourceId'),
      nativeId: readString(map, 'nativeId'),
      state: readEnumOr(
        map,
        'state',
        ObservedState.values,
        ObservedState.unknown,
      ),
      observedAt: readDate(map, 'observedAt'),
      detail: readOptString(map, 'detail'),
    );
  }

  /// The source that made the reading.
  final String sourceId;

  /// The source's ID for the device; pairs with a `DeviceIdentity`.
  final String nativeId;

  /// The reported state.
  final ObservedState state;

  /// When the source made the reading (or, if it does not say, when it was
  /// fetched).
  final DateTime observedAt;

  /// Short vendor detail, such as "Lamp fault". No personal data.
  final String? detail;

  /// `"sourceId/nativeId"`, matching `DeviceIdentity.key`.
  String get key => '$sourceId/$nativeId';

  /// Encodes this observation as JSON.
  JsonMap toJson() => {
    'sourceId': sourceId,
    'nativeId': nativeId,
    'state': state.name,
    'observedAt': encodeDate(observedAt),
    'detail': ?detail,
  };

  @override
  bool operator ==(Object other) =>
      other is Observation &&
      other.sourceId == sourceId &&
      other.nativeId == nativeId &&
      other.state == state &&
      sameMoment(other.observedAt, observedAt) &&
      other.detail == detail;

  @override
  int get hashCode =>
      Object.hash(sourceId, nativeId, state, momentHash(observedAt), detail);

  @override
  String toString() => 'Observation($key, ${state.name})';
}

/// Everything one poll of one source returned.
@immutable
final class SourceSnapshot {
  /// Creates a snapshot.
  SourceSnapshot({
    required this.sourceId,
    required this.fetchedAt,
    List<DeviceIdentity> identities = const [],
    List<Observation> observations = const [],
    required this.health,
  }) : identities = List.unmodifiable(identities),
       observations = List.unmodifiable(observations);

  /// Decodes a snapshot written by [toJson].
  factory SourceSnapshot.fromJson(Object? json) {
    final map = asJsonMap(json, 'snapshot');
    return SourceSnapshot(
      sourceId: readString(map, 'sourceId'),
      fetchedAt: readDate(map, 'fetchedAt'),
      identities: readList(map, 'identities', DeviceIdentity.fromJson),
      observations: readList(map, 'observations', Observation.fromJson),
      health: SourceHealth.fromJson(map['health']),
    );
  }

  /// The source polled.
  final String sourceId;

  /// When the poll finished.
  final DateTime fetchedAt;

  /// Every device the source knows about.
  final List<DeviceIdentity> identities;

  /// The state of each device the source can read.
  final List<Observation> observations;

  /// The source's health after this poll.
  final SourceHealth health;

  /// Encodes this snapshot as JSON.
  JsonMap toJson() => {
    'sourceId': sourceId,
    'fetchedAt': encodeDate(fetchedAt),
    'identities': [for (final identity in identities) identity.toJson()],
    'observations': [for (final o in observations) o.toJson()],
    'health': health.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is SourceSnapshot &&
      other.sourceId == sourceId &&
      sameMoment(other.fetchedAt, fetchedAt) &&
      deepEquality.equals(other.identities, identities) &&
      deepEquality.equals(other.observations, observations) &&
      other.health == health;

  @override
  int get hashCode => Object.hash(
    sourceId,
    momentHash(fetchedAt),
    deepEquality.hash(identities),
    deepEquality.hash(observations),
    health,
  );

  @override
  String toString() =>
      'SourceSnapshot($sourceId, ${identities.length} identities, '
      '${observations.length} observations)';
}
