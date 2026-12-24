import 'dart:collection';

import 'package:adr_core/adr_core.dart';
import 'package:avsm_client/avsm_client.dart';

import 'internal.dart';

/// Native IDs the AV-System-Metrics adapter gives rooms and devices.
///
/// Names are URL-encoded the way AVSM encodes its attention item IDs, so a
/// `/` in a client or device name cannot make two IDs collide.
abstract final class AvsmIds {
  /// The ID of the room (AVSM client) called [clientName].
  static String room(String clientName) =>
      'room:${Uri.encodeComponent(clientName)}';

  /// The ID of device [deviceName] in the room called [clientName].
  static String device(String clientName, String deviceName) =>
      'device:${Uri.encodeComponent(clientName)}/'
      '${Uri.encodeComponent(deviceName)}';
}

/// Builds a [SourceSnapshot] from AV-System-Metrics live status.
///
/// Pure and deterministic: the same input always gives the same snapshot.
///
/// - Every client in [clients] becomes one identity (the room's control
///   system) with `roomHint` set to the client name. Its presence maps as
///   follows: `online` is online, `offline` is offline, and `no_heartbeats`
///   or anything else is unknown.
/// - Devices come from three places: the per-room detail in [roomDevices]
///   (when it was loaded), attention items that name a device, and
///   [knownDevices], the devices an earlier read named. A device listed in
///   [roomDevices] maps `Connected` to online and `Disconnected` to
///   offline. Otherwise an open `device_disconnected` item means offline
///   and its absence means online, while the room is reporting.
/// - A room that is not reporting cannot vouch for its devices: a device it
///   last reported as connected becomes unknown. A device it last reported
///   as disconnected stays offline, dated when the room was last seen
///   (`Presence.lastSeenAt`), until that reading is [staleAfter] old; then
///   it becomes unknown, so a silent room never keeps devices Offline
///   forever.
/// - Readings are dated [fetchedAt], or [readingsAt] when given (the
///   moment the adapter last heard from AVSM, while its stream is down).
/// - When [monitor] says AVSM stopped re-evaluating status (`starting` or
///   `reconnecting`) for at least [staleAfter], every reading is unknown.
///   Before that, readings are dated [MonitorInfo.since].
///
/// Details are short facts ("2 of 3 devices report Disconnected."), never
/// diagnoses. `power` is never read as connectivity.
SourceSnapshot avsmSnapshot({
  required String sourceId,
  required DateTime fetchedAt,
  required SourceHealth health,
  required Iterable<ClientStatus> clients,
  Iterable<AttentionItem> attention = const [],
  MonitorInfo? monitor,
  Map<String, List<DeviceStatus>> roomDevices = const {},
  Map<String, Set<String>> knownDevices = const {},
  bool clientNamesAreHostnames = false,
  Duration staleAfter = const Duration(minutes: 3),
  DateTime? readingsAt,
}) {
  final monitorLive = monitor == null || monitor.isLive;
  final monitorStale =
      !monitorLive && fetchedAt.difference(monitor.since) >= staleAfter;
  var observedAt = monitorLive || monitor.since.isAfter(fetchedAt)
      ? fetchedAt
      : monitor.since;
  if (readingsAt != null && readingsAt.isBefore(observedAt)) {
    observedAt = readingsAt;
  }
  final staleDetail = monitorStale
      ? 'AV-System-Metrics has not updated room status for '
            '${durationText(fetchedAt.difference(monitor.since))}.'
      : null;

  final attentionByClient = <String, List<AttentionItem>>{};
  for (final item in attention) {
    attentionByClient.putIfAbsent(item.clientName, () => []).add(item);
  }

  final identities = <DeviceIdentity>[];
  final observations = <Observation>[];
  final sorted = clients.toList()
    ..sort((a, b) => a.clientName.compareTo(b.clientName));
  for (final client in sorted) {
    final name = client.clientName;
    final items = attentionByClient[name] ?? const <AttentionItem>[];
    final roomId = AvsmIds.room(name);
    identities.add(
      DeviceIdentity(
        sourceId: sourceId,
        kind: SourceKind.avsm,
        nativeId: roomId,
        name: name,
        hostname: clientNamesAreHostnames ? name : null,
        deviceType: 'Control system',
        roomHint: name,
        nativeRoomId: name,
        extra: {
          'contract': '${client.contract}',
          'clientVersion': ?client.clientVersion,
        },
      ),
    );
    final presence = client.presence.state;
    final reporting = presence == 'online';
    // What a silent room last said about its devices dates from when it
    // was last seen, never from this read.
    final lastSeen = client.presence.lastSeenAt;
    final silentSince = reporting || lastSeen.isAfter(observedAt)
        ? observedAt
        : lastSeen;
    final silentStale =
        !reporting && fetchedAt.difference(silentSince) >= staleAfter;
    observations.add(
      Observation(
        sourceId: sourceId,
        nativeId: roomId,
        state: monitorStale
            ? ObservedState.unknown
            : switch (presence) {
                'online' => ObservedState.online,
                'offline' => ObservedState.offline,
                _ => ObservedState.unknown,
              },
        observedAt: observedAt,
        detail: staleDetail ?? _roomDetail(client, items),
      ),
    );

    // Devices, by name.
    final detail = roomDevices[name];
    final disconnected = <String>{};
    final repeated = <String, AttentionItem>{};
    for (final item in items) {
      final device = item.device;
      if (device == null) continue;
      if (item.kind == AttentionKind.deviceDisconnected) {
        disconnected.add(device);
      } else if (item.kind == AttentionKind.deviceRepeatedChanges) {
        repeated[device] = item;
      }
    }
    final byName = SplayTreeMap<String, DeviceStatus?>();
    if (detail != null) {
      for (final d in detail) {
        byName[d.name] = d;
      }
    } else {
      for (final d in knownDevices[name] ?? const <String>{}) {
        byName[d] = null;
      }
    }
    for (final d in [...disconnected, ...repeated.keys]) {
      byName.putIfAbsent(d, () => null);
    }

    for (final MapEntry(key: device, value: status) in byName.entries) {
      final deviceId = AvsmIds.device(name, device);
      identities.add(
        DeviceIdentity(
          sourceId: sourceId,
          kind: SourceKind.avsm,
          nativeId: deviceId,
          name: device,
          roomHint: name,
          nativeRoomId: name,
        ),
      );
      final ObservedState state;
      final String? note;
      var readingAt = observedAt;
      if (monitorStale) {
        state = ObservedState.unknown;
        note = staleDetail;
      } else {
        final connection = status == null
            ? (disconnected.contains(device) ? 'Disconnected' : 'Connected')
            : status.connection?.state;
        (state, note) = switch (connection) {
          'Disconnected' when reporting => (
            ObservedState.offline,
            'Reports Disconnected.',
          ),
          'Disconnected' when silentStale => (
            ObservedState.unknown,
            'The room has not reported for '
                '${durationText(fetchedAt.difference(silentSince))}; its '
                'last reading was Disconnected.',
          ),
          'Disconnected' => (
            ObservedState.offline,
            'Reported Disconnected before the room stopped reporting.',
          ),
          'Connected' when reporting => (ObservedState.online, null),
          'Connected' => (
            ObservedState.unknown,
            'The room is not reporting, so its last reading of Connected '
                'may be out of date.',
          ),
          null => (ObservedState.unknown, 'No connection state reported.'),
          _ => (ObservedState.unknown, 'Reports connection "$connection".'),
        };
        if (!reporting) readingAt = silentSince;
      }
      final flapping = repeated[device];
      observations.add(
        Observation(
          sourceId: sourceId,
          nativeId: deviceId,
          state: state,
          observedAt: readingAt,
          detail: _join([
            note,
            if (flapping != null && !monitorStale) _repeatedDetail(flapping),
          ]),
        ),
      );
    }
  }

  return SourceSnapshot(
    sourceId: sourceId,
    fetchedAt: fetchedAt,
    identities: identities,
    observations: observations,
    health: health,
  );
}

/// Adds the device names that [attention] mentions to [known], by client.
///
/// The adapter keeps this map so a device that was named once (say, while
/// disconnected) still gets an online reading after it reconnects, instead
/// of silently leaving the snapshot.
void rememberAvsmDevices(
  Map<String, Set<String>> known,
  Iterable<AttentionItem> attention, {
  Map<String, List<DeviceStatus>> roomDevices = const {},
}) {
  for (final item in attention) {
    final device = item.device;
    if (device != null) {
      known.putIfAbsent(item.clientName, () => {}).add(device);
    }
  }
  for (final MapEntry(key: client, value: devices) in roomDevices.entries) {
    known[client] = {for (final d in devices) d.name};
  }
}

String? _roomDetail(ClientStatus client, List<AttentionItem> items) {
  final parts = <String>[];
  final counts = client.devices;
  switch (client.presence.state) {
    case 'online':
      if (counts.disconnected > 0) {
        parts.add(
          '${counts.disconnected} of ${counts.total} '
          '${counts.total == 1 ? 'device reports' : 'devices report'} '
          'Disconnected.',
        );
      }
    case 'offline':
      parts.add(
        'Has not reported for more than '
        '${durationText(Duration(seconds: client.presence.offlineAfterSeconds))}.',
      );
    case 'no_heartbeats':
      parts.add('Has not sent a heartbeat yet.');
    default:
      parts.add('Reports presence "${client.presence.state}".');
  }
  for (final item in items) {
    if (item.kind == AttentionKind.roomRepeatedlyOffline) {
      final times = item.facts.returnedOnlineTimes;
      final window = item.facts.windowSeconds;
      if (times != null && window != null) {
        parts.add(
          'Returned online $times ${times == 1 ? 'time' : 'times'} in '
          '${durationText(Duration(seconds: window))}.',
        );
      } else {
        parts.add('Has gone offline repeatedly.');
      }
    }
  }
  return _join(parts);
}

String _repeatedDetail(AttentionItem item) {
  final changes = item.facts.changes;
  final window = item.facts.windowSeconds;
  if (changes == null || window == null) {
    return 'Changed connection state repeatedly.';
  }
  return 'Changed connection state $changes '
      '${changes == 1 ? 'time' : 'times'} in '
      '${durationText(Duration(seconds: window))}.';
}

String? _join(Iterable<String?> parts) {
  final kept = parts.whereType<String>().where((p) => p.isNotEmpty);
  return kept.isEmpty ? null : kept.join(' ');
}
