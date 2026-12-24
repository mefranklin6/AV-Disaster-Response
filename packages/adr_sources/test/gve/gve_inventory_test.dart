import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:test/test.dart';

final DateTime at = DateTime.utc(2026, 12, 23, 18, 20);

Map<String, Object?> room(Object id, String name) => {
  'RoomId': id,
  'RoomName': name,
  'LocationId': 17,
  'Status': 'Active',
};

Map<String, Object?> device(
  Object? id, {
  Object? roomId = 1,
  Object? controllerId = 10,
  String? name = 'Projector',
  String? type = 'Video_Projector',
  String? status = 'Active',
  Object? connection = 'Connected',
  bool live = true,
  Object? modelId,
}) => {
  'DeviceId': ?id,
  'RoomId': ?roomId,
  'ControllerId': ?controllerId,
  'ModelId': ?modelId,
  'DeviceName': ?name,
  'DeviceType': ?type,
  'Status': ?status,
  'ControllerPortType': 'Serial',
  'ControllerPortNumber': 1,
  if (live) 'LiveStatus': {'Connection': ?connection, 'Power': 'On'},
};

Map<String, Object?> controller(
  Object? id, {
  Object? roomId = 1,
  Object? online = true,
  String? status = 'Active',
  String ip = '10.20.31.15',
  String? model = 'IPCP Pro 250',
}) => {
  'ControllerId': ?id,
  'ControllerName': 'SCI-101-IPCP',
  'Status': ?status,
  'RoomId': ?roomId,
  'IsOnline': ?online,
  'NetworkSettings': {'IPAddress': ip, 'HostName': 'sci-101-ipcp'},
  'MacAddress': '00-05-a6-12-34-56',
  'ControllerType': 'ControlProcessor',
  'ModelName': ?model,
  'PartNumber': '60-0000-01',
  'FirmwareVersion': '3.11.0003-b001',
};

GveInventory build({
  List<Object?>? rooms,
  List<Object?> devices = const [],
  List<Object?> controllers = const [],
  GveOptions? options,
  Map<String, GveModelInfo> models = const {},
}) => GveInventory.build(
  sourceId: 'gve',
  rooms: rooms ?? [room(1, 'SCI 101'), room(2, 'ART 220')],
  devices: devices,
  controllers: controllers,
  options: options ?? GveOptions(username: 'svc'),
  observedAt: at,
  models: models,
);

Map<String, Observation> byId(GveInventory inv) => {
  for (final o in inv.observations) o.nativeId: o,
};

void main() {
  group('device connection', () {
    test('Connected, Disconnected and anything else', () {
      final inv = build(
        devices: [
          device(1, connection: 'Connected'),
          device(2, connection: 'Disconnected'),
          device(3, connection: 'connected'),
          device(4, connection: 'Degraded'),
          device(5, connection: null),
          device(6, live: false),
        ],
        controllers: [controller(10)],
      );
      final obs = byId(inv);
      expect(obs['device:1']!.state, ObservedState.online);
      expect(obs['device:2']!.state, ObservedState.offline);
      expect(obs['device:2']!.detail, 'GVE reports it disconnected.');
      expect(obs['device:3']!.state, ObservedState.online);
      expect(obs['device:4']!.state, ObservedState.unknown);
      expect(obs['device:4']!.detail, contains('"Degraded"'));
      expect(obs['device:5']!.state, ObservedState.unknown);
      expect(obs['device:6']!.state, ObservedState.unknown);
      for (final o in inv.observations) {
        expect(o.observedAt, at);
        expect(o.sourceId, 'gve');
      }
    });

    test('only Status "Active" devices are tracked', () {
      final inv = build(
        devices: [
          device(1),
          device(2, status: 'Inactive'),
          device(3, status: null),
          device(4, status: 'active '),
        ],
      );
      expect(inv.identities.map((i) => i.nativeId), ['device:1']);
      expect(inv.skippedRecords, 0);
    });

    test('identity fields', () {
      final inv = build(
        devices: [device(88213, modelId: 311)],
        models: {
          '311': const GveModelInfo(
            model: 'PJ-9000',
            manufacturer: 'ExampleVendor',
          ),
        },
      );
      final identity = inv.identities.single;
      expect(identity.key, 'gve/device:88213');
      expect(identity.kind, SourceKind.gve);
      expect(identity.name, 'Projector');
      expect(identity.deviceType, 'Video_Projector');
      expect(identity.roomHint, 'SCI 101');
      expect(identity.nativeRoomId, '1');
      expect(identity.model, 'PJ-9000');
      expect(identity.manufacturer, 'ExampleVendor');
      expect(identity.firmware, isNull);
      expect(identity.ip, isNull);
      expect(identity.extra['controllerPort'], 'Serial 1');
      expect(identity.extra['controllerId'], '10');
      expect(identity.extra['power'], 'On');
    });

    test('string and whole-number IDs are kept as strings', () {
      final inv = build(
        rooms: [room('a1b2', 'SCI 101')],
        devices: [
          device('  X-7 ', roomId: 'a1b2'),
          device(5.0),
        ],
      );
      final ids = inv.identities.map((i) => i.nativeId);
      expect(ids, ['device:X-7', 'device:5']);
      expect(inv.identities.first.roomHint, 'SCI 101');
    });

    test('a device with no DeviceId gets a stable composite ID', () {
      final inv = build(
        devices: [
          device(null, name: 'Projector 1'),
          device(null, name: 'Projector 1'),
          device(null, name: null, roomId: null),
        ],
      );
      expect(inv.identities.map((i) => i.nativeId), [
        'device:room1/controller10/Serial 1/Projector 1',
        'device:room1/controller10/Serial 1/Projector 1#2',
      ]);
      expect(inv.skippedRecords, 1);
    });

    test('a repeated DeviceId or ControllerId is one device, not two', () {
      final inv = build(
        devices: [
          device(7),
          device(7, connection: 'Disconnected'),
        ],
        controllers: [controller(10), controller(10, online: false)],
      );
      expect(inv.identities.map((i) => i.nativeId), [
        'controller:10',
        'device:7',
      ]);
      expect(inv.observations.map((o) => o.state), [
        ObservedState.online,
        ObservedState.online,
      ]);
      expect(inv.skippedRecords, 2);
      expect(inv.summary, contains('Skipped 2 records'));
    });

    test('a room GVE does not list leaves the room hint empty', () {
      final inv = build(devices: [device(1, roomId: 99)]);
      expect(inv.identities.single.roomHint, isNull);
      expect(inv.identities.single.nativeRoomId, '99');
    });
  });

  group('controllers', () {
    test('IsOnline true, false and missing', () {
      final inv = build(
        controllers: [
          controller(10),
          controller(11, online: false),
          controller(12, online: null),
          controller(13, online: 'yes'),
        ],
      );
      final obs = byId(inv);
      expect(obs['controller:10']!.state, ObservedState.online);
      expect(obs['controller:11']!.state, ObservedState.offline);
      expect(obs['controller:12']!.state, ObservedState.unknown);
      expect(obs['controller:13']!.state, ObservedState.unknown);
      expect(inv.offlineControllerCount, 1);
    });

    test('identity carries IP, MAC, model and firmware', () {
      final identity = build(controllers: [controller(5531)]).identities.single;
      expect(identity.nativeId, 'controller:5531');
      expect(identity.ip, '10.20.31.15');
      expect(identity.mac, '00:05:A6:12:34:56');
      expect(identity.hostname, 'sci-101-ipcp');
      expect(identity.model, 'IPCP Pro 250');
      expect(identity.firmware, '3.11.0003-b001');
      expect(identity.manufacturer, 'Extron');
      expect(identity.deviceType, 'ControlProcessor');
      expect(identity.roomHint, 'SCI 101');
      expect(identity.extra['partNumber'], '60-0000-01');
    });

    test('the part number stands in for a missing model name', () {
      final identity = build(controllers: [controller(1, model: null)])
          .identities
          .single;
      expect(identity.model, '60-0000-01');
    });

    test('inactive controllers are skipped; a missing Status counts as '
        'active', () {
      final inv = build(
        controllers: [
          controller(1, status: 'Inactive'),
          controller(2, status: null),
        ],
      );
      expect(inv.identities.map((i) => i.nativeId), ['controller:2']);
    });

    test('a controller with no ID gets a composite ID', () {
      final inv = build(controllers: [controller(null)]);
      expect(inv.identities.single.nativeId, 'controller:room1/SCI-101-IPCP');
    });
  });

  group('devices behind an offline controller', () {
    test('are unknown, whatever LiveStatus says', () {
      final inv = build(
        devices: [
          device(1, controllerId: 10, connection: 'Connected'),
          device(2, controllerId: 10, connection: 'Disconnected'),
          device(3, controllerId: 11, roomId: 2, connection: 'Disconnected'),
        ],
        controllers: [controller(10, online: false), controller(11, roomId: 2)],
      );
      final obs = byId(inv);
      for (final id in ['device:1', 'device:2']) {
        expect(obs[id]!.state, ObservedState.unknown);
        expect(
          obs[id]!.detail,
          'Not observable: its controller is offline in GVE.',
        );
      }
      expect(obs['device:3']!.state, ObservedState.offline);
      expect(obs['controller:10']!.state, ObservedState.offline);
      expect(inv.unobservableCount, 2);
    });

    test('with no ControllerId, the room decides when all its controllers '
        'are offline', () {
      final inv = build(
        devices: [
          device(1, controllerId: null, roomId: 1),
          device(2, controllerId: null, roomId: 2),
        ],
        controllers: [
          controller(10, roomId: 1, online: false),
          controller(11, roomId: 2, online: false),
          controller(12, roomId: 2, online: true),
        ],
      );
      final obs = byId(inv);
      expect(obs['device:1']!.state, ObservedState.unknown);
      expect(obs['device:2']!.state, ObservedState.online);
    });

    test('an unknown controller state does not hide the device', () {
      final inv = build(
        devices: [device(1, controllerId: 10, connection: 'Disconnected')],
        controllers: [controller(10, online: null)],
      );
      expect(byId(inv)['device:1']!.state, ObservedState.offline);
    });
  });

  group('options', () {
    test('includeControllers false still applies the offline rule', () {
      final inv = build(
        devices: [device(1)],
        controllers: [controller(10, online: false)],
        options: GveOptions(username: 'svc', includeControllers: false),
      );
      expect(inv.identities.map((i) => i.nativeId), ['device:1']);
      expect(inv.observations.single.state, ObservedState.unknown);
      expect(inv.controllerCount, 0);
    });

    test('deviceTypes filters devices, not controllers', () {
      final inv = build(
        devices: [
          device(1, type: 'Video_Projector'),
          device(2, type: 'Switcher'),
          device(3, type: null),
        ],
        controllers: [controller(10)],
        options: GveOptions(username: 'svc', deviceTypes: ['video_projector']),
      );
      expect(inv.identities.map((i) => i.nativeId), [
        'controller:10',
        'device:1',
      ]);
    });

    test('ignoreRooms compares normalized names', () {
      final inv = build(
        devices: [device(1, roomId: 1), device(2, roomId: 2)],
        controllers: [controller(10, roomId: 1)],
        options: GveOptions(username: 'svc', ignoreRooms: ['sci-101']),
      );
      expect(inv.identities.map((i) => i.nativeId), ['device:2']);
    });
  });

  group('malformed data', () {
    test('records that are not objects are skipped and counted', () {
      final inv = build(
        rooms: [
          room(1, 'SCI 101'),
          'junk',
          {'RoomName': 'no id'},
        ],
        devices: [device(1), 42, null],
        controllers: [controller(10), []],
      );
      expect(inv.identities, hasLength(2));
      expect(inv.skippedRecords, 5);
      expect(inv.summary, contains('Skipped 5 records'));
    });

    test('vendor text is trimmed, cleaned and capped', () {
      final inv = build(
        devices: [device(1, name: '  Proj\u0000ector\n  ${'x' * 500}')],
      );
      final name = inv.identities.single.name!;
      expect(name, startsWith('Proj ector'));
      expect(name.length, lessThanOrEqualTo(200));
      expect(name.contains('\n'), isFalse);
    });
  });

  group('summary', () {
    test('states counts as facts', () {
      final inv = build(
        devices: [device(1), device(2)],
        controllers: [controller(10, online: false)],
      );
      expect(
        inv.summary,
        'Read 2 devices and 1 controller in 2 rooms. 1 controller is '
        'offline. 2 devices cannot be observed because their controllers are '
        'offline.',
      );
    });

    test('one unobservable device is described in the singular', () {
      final inv = build(
        devices: [device(1)],
        controllers: [controller(10, online: false)],
      );
      expect(
        inv.summary,
        endsWith(
          '1 device cannot be observed because its controller is '
          'offline.',
        ),
      );
    });

    test('without controllers', () {
      final inv = build(
        devices: [device(1)],
        options: GveOptions(username: 'svc', includeControllers: false),
      );
      expect(inv.summary, 'Read 1 device in 2 rooms.');
    });
  });
}
