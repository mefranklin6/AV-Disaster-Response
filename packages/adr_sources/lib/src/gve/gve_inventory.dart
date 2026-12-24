import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

import 'gve_options.dart';

/// A device model and its manufacturer, from GVE's optional lookups.
@immutable
final class GveModelInfo {
  /// Creates model information.
  const GveModelInfo({this.model, this.manufacturer});

  /// Model name, such as `PJ-9000`.
  final String? model;

  /// Manufacturer name.
  final String? manufacturer;

  @override
  bool operator ==(Object other) =>
      other is GveModelInfo &&
      other.model == model &&
      other.manufacturer == manufacturer;

  @override
  int get hashCode => Object.hash(model, manufacturer);

  @override
  String toString() => 'GveModelInfo($manufacturer $model)';
}

/// GVE's rooms, devices and controllers turned into identities and
/// observations. Pure: it does no I/O.
///
/// It follows `docs/dev/vendor-apis/gve.md`:
/// 1. Devices whose `Status` is not `"Active"` are not tracked.
/// 2. Device `LiveStatus.Connection` `"Connected"` is online,
///    `"Disconnected"` is offline, and anything else, or no live status, is
///    unknown.
/// 3. Controller `IsOnline` true is online, false is offline, and missing
///    is unknown. Controllers with a `Status` other than `"Active"` are
///    skipped; a missing `Status` counts as active, since the field is only
///    observed.
/// 4. A device whose controller is offline is **unknown**, whatever its
///    `LiveStatus` says. GVE reaches devices through their controller, so
///    while the controller is offline GVE cannot read them and may keep
///    showing a stale `Connected`. The controller carries the Offline state;
///    reporting its devices as Offline too would guess at their state, and
///    reporting them Online would trust a stale reading. A device with no
///    `ControllerId` is treated the same way when every controller in its
///    room is offline.
///
/// Native IDs are `device:<DeviceId>` and `controller:<ControllerId>`.
/// When an ID is missing (the fields are observed, not confirmed) a
/// composite of room, controller, port and name is used instead; two
/// records with the same composite get `#2`, `#3` and so on, in list order.
/// A record that repeats an earlier record's `DeviceId` or `ControllerId`
/// is skipped and counted in [skippedRecords].
@immutable
final class GveInventory {
  const GveInventory._({
    required this.identities,
    required this.observations,
    required this.roomCount,
    required this.deviceCount,
    required this.controllerCount,
    required this.offlineControllerCount,
    required this.unobservableCount,
    required this.skippedRecords,
  });

  /// Builds the inventory from the three lists GVE returned.
  ///
  /// [rooms], [devices] and [controllers] are the arrays under `Rooms`,
  /// `Devices` and `Controllers`. Records that are not objects or lack
  /// every usable ID are skipped and counted in [skippedRecords]. [models]
  /// maps a `ModelId` to its looked-up names.
  factory GveInventory.build({
    required String sourceId,
    required List<Object?> rooms,
    required List<Object?> devices,
    required List<Object?> controllers,
    required GveOptions options,
    required DateTime observedAt,
    Map<String, GveModelInfo> models = const {},
  }) {
    var skipped = 0;
    final identities = <DeviceIdentity>[];
    final observations = <Observation>[];
    final usedIds = <String>{};

    String unique(String id) {
      if (usedIds.add(id)) return id;
      for (var n = 2; ; n++) {
        final candidate = '$id#$n';
        if (usedIds.add(candidate)) return candidate;
      }
    }

    void observe(String nativeId, ObservedState state, String? detail) =>
        observations.add(
          Observation(
            sourceId: sourceId,
            nativeId: nativeId,
            state: state,
            observedAt: observedAt,
            detail: detail,
          ),
        );

    // Rooms: ID -> name.
    final roomNames = <String, String?>{};
    for (final record in rooms) {
      if (record is! Map) {
        skipped++;
        continue;
      }
      final id = _id(record['RoomId']);
      if (id == null) {
        skipped++;
        continue;
      }
      roomNames[id] = _text(record['RoomName']);
    }

    // Controllers. Every active controller counts for the offline rule,
    // even when controllers are not reported or their room is ignored.
    final controllerOnline = <String, bool?>{};
    final seenControllerIds = <String>{};
    final controllersByRoom = <String, List<bool?>>{};
    var controllerCount = 0;
    var offlineControllers = 0;
    for (final record in controllers) {
      if (record is! Map) {
        skipped++;
        continue;
      }
      final status = _text(record['Status']);
      if (status != null && status != 'Active') continue;
      final id = _id(record['ControllerId']);
      final roomId = _id(record['RoomId']);
      final network = record['NetworkSettings'];
      final ip = network is Map ? _text(network['IPAddress']) : null;
      final hostname = network is Map ? _text(network['HostName']) : null;
      final name = _text(record['ControllerName']);
      final online = switch (record['IsOnline']) {
        final bool b => b,
        _ => null,
      };
      final nativeId = id != null
          ? 'controller:$id'
          : roomId != null && (name ?? ip) != null
          ? 'controller:room$roomId/${name ?? ip}'
          : null;
      if (nativeId == null) {
        skipped++;
        continue;
      }
      if (id != null) {
        // A second record with the same ControllerId is the same controller:
        // reporting it twice would invent a device.
        if (!seenControllerIds.add(id)) {
          skipped++;
          continue;
        }
        controllerOnline[id] = online;
      }
      if (roomId != null) {
        (controllersByRoom[roomId] ??= []).add(online);
      }

      final roomName = roomId == null ? null : roomNames[roomId];
      if (!options.includeControllers || options.ignoresRoom(roomName)) {
        continue;
      }
      controllerCount++;
      final key = unique(nativeId);
      final model = _text(record['ModelName']);
      final partNumber = _text(record['PartNumber']);
      final controllerType = _text(record['ControllerType']);
      identities.add(
        DeviceIdentity(
          sourceId: sourceId,
          kind: SourceKind.gve,
          nativeId: key,
          name: name,
          ip: Ipv4.normalize(ip) ?? ip,
          mac: _mac(record['MacAddress']),
          hostname: hostname,
          // GVE manages Extron control processors only.
          manufacturer: 'Extron',
          model: model ?? partNumber,
          firmware: _text(record['FirmwareVersion']),
          deviceType: controllerType ?? 'Controller',
          roomHint: roomName,
          nativeRoomId: roomId,
          extra: {'partNumber': ?partNumber, 'gveRole': 'controller'},
        ),
      );
      switch (online) {
        case true:
          observe(key, ObservedState.online, null);
        case false:
          offlineControllers++;
          observe(key, ObservedState.offline, 'GVE reports it offline.');
        case null:
          observe(
            key,
            ObservedState.unknown,
            'GVE did not report whether it is online.',
          );
      }
    }

    // Devices.
    var deviceCount = 0;
    var unobservable = 0;
    final seenDeviceIds = <String>{};
    for (final record in devices) {
      if (record is! Map) {
        skipped++;
        continue;
      }
      if (_text(record['Status']) != 'Active') continue;
      final deviceType = _text(record['DeviceType']);
      if (!options.includesDeviceType(deviceType)) continue;
      final roomId = _id(record['RoomId']);
      final roomName = roomId == null ? null : roomNames[roomId];
      if (options.ignoresRoom(roomName)) continue;

      final id = _id(record['DeviceId']);
      final controllerId = _id(record['ControllerId']);
      final name = _text(record['DeviceName']);
      final portType = _text(record['ControllerPortType']);
      final portNumber = _text(record['ControllerPortNumber']);
      final port = [?portType, ?portNumber].join(' ');
      final String nativeId;
      if (id != null) {
        // A repeated DeviceId is the same device, not a second one.
        if (!seenDeviceIds.add(id)) {
          skipped++;
          continue;
        }
        nativeId = 'device:$id';
      } else if (roomId != null || name != null) {
        nativeId = [
          'device:room${roomId ?? '-'}',
          'controller${controllerId ?? '-'}',
          if (port.isNotEmpty) port,
          ?name,
        ].join('/');
      } else {
        skipped++;
        continue;
      }
      deviceCount++;
      final key = unique(nativeId);
      final modelId = _id(record['ModelId']);
      final info = modelId == null ? null : models[modelId];
      final live = record['LiveStatus'];
      final liveMap = live is Map ? live : const {};
      identities.add(
        DeviceIdentity(
          sourceId: sourceId,
          kind: SourceKind.gve,
          nativeId: key,
          name: name,
          manufacturer: info?.manufacturer,
          model: info?.model,
          deviceType: deviceType,
          roomHint: roomName,
          nativeRoomId: roomId,
          extra: {
            'gveRole': 'device',
            'controllerId': ?controllerId,
            if (port.isNotEmpty) 'controllerPort': port,
            'power': ?_text(liveMap['Power']),
            'deviceStatus': ?_text(liveMap['DeviceStatus']),
            'lampHours': ?_text(liveMap['LampHours']),
            'maxLampHours': ?_text(liveMap['MaxLampHours']),
            'filterHours': ?_text(liveMap['FilterHours']),
            'maxFilterHours': ?_text(liveMap['MaxFilterHours']),
            'operationHours': ?_text(liveMap['OperationHours']),
          },
        ),
      );

      final bool controllerOffline;
      if (controllerId != null && controllerOnline.containsKey(controllerId)) {
        controllerOffline = controllerOnline[controllerId] == false;
      } else {
        final inRoom = roomId == null ? null : controllersByRoom[roomId];
        controllerOffline =
            inRoom != null &&
            inRoom.isNotEmpty &&
            inRoom.every((online) => online == false);
      }
      if (controllerOffline) {
        unobservable++;
        observe(
          key,
          ObservedState.unknown,
          'Not observable: its controller is offline in GVE.',
        );
        continue;
      }
      final connection = live is Map ? _text(live['Connection']) : null;
      switch (connection?.toLowerCase()) {
        case 'connected':
          observe(key, ObservedState.online, null);
        case 'disconnected':
          observe(key, ObservedState.offline, 'GVE reports it disconnected.');
        case null:
          observe(
            key,
            ObservedState.unknown,
            'GVE did not report a connection state.',
          );
        default:
          observe(
            key,
            ObservedState.unknown,
            'GVE reports connection state "${_short(connection!)}".',
          );
      }
    }

    return GveInventory._(
      identities: List.unmodifiable(identities),
      observations: List.unmodifiable(observations),
      roomCount: roomNames.length,
      deviceCount: deviceCount,
      controllerCount: controllerCount,
      offlineControllerCount: offlineControllers,
      unobservableCount: unobservable,
      skippedRecords: skipped,
    );
  }

  /// Every reported device and controller.
  final List<DeviceIdentity> identities;

  /// One observation per identity.
  final List<Observation> observations;

  /// Rooms GVE listed.
  final int roomCount;

  /// Devices reported (active, after filters).
  final int deviceCount;

  /// Controllers reported (after filters); 0 when controllers are not
  /// reported.
  final int controllerCount;

  /// Reported controllers that GVE says are offline.
  final int offlineControllerCount;

  /// Devices reported as unknown because their controller is offline.
  final int unobservableCount;

  /// Records skipped because they were not objects, had no usable ID, or
  /// repeated the ID of an earlier record.
  final int skippedRecords;

  /// A factual one-paragraph summary for the source health message.
  String get summary {
    final parts = <String>[
      controllerCount > 0
          ? 'Read ${_count(deviceCount, 'device')} and '
                '${_count(controllerCount, 'controller')} in '
                '${_count(roomCount, 'room')}.'
          : 'Read ${_count(deviceCount, 'device')} in '
                '${_count(roomCount, 'room')}.',
      if (offlineControllerCount > 0)
        '${_count(offlineControllerCount, 'controller')} '
            '${offlineControllerCount == 1 ? 'is' : 'are'} offline.',
      if (unobservableCount > 0)
        unobservableCount == 1
            ? '1 device cannot be observed because its controller is offline.'
            : '$unobservableCount devices cannot be observed because their '
                  'controllers are offline.',
      if (skippedRecords > 0)
        'Skipped ${_count(skippedRecords, 'record')} in an unexpected '
            'format.',
    ];
    return parts.join(' ');
  }

  @override
  String toString() =>
      'GveInventory($deviceCount devices, $controllerCount controllers, '
      '$roomCount rooms)';
}

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// A GVE ID as a string: integers and non-empty strings are accepted.
String? _id(Object? value) => switch (value) {
  final int i => '$i',
  final double d when d == d.roundToDouble() && d.isFinite => '${d.toInt()}',
  final String s when s.trim().isNotEmpty => _short(s.trim()),
  _ => null,
};

/// Vendor text: strings trimmed, numbers and booleans as text, control
/// characters removed and long values cut.
String? _text(Object? value) {
  final raw = switch (value) {
    final String s => s,
    final num n => '$n',
    final bool b => '$b',
    _ => null,
  };
  if (raw == null) return null;
  final cleaned = _short(
    raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').trim(),
  );
  return cleaned.isEmpty ? null : cleaned;
}

String? _mac(Object? value) {
  final text = _text(value);
  return MacAddress.normalize(text) ?? text;
}

String _short(String text) =>
    text.length <= 200 ? text : '${text.substring(0, 199)}…';
