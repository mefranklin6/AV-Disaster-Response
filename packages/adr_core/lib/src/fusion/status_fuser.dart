import 'package:meta/meta.dart';

import '../model/device.dart';
import '../model/identity.dart';
import '../model/observation.dart';
import '../model/settings/polling_settings.dart';
import '../model/source.dart';

/// Combines every source's readings into one [FusedStatus] per device.
///
/// A reading **counts** only when all of these hold:
/// - its source's health is usable (`SourceStatus.isUsable`; a source with
///   no health record is not),
/// - it is fresh: no older than `PollingSettings.staleAfter` for the kind
///   of the identity it belongs to, and
/// - it says online, offline or degraded (an unknown reading never counts).
///
/// The device's state then follows from the readings that count:
///
/// | Counting readings | State |
/// | --- | --- |
/// | none | unknown |
/// | all online | online |
/// | all offline | offline |
/// | online or degraded, no offline | degraded (if any is degraded) |
/// | offline together with online or degraded | conflict |
///
/// So a source that is down or stale can never make a device Offline: its
/// readings become Unknown, never Offline.
///
/// `FusedStatus.perSource` holds the latest reading from each source. A
/// reading that does not count because its source is not usable or it is
/// stale is shown with state unknown and a factual detail, such as
/// "Last reading (offline) is 14 min old."
///
/// Retired devices get no status: they are left out of the result.
/// `FusedStatus.since` is kept from [previous] while the state is
/// unchanged, and is `now` otherwise.
@immutable
final class StatusFuser {
  /// Creates a fuser.
  const StatusFuser();

  /// Fuses the status of every device in [devices] that is not retired.
  ///
  /// [observations] may hold several readings per identity; the latest
  /// (by `observedAt`) is used. Readings for identities that no device has
  /// are ignored. [sourceHealth] is keyed by source ID. Set [incident] to
  /// use the shorter incident polling intervals for staleness.
  Map<String, FusedStatus> fuse({
    required Iterable<Device> devices,
    required Iterable<Observation> observations,
    required Map<String, SourceHealth> sourceHealth,
    Map<String, FusedStatus> previous = const {},
    required DateTime now,
    PollingSettings polling = const PollingSettings(),
    bool incident = false,
  }) {
    final latest = <String, Observation>{};
    for (final observation in observations) {
      final current = latest[observation.key];
      if (current == null ||
          observation.observedAt.isAfter(current.observedAt)) {
        latest[observation.key] = observation;
      }
    }

    final result = <String, FusedStatus>{};
    for (final device in devices) {
      if (device.retired) continue;

      // The latest reading per source, with the identity it belongs to.
      final perSourceRaw = <String, (Observation, DeviceIdentity)>{};
      for (final identity in device.identities) {
        final observation = latest[identity.key];
        if (observation == null) continue;
        final current = perSourceRaw[identity.sourceId];
        if (current == null ||
            observation.observedAt.isAfter(current.$1.observedAt)) {
          perSourceRaw[identity.sourceId] = (observation, identity);
        }
      }

      final perSource = <String, Observation>{};
      final counting = <ObservedState>[];
      for (final sourceId in perSourceRaw.keys.toList()..sort()) {
        final (observation, identity) = perSourceRaw[sourceId]!;
        final reason = _whyNotCounting(
          observation,
          identity,
          sourceHealth[sourceId],
          now,
          polling,
          incident,
        );
        if (reason == null) {
          perSource[sourceId] = observation;
          if (observation.state != ObservedState.unknown) {
            counting.add(observation.state);
          }
        } else {
          perSource[sourceId] = Observation(
            sourceId: observation.sourceId,
            nativeId: observation.nativeId,
            state: ObservedState.unknown,
            observedAt: observation.observedAt,
            detail: reason,
          );
        }
      }

      final state = combine(counting);
      final before = previous[device.id];
      result[device.id] = FusedStatus(
        deviceId: device.id,
        state: state,
        perSource: perSource,
        since: before != null && before.state == state ? before.since : now,
      );
    }
    return result;
  }

  /// The fused state for the readings that count (see the class table).
  static DeviceState combine(Iterable<ObservedState> counting) {
    var online = false;
    var offline = false;
    var degraded = false;
    for (final state in counting) {
      switch (state) {
        case ObservedState.online:
          online = true;
        case ObservedState.offline:
          offline = true;
        case ObservedState.degraded:
          degraded = true;
        case ObservedState.unknown:
          break;
      }
    }
    if (offline) {
      return online || degraded ? DeviceState.conflict : DeviceState.offline;
    }
    if (degraded) return DeviceState.degraded;
    if (online) return DeviceState.online;
    return DeviceState.unknown;
  }

  /// Why [observation] does not count, as a factual sentence, or `null`
  /// when it counts.
  static String? _whyNotCounting(
    Observation observation,
    DeviceIdentity identity,
    SourceHealth? health,
    DateTime now,
    PollingSettings polling,
    bool incident,
  ) {
    final reported = observation.state.name;
    final status = health?.status;
    if (status == null || !status.isUsable) {
      return 'Source ${_statusPhrase(status)}; last reading was $reported.';
    }
    final age = now.difference(observation.observedAt);
    if (age > polling.staleAfter(identity.kind, incident: incident)) {
      return 'Last reading ($reported) is ${_formatAge(age)} old.';
    }
    return null;
  }

  static String _statusPhrase(SourceStatus? status) => switch (status) {
    null => 'has no health record',
    SourceStatus.neverRun => 'has not been polled yet',
    SourceStatus.unreachable => 'is unreachable',
    SourceStatus.authFailed => 'rejected the credentials',
    SourceStatus.misconfigured => 'is misconfigured',
    SourceStatus.disabled => 'is turned off',
    SourceStatus.ok || SourceStatus.degraded => 'is usable',
  };

  static String _formatAge(Duration age) {
    if (age.inMinutes < 1) return 'under a minute';
    if (age.inMinutes < 120) return '${age.inMinutes} min';
    if (age.inHours < 48) return '${age.inHours} h';
    return '${age.inDays} days';
  }
}
