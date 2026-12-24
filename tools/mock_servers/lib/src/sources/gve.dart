import 'dart:convert';
import 'dart:math' as math;

import 'package:shelf/shelf.dart';

import '../campus/fake_campus.dart';
import '../campus/models.dart';
import '../campus/naming.dart';
import '../server/mock_source.dart';
import '../sim/scenario.dart';
import '../sim/simulation.dart';

/// Fake Extron GVE (Global Viewer Enterprise) API.
///
/// It follows `docs/dev/vendor-apis/gve.md`. Paths are relative to
/// [mountPrefix]:
///
/// - `POST /GVE/api/auth` with a form body (or JSON) holding `UserName` and
///   `Password`. On the [fakeCredentials] it answers 200 and sets a session
///   cookie named [sessionCookieName], plus a harmless second cookie whose
///   `Expires` attribute contains a comma; otherwise 401. This is the only
///   non-GET request the adapter may send.
/// - `GET /GVE/api/rooms`: rooms GVE knows, named as GVE spells them.
/// - `GET /GVE/api/devices`: every device GVE knows except control
///   processors, plus one retired device with `Status: "Inactive"`
///   ([retiredDeviceId]) that adapters must skip.
/// - `GET /GVE/api/controllers`: the rooms' control processors.
/// - `GET /GVE/api/locations`: the campus and its buildings.
/// - `GET /GVE/api/devices/model/{ModelId}` and
///   `GET /GVE/api/devices/manufacturer/{ManufacturerId}`: lookups.
///
/// Every GET needs a live session. Without one the mock answers 401, or,
/// with [loginRedirect], redirects to an HTML login page as a web front end
/// might. Sessions end after [sessionIdleTimeout] of simulated time without
/// a request.
///
/// GVE polls devices through their room's controller. While a controller is
/// offline the mock keeps reporting each of its devices as it was when the
/// controller went offline, which is the stale reading the doc warns about.
///
/// IDs are integers derived from the campus order, so the same seed gives
/// the same IDs.
final class GveMockSource implements MockSource {
  /// Creates the GVE mock.
  const GveMockSource({
    this.sessionIdleTimeout = const Duration(minutes: 30),
    this.loginRedirect = false,
  });

  /// How long a session lasts without a request, in simulated time; null
  /// keeps sessions forever.
  final Duration? sessionIdleTimeout;

  /// Whether a request without a valid session is redirected to an HTML
  /// login page instead of answered with 401.
  final bool loginRedirect;

  /// The session cookie's name. It is made up on purpose: the real name is
  /// unknown, so adapters must not depend on it.
  static const String sessionCookieName = 'MockGveTicket';

  /// `DeviceId` of the retired device every device list includes.
  static const int retiredDeviceId = 70001;

  @override
  String get name => 'GVE';

  @override
  CampusSource get source => CampusSource.gve;

  @override
  String get mountPrefix => '/gve';

  @override
  Map<String, String> get fakeCredentials => const {
    'username': 'mock-gve-user',
    'password': 'mock-gve-password',
  };

  @override
  Handler build(Simulation sim) => _GveMock(sim, this).handle;
}

/// GVE's `DeviceType` for a campus device role.
String gveDeviceType(DeviceRole role) => switch (role) {
  DeviceRole.controlProcessor => 'Control_Processor',
  DeviceRole.projector => 'Video_Projector',
  DeviceRole.display => 'Display',
  DeviceRole.switcher => 'Switcher',
  DeviceRole.dsp => 'Audio_DSP',
  DeviceRole.touchPanel => 'Touch_Panel',
};

final class _GveMock {
  _GveMock(this.sim, this.config) : _random = math.Random(sim.campus.seed) {
    final campus = sim.campus;
    final buildingIndex = {
      for (final (i, b) in campus.buildings.indexed) b.code: i,
    };
    for (final (i, room) in campus.rooms.indexed) {
      if (!room.names.containsKey(CampusSource.gve)) continue;
      _rooms.add(room);
      _roomIds[room.id] = 1000 + i;
      _locationIds[room.id] = 10 + buildingIndex[room.building.code]!;
    }
    final models = <(String, String)>{};
    for (final (i, device) in campus.devices.indexed) {
      if (!device.knownTo(CampusSource.gve)) continue;
      if (device.role == DeviceRole.controlProcessor) {
        _controllers.add(device);
        _controllerIds[device.id] = 5000 + i;
        _roomController[device.room.id] ??= device;
      } else {
        _devices.add(device);
        _deviceIds[device.id] = 80000 + i;
        models.add((device.manufacturer, device.model));
      }
      _campusIndex[device.id] = i;
    }
    final sortedModels = models.toList()
      ..sort((a, b) => '${a.$1}/${a.$2}'.compareTo('${b.$1}/${b.$2}'));
    final manufacturers = {for (final m in sortedModels) m.$1}.toList()..sort();
    for (final (i, m) in manufacturers.indexed) {
      _manufacturerIds[m] = 10 + i;
    }
    for (final (i, m) in sortedModels.indexed) {
      _modelIds[m] = 300 + i;
    }
  }

  final Simulation sim;
  final GveMockSource config;
  final math.Random _random;

  final List<Room> _rooms = [];
  final Map<String, int> _roomIds = {};
  final Map<String, int> _locationIds = {};
  final List<Device> _controllers = [];
  final List<Device> _devices = [];
  final Map<String, int> _controllerIds = {};
  final Map<String, int> _deviceIds = {};
  final Map<String, Device> _roomController = {};
  final Map<String, int> _campusIndex = {};
  final Map<(String, String), int> _modelIds = {};
  final Map<String, int> _manufacturerIds = {};

  /// Session token -> simulated time of its last use.
  final Map<String, DateTime> _sessions = {};

  static final RegExp _modelPath = RegExp(r'^/gve/api/devices/model/(\d+)$');
  static final RegExp _manufacturerPath = RegExp(
    r'^/gve/api/devices/manufacturer/(\d+)$',
  );

  Future<Response> handle(Request request) async {
    // GVE runs on IIS, where paths are case-insensitive.
    final path = '/${request.url.path}'.toLowerCase();
    if (path == '/gve/api/auth') {
      if (request.method != 'POST') return _json(405, _message('Use POST.'));
      return _signIn(request);
    }
    if (path == '/gve/login') return _loginPage();
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _json(
        405,
        _message(
          'The requested resource does not support '
          'http method \'${request.method}\'.',
        ),
      );
    }
    if (!_authenticated(request)) return _unauthenticated(request);
    switch (path) {
      case '/gve/api/rooms':
        return _json(200, {'Rooms': _roomsJson()});
      case '/gve/api/devices':
        return _json(200, {'Devices': _devicesJson()});
      case '/gve/api/controllers':
        return _json(200, {'Controllers': _controllersJson()});
      case '/gve/api/locations':
        return _json(200, {'Locations': _locationsJson()});
    }
    if (_modelPath.firstMatch(path) case final m?) {
      final id = int.parse(m[1]!);
      for (final MapEntry(key: (maker, model), value: modelId)
          in _modelIds.entries) {
        if (modelId == id) {
          return _json(200, {
            'Model': {
              'ModelId': modelId,
              'ModelName': model,
              'ManufacturerId': _manufacturerIds[maker],
            },
          });
        }
      }
      return _json(404, _message('Model not found.'));
    }
    if (_manufacturerPath.firstMatch(path) case final m?) {
      final id = int.parse(m[1]!);
      for (final MapEntry(key: maker, value: makerId)
          in _manufacturerIds.entries) {
        if (makerId == id) {
          return _json(200, {
            'Manufacturer': {
              'ManufacturerId': makerId,
              'ManufacturerName': maker,
            },
          });
        }
      }
      return _json(404, _message('Manufacturer not found.'));
    }
    return _json(
      404,
      _message(
        'No HTTP resource was found that matches the '
        'request URI.',
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Session
  // ---------------------------------------------------------------------

  Future<Response> _signIn(Request request) async {
    final body = await request.readAsString();
    final Map<String, Object?> fields;
    final type = request.headers['content-type'] ?? '';
    try {
      fields = type.contains('json')
          ? (jsonDecode(body) as Map).cast<String, Object?>()
          : Uri.splitQueryString(body);
    } on Object {
      return _json(400, _message('The request is invalid.'));
    }
    final credentials = config.fakeCredentials;
    if (fields['UserName'] != credentials['username'] ||
        fields['Password'] != credentials['password']) {
      return _json(401, _message('Invalid user name or password.'));
    }
    final token = _newToken();
    _sessions[token] = sim.now;
    return Response(
      200,
      body: jsonEncode({'Success': true}),
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'set-cookie': [
          '${GveMockSource.sessionCookieName}=$token; Path=/; HttpOnly; '
              'SameSite=Strict',
          'MockGveLocale=en-US; Path=/; Expires=Wed, 01 Jan 2031 00:00:00 GMT',
        ],
      },
    );
  }

  String _newToken() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  bool _authenticated(Request request) {
    final token = _cookies(request)[GveMockSource.sessionCookieName];
    if (token == null) return false;
    final lastUsed = _sessions[token];
    if (lastUsed == null) return false;
    final now = sim.now;
    final idle = config.sessionIdleTimeout;
    if (idle != null && now.difference(lastUsed) > idle) {
      _sessions.remove(token);
      return false;
    }
    _sessions[token] = now;
    return true;
  }

  static Map<String, String> _cookies(Request request) {
    final header = request.headers['cookie'];
    if (header == null) return const {};
    return {
      for (final part in header.split(';'))
        if (part.contains('='))
          part.substring(0, part.indexOf('=')).trim(): part
              .substring(part.indexOf('=') + 1)
              .trim(),
    };
  }

  Response _unauthenticated(Request request) {
    if (!config.loginRedirect) {
      return _json(
        401,
        _message('Authorization has been denied for this request.'),
      );
    }
    final returnUrl = Uri.encodeQueryComponent('/${request.url.path}');
    return Response.found(
      '${request.handlerPath}GVE/Login?ReturnUrl=$returnUrl',
    );
  }

  Response _loginPage() => Response.ok(
    '<!DOCTYPE html>\n<html><head><title>GlobalViewer Enterprise - Sign In'
    '</title></head><body><form method="post"><input name="UserName">'
    '<input name="Password" type="password"></form></body></html>\n',
    headers: {'content-type': 'text/html; charset=utf-8'},
  );

  // ---------------------------------------------------------------------
  // Lists
  // ---------------------------------------------------------------------

  List<Map<String, Object?>> _roomsJson() => [
    for (final room in _rooms)
      {
        'RoomId': _roomIds[room.id],
        'RoomName': room.names[CampusSource.gve],
        'LocationId': _locationIds[room.id],
        'Category': switch (room.kind) {
          RoomKind.classroom => 'Classroom',
          RoomKind.lectureHall => 'Lecture Hall',
          RoomKind.lab => 'Lab',
          RoomKind.conference => 'Conference Room',
        },
        'Status': 'Active',
      },
  ];

  List<Map<String, Object?>> _locationsJson() => [
    {
      'LocationId': 1,
      'LocationName': FakeCampus.campusName,
      'ParentLocationId': null,
      'Status': 'Active',
    },
    for (final (i, b) in sim.campus.buildings.indexed)
      {
        'LocationId': 10 + i,
        'LocationName': b.name,
        'ParentLocationId': 1,
        'Status': 'Active',
      },
  ];

  List<Map<String, Object?>> _devicesJson() {
    final now = sim.snapshot();
    final earlier = <DateTime, SimSnapshot>{};
    DeviceState reported(Device device) {
      final controller = _roomController[device.room.id];
      if (controller != null) {
        final status = now.device(controller.id);
        if (!status.isOnline) {
          // GVE cannot poll a device through an offline controller, so it
          // keeps the reading from just before the controller went offline.
          final wentOffline = status.since ?? sim.scenarioStartedAt;
          final before = wentOffline.subtract(const Duration(microseconds: 1));
          final snap = earlier[before] ??= sim.snapshot(before);
          return snap.device(device.id).state;
        }
      }
      return now.device(device.id).state;
    }

    final firstRoom = _rooms.isEmpty ? null : _rooms.first;
    return [
      for (final device in _devices) _deviceJson(device, reported(device)),
      if (firstRoom != null)
        {
          'DeviceId': GveMockSource.retiredDeviceId,
          'RoomId': _roomIds[firstRoom.id],
          'ControllerId': _controllerIds[_roomController[firstRoom.id]?.id],
          'ModelId': null,
          'DeviceName': 'Projector (retired)',
          'DeviceType': gveDeviceType(DeviceRole.projector),
          'Status': 'Inactive',
          'ControllerPortType': 'Serial',
          'ControllerPortNumber': 4,
          'LiveStatus': {'Connection': 'Disconnected', 'Power': 'Unknown'},
        },
    ];
  }

  Map<String, Object?> _deviceJson(Device device, DeviceState state) {
    final connected = state == DeviceState.online;
    final seed = _campusIndex[device.id]!;
    final isProjector = device.role == DeviceRole.projector;
    final serial =
        (isProjector || device.role == DeviceRole.display) && seed.isEven;
    return {
      'DeviceId': _deviceIds[device.id],
      'RoomId': _roomIds[device.room.id],
      'ControllerId': _controllerIds[_roomController[device.room.id]?.id],
      'ModelId': _modelIds[(device.manufacturer, device.model)],
      'DeviceName': device.labels[CampusSource.gve] ?? roleLabel(device.role),
      'DeviceType': gveDeviceType(device.role),
      'Status': 'Active',
      'ControllerPortType': serial ? 'Serial' : 'Ethernet',
      'ControllerPortNumber': device.index,
      'LiveStatus': {
        'Connection': connected ? 'Connected' : 'Disconnected',
        'Power': connected ? 'On' : 'Unknown',
        'DeviceStatus': 'Normal',
        if (isProjector) ...{
          'LampHours': 200 + (seed * 137) % 3000,
          'MaxLampHours': 20000,
          'OperationHours': 900 + (seed * 211) % 9000,
          'FilterHours': 50 + (seed * 53) % 900,
          'MaxFilterHours': 5000,
        },
      },
    };
  }

  List<Map<String, Object?>> _controllersJson() {
    final now = sim.snapshot();
    return [
      for (final cp in _controllers)
        {
          'ControllerId': _controllerIds[cp.id],
          'ControllerName': cp.hostname,
          'Status': 'Active',
          'RoomId': _roomIds[cp.room.id],
          'IsOnline': now.device(cp.id).isOnline,
          'NetworkSettings': {
            'IPAddress': cp.ip,
            'HostName': cp.hostname.toLowerCase(),
            'GatewayIPAddress': '${cp.building.subnetPrefix}.1',
            'SubnetMask': '255.255.255.0',
            'IsDhcpEnabled': false,
          },
          'MacAddress': cp.mac.replaceAll(':', '-'),
          'ControllerType': 'ControlProcessor',
          'ModelName': cp.model,
          'PartNumber': '60-${1000 + (_campusIndex[cp.id]! * 7) % 900}-01',
          'FirmwareVersion': cp.firmware,
        },
    ];
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  static Map<String, Object?> _message(String text) => {'Message': text};

  static Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}
