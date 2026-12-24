import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../campus/fake_campus.dart';
import '../campus/models.dart';
import '../server/mock_source.dart';
import '../sim/simulation.dart';

/// Fake NetDisco API, built from `docs/dev/vendor-apis/netdisco.md`.
///
/// Paths are relative to [mountPrefix]:
///
/// | Request | Answer |
/// | --- | --- |
/// | `POST /login` (HTTP Basic) | `{"api_key": ..., "permanent": false}` for the [fakeCredentials] username and password; the same key while it is valid (its timer resets); `401 {"error": "authentication failed"}` otherwise. With [NetdiscoMockState.loginUserHasPermanentKey], the user's permanent key and `"permanent": true`. |
/// | `GET /logout` | Destroys the key sent in `Authorization`, then `302` to `/`. |
/// | `GET /api/v1/search/device` | Network devices (switches) by `q`, `ip` (CIDR), `name`, `dns`, `location`, `model`, `vendor`, `os_ver`; paged by `limit` and `offset`. |
/// | `GET /api/v1/search/node` | By IP or hostname: `{"macs": [...]}`; by MAC: `{"ips", "sightings", "ports", "wireless", "netbios"}`; no match: `[]`. Inactive rows only with `archived=true`. |
/// | `GET /api/v1/object/device/{ip}` (`/ports`, `/port/{port}`, `/nodes`) | Device, port and node objects. |
/// | `GET /api/v1/object/vlan/{vlan}/nodes` | Every MAC seen in the VLAN, with `ips` when `include=ips`. |
///
/// API requests need a valid key in `Authorization` (bare, `Apikey <key>`
/// or `Bearer <key>`), and `Accept: application/json` (without it the mock
/// answers HTML, as NetDisco did before 2.102000). Tenant routes work under
/// `/t/campus/`. Other methods on API paths answer 405 and are counted in
/// [NetdiscoMockState.writeAttempts].
///
/// The network: one access switch per building (`<code>-idf1-sw1` at
/// `<subnet>.2`) with each NetDisco-known device on its own edge port, one
/// VLAN per building (200 plus the subnet's third octet), and a core switch
/// (`core-sw1`, `10.40.0.2`) that learns every MAC on its downlink to the
/// building, as a real uplink does. NetDisco polls switches on the hour: a
/// node is `active` when its device was online at the last poll, and
/// `time_last` is the last poll at which it was online. Timestamps are local
/// time with no zone, as NetDisco prints them.
///
/// Tests reach the per-server state, including the knobs for older
/// NetDisco versions, with [NetdiscoMockSource.stateOf].
final class NetdiscoMockSource implements MockSource {
  /// Creates the NetDisco mock.
  const NetdiscoMockSource();

  static final Expando<NetdiscoMockState> _states = Expando('netdisco-mock');

  /// The state of the NetDisco mock serving [sim], or null when none was
  /// built for it.
  static NetdiscoMockState? stateOf(Simulation sim) => _states[sim];

  /// The tenant name the mock accepts under `/t/<tenant>/`.
  static const String tenant = 'campus';

  /// The user that owns the permanent key in [fakeCredentials]
  /// (`apiKey`), as if the NetDisco admin issued it.
  static const String permanentKeyUser = 'mock-netdisco-readonly';

  /// How long a session key from `POST /login` lasts (NetDisco's default
  /// `api_token_lifetime`).
  static const Duration sessionKeyLifetime = Duration(hours: 1);

  @override
  String get name => 'NetDisco';

  @override
  CampusSource get source => CampusSource.netdisco;

  @override
  String get mountPrefix => '/netdisco';

  @override
  Map<String, String> get fakeCredentials => const {
    'username': 'mock-netdisco-user',
    'password': 'mock-netdisco-password',
    'apiKey': 'mock-netdisco-api-key',
  };

  @override
  Handler build(Simulation sim) {
    final state = NetdiscoMockState._(sim, fakeCredentials);
    _states[sim] = state;
    return state._handle;
  }
}

/// One request the NetDisco mock received.
final class NetdiscoMockRequest {
  NetdiscoMockRequest._(this.method, this.path, this.query, this.authorized);

  /// HTTP method.
  final String method;

  /// Path relative to the mount prefix, starting with `/`, percent-encoded
  /// as sent.
  final String path;

  /// Query parameters.
  final Map<String, String> query;

  /// Whether the request carried a valid API key.
  final bool authorized;

  @override
  String toString() => '$method $path';
}

/// The live state of one NetDisco mock: keys, request log and knobs.
final class NetdiscoMockState {
  NetdiscoMockState._(this.sim, Map<String, String> credentials)
    : username = credentials['username']!,
      password = credentials['password']!,
      permanentKey = credentials['apiKey']!,
      network = NetdiscoMockNetwork.fromCampus(sim.campus) {
    _keys[permanentKey] = _KeyRecord(NetdiscoMockSource.permanentKeyUser, null);
  }

  /// The simulation the mock reports on.
  final Simulation sim;

  /// The fabricated network.
  final NetdiscoMockNetwork network;

  /// The username `POST /login` accepts.
  final String username;

  /// The password `POST /login` accepts.
  final String password;

  /// A permanent key, as an admin would issue with `netdisco-do getapikey`.
  final String permanentKey;

  /// Answer unauthorized API requests with a `302` to `/login`, as NetDisco
  /// did before 2.109002, instead of a JSON `401`.
  bool legacyAuthRedirects = false;

  /// Whether `include=ips` on the nodes endpoints works (2.109002 and
  /// later). When false, such requests get `400 {"error": "Bad include"}`.
  bool supportsInclude = true;

  /// Whether device search honours `limit` and `offset` (2.102000 and
  /// later).
  bool supportsPaging = true;

  /// When set, every request gets this status (such as 503).
  int? forcedStatus;

  /// Whether the login user owns a permanent key (2.100000 and later). When
  /// true, `POST /login` answers with [permanentKey] and `"permanent": true`
  /// instead of a session key, as NetDisco returns a user's current valid
  /// key. A client that then calls `/logout` destroys that permanent key.
  bool loginUserHasPermanentKey = false;

  /// Every request received, in order.
  final List<NetdiscoMockRequest> requests = [];

  /// `POST /login` calls, successful or not.
  int loginCount = 0;

  /// `GET /logout` calls.
  int logoutCount = 0;

  /// Requests with a method other than GET or HEAD to an API path.
  int writeAttempts = 0;

  final Map<String, _KeyRecord> _keys = {};
  int _keySeq = 0;

  /// Whether [key] is currently accepted.
  bool isKeyValid(String key) => _validRecord(key) != null;

  /// The current session key of the login user, or null.
  String? get sessionKey {
    for (final MapEntry(:key, :value) in _keys.entries) {
      if (value.user == username && _validRecord(key) != null) return key;
    }
    return null;
  }

  /// Requests to [path] (relative to the mount prefix).
  Iterable<NetdiscoMockRequest> requestsTo(String path) =>
      requests.where((r) => r.path == path);

  _KeyRecord? _validRecord(String key) {
    final record = _keys[key];
    if (record == null) return null;
    final issued = record.issuedAt;
    if (issued == null) return record;
    final expires = issued.add(NetdiscoMockSource.sessionKeyLifetime);
    return sim.now.isBefore(expires) ? record : null;
  }

  String? _keyFrom(Request request) {
    final header = request.headers['authorization'];
    if (header == null) return null;
    final key = header
        .trim()
        .replaceFirst(RegExp(r'^(Apikey|Bearer) ', caseSensitive: false), '')
        .trim();
    return key.isEmpty ? null : key;
  }

  Future<Response> _handle(Request request) async {
    final key = _keyFrom(request);
    final authorized = key != null && isKeyValid(key);
    requests.add(
      NetdiscoMockRequest._(
        request.method,
        '/${request.url.path}',
        Map.of(request.url.queryParameters),
        authorized,
      ),
    );
    final forced = forcedStatus;
    if (forced != null) {
      return Response(
        forced,
        body: 'Forced status $forced',
        headers: {'content-type': 'text/plain'},
      );
    }

    var segments = request.url.pathSegments.where((s) => s.isNotEmpty).toList();
    var tenantRoute = false;
    if (segments.length >= 2 && segments[0] == 't') {
      if (segments[1] != NetdiscoMockSource.tenant) return _notFound();
      segments = segments.sublist(2);
      tenantRoute = true;
    }
    if (segments.isEmpty) return _html('NetDisco (mock)');

    switch (segments.first) {
      case 'login' when !tenantRoute && segments.length == 1:
        return request.method == 'POST'
            ? _login(request)
            : _html('<form>NetDisco sign-in (mock)</form>');
      case 'logout' when segments.length == 1:
        logoutCount++;
        if (key != null && authorized) _keys.remove(key);
        return Response.found(request.handlerPath);
      case 'api' when segments.length >= 2 && segments[1] == 'v1':
        if (request.method != 'GET' && request.method != 'HEAD') {
          writeAttempts++;
          return _json(405, {'error': 'method not allowed'});
        }
        final accept = request.headers['accept'] ?? '';
        if (!accept.contains('application/json')) {
          return _html('NetDisco web page (mock)');
        }
        if (!authorized) {
          return legacyAuthRedirects
              ? Response.found('${request.handlerPath}login')
              : _json(401, {'error': 'not authorized'});
        }
        return _api(segments.sublist(2), request.url.queryParameters);
      default:
        // NetDisco's web pages send a visitor who is not signed in to the
        // sign-in page.
        return authorized
            ? _notFound()
            : Response.found('${request.handlerPath}login');
    }
  }

  Response _login(Request request) {
    loginCount++;
    final header = request.headers['authorization'] ?? '';
    final match = RegExp(
      r'^Basic\s+(\S+)$',
      caseSensitive: false,
    ).firstMatch(header.trim());
    String? user;
    String? pass;
    if (match != null) {
      try {
        final decoded = utf8.decode(base64Decode(match[1]!));
        final colon = decoded.indexOf(':');
        if (colon > 0) {
          user = decoded.substring(0, colon);
          pass = decoded.substring(colon + 1);
        }
      } on FormatException {
        // Not valid Basic credentials.
      }
    }
    if (user != username || pass != password) {
      return _json(401, {'error': 'authentication failed'});
    }
    if (loginUserHasPermanentKey && isKeyValid(permanentKey)) {
      return _json(200, {'api_key': permanentKey, 'permanent': true});
    }
    // One key per user: reuse it while it is valid, and reset its timer.
    final current = sessionKey;
    final key = current ?? _newKey();
    _keys[key] = _KeyRecord(username, sim.now);
    return _json(200, {'api_key': key, 'permanent': false});
  }

  String _newKey() {
    _keySeq++;
    final a = (_keySeq * 0x9E3779B1 + sim.campus.seed) & 0xFFFFFFFF;
    final b = (_keySeq * 0x85EBCA6B + 0x27D4EB2F) & 0xFFFFFFFF;
    final hex =
        '${a.toRadixString(16).padLeft(8, '0')}'
        '${b.toRadixString(16).padLeft(8, '0')}';
    return '$hex$hex';
  }

  Response _api(List<String> path, Map<String, String> query) {
    final view = _View(sim, network);
    switch (path) {
      case ['search', 'device']:
        return _searchDevice(query);
      case ['search', 'node']:
        return _searchNode(view, query);
      case ['object', 'device', final ip]:
        final sw = network.switchByIp[ip];
        return sw == null
            ? _json(404, {'error': 'device not found'})
            : _json(200, _deviceRow(sw, all: true));
      case ['object', 'device', final ip, 'ports']:
        final sw = network.switchByIp[ip];
        if (sw == null) return _json(404, {'error': 'device not found'});
        return _json(200, [for (final p in sw.ports) _portRow(view, sw, p)]);
      case ['object', 'device', final ip, 'port', ...final rest]
          when rest.isNotEmpty:
        final sw = network.switchByIp[ip];
        final port = sw?.portByName[rest.join('/')];
        if (sw == null || port == null) {
          return _json(404, {'error': 'port not found'});
        }
        return _json(200, _portRow(view, sw, port));
      case ['object', 'device', final ip, 'nodes']:
        final sw = network.switchByIp[ip];
        if (sw == null) return _json(404, {'error': 'device not found'});
        final rows = [
          for (final a in network.attachments)
            if (a.access == sw)
              (a, false)
            else if (sw == network.core)
              (a, true),
        ];
        return _nodes(view, rows, query);
      case ['object', 'vlan', final vlan, 'nodes']:
        final rows = [
          for (final a in network.attachments)
            if (a.vlan == vlan) ...[(a, false), (a, true)],
        ];
        return _nodes(view, rows, query);
      default:
        return _json(404, {'error': 'no such endpoint in the mock'});
    }
  }

  Response _searchDevice(Map<String, String> query) {
    String? param(String name) {
      final v = query[name]?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    final q = param('q')?.toLowerCase();
    final ip = param('ip');
    final partial = {
      for (final f in ['name', 'dns', 'location'])
        if (param(f) case final v?) f: v.toLowerCase(),
    };
    final exact = {
      for (final f in ['model', 'vendor', 'os_ver']) f: ?param(f),
    };
    final limit = int.tryParse(query['limit'] ?? '');
    final offset = int.tryParse(query['offset'] ?? '');
    final filtered = ip != null || partial.isNotEmpty || exact.isNotEmpty;
    if (q == null && !filtered && (limit == null || offset == null)) {
      return _json(400, {
        'error': 'limit and offset are required without a search filter',
      });
    }
    final cidr = ip == null ? null : _Cidr.tryParse(ip);
    if (ip != null && cidr == null) {
      return _json(400, {'error': 'bad ip'});
    }
    var matches = network.switches.where((sw) {
      final row = _deviceRow(sw, all: true);
      if (q != null &&
          ![
            sw.name,
            sw.dns,
            sw.location,
            sw.ip,
            sw.serial,
            sw.chassisId,
          ].any((v) => v.toLowerCase().contains(q))) {
        return false;
      }
      if (cidr != null && !cidr.contains(sw.ip)) return false;
      for (final MapEntry(:key, :value) in partial.entries) {
        if (!'${row[key]}'.toLowerCase().contains(value)) return false;
      }
      for (final MapEntry(:key, :value) in exact.entries) {
        if ('${row[key]}' != value) return false;
      }
      return true;
    }).toList()..sort((a, b) => _ipValue(a.ip).compareTo(_ipValue(b.ip)));
    if (supportsPaging && limit != null && offset != null) {
      matches = matches.skip(offset).take(limit).toList();
    }
    final fields = query['fields'];
    return _json(200, [
      for (final sw in matches)
        _selectFields(_deviceRow(sw, all: true), fields),
    ]);
  }

  static const _defaultDeviceFields = [
    'ip',
    'dns',
    'name',
    'location',
    'model',
    'os_ver',
    'serial',
    'chassis_id',
  ];

  Map<String, Object?> _selectFields(Map<String, Object?> row, String? fields) {
    if (fields == 'all') return row;
    final wanted = fields == null || fields.trim().isEmpty
        ? _defaultDeviceFields
        : fields.split(',').map((f) => f.trim());
    return {
      for (final f in wanted)
        if (row.containsKey(f)) f: row[f],
    };
  }

  Response _searchNode(_View view, Map<String, String> query) {
    final q = query['q']?.trim() ?? '';
    if (q.isEmpty) return _json(400, {'error': 'q is required'});
    final archived = _truthy(query['archived']);
    final ipQuery = _Cidr.tryParse(q);
    final mac = ipQuery == null ? _normalizeMac(q) : null;
    if (mac != null) {
      final a = network.attachmentByMac[mac];
      if (a == null) return _json(200, <Object?>[]);
      final ips = [
        for (final row in _ipRows(view, a))
          if (archived || row['active'] == true) row,
      ];
      final sightings = [
        for (final core in [false, true])
          if (_sightingRow(view, a, core: core, withDevice: true) case final row
              when archived || row['active'] == true)
            row,
      ];
      if (ips.isEmpty && sightings.isEmpty) return _json(200, <Object?>[]);
      return _json(200, {
        'ips': ips,
        'sightings': sightings,
        'ports': <Object?>[],
        'wireless': <Object?>[],
        'netbios': <Object?>[],
      });
    }
    final List<Map<String, Object?>> rows;
    if (ipQuery != null && ipQuery.prefix == 32) {
      rows = [
        for (final a in network.attachments)
          for (final row in _ipRows(view, a))
            if (row['ip'] == q) row,
      ];
    } else {
      final host = q.toLowerCase();
      rows = [
        for (final a in network.attachments)
          for (final row in _ipRows(view, a))
            if (row['dns'] case final String dns
                when dns.toLowerCase().split('.').first == host)
              row,
      ];
    }
    final kept = [
      for (final row in rows)
        if (archived || row['active'] == true) row,
    ];
    if (kept.isEmpty) return _json(200, <Object?>[]);
    return _json(200, {'macs': kept});
  }

  Response _nodes(
    _View view,
    List<(NetdiscoMockAttachment, bool)> rows,
    Map<String, String> query,
  ) {
    final include = query['include'];
    if (include != null && include.isNotEmpty) {
      if (!supportsInclude || include != 'ips') {
        return _json(400, {'error': 'Bad include'});
      }
    }
    final activeOnly = _truthy(query['active_only']);
    final out = <Map<String, Object?>>[];
    for (final (a, core) in rows) {
      final row = _sightingRow(view, a, core: core, withDevice: false);
      if (activeOnly && row['active'] != true) continue;
      if (include == 'ips') {
        row['ips'] = [
          for (final ip in _ipRows(view, a))
            if (!activeOnly || ip['active'] == true) ip,
        ];
      }
      out.add(row);
    }
    return _json(200, out);
  }

  // -------------------------------------------------------------------------
  // Rows
  // -------------------------------------------------------------------------

  Map<String, Object?> _deviceRow(NetdiscoMockSwitch sw, {required bool all}) {
    final poll = _View.lastPoll(sim.now);
    return {
      'ip': sw.ip,
      'dns': sw.dns,
      'name': sw.name,
      'location': sw.location,
      'model': sw.model,
      'vendor': sw.vendor,
      'os': 'exos',
      'os_ver': sw.osVersion,
      'serial': sw.serial,
      'chassis_id': sw.chassisId,
      'mac': sw.chassisId,
      'layers': sw == network.core ? '00000110' : '00000010',
      'uptime': 864000000,
      'last_discover': _View.format(poll),
      'last_macsuck': _View.format(poll),
      'last_arpnip': _View.format(poll),
    };
  }

  Map<String, Object?> _portRow(
    _View view,
    NetdiscoMockSwitch sw,
    NetdiscoMockPort port,
  ) {
    final device = port.device;
    final up = device == null || view.seen(device).active ? 'up' : 'down';
    return {
      'ip': sw.ip,
      'port': port.name,
      'descr': port.name,
      'name': port.description,
      'up': up,
      'up_admin': 'up',
      'speed': port.isUplink ? '10 Gbps' : '1 Gbps',
      'duplex': 'full',
      'vlan': port.vlan,
      'pvid': port.vlan,
      'mac': null,
      'remote_ip': port.remoteIp,
      'remote_port': port.remotePort,
      'remote_type': port.remoteIp == null ? null : 'Mock switch',
      'remote_id': port.remoteIp == null
          ? null
          : network.switchByIp[port.remoteIp]?.name,
      'is_uplink': port.isUplink,
      'lastchange': 0,
    };
  }

  List<Map<String, Object?>> _ipRows(_View view, NetdiscoMockAttachment a) {
    final seen = view.seen(a.device);
    final router = network.core;
    return [
      {
        'mac': a.macLower,
        'ip': a.device.ip,
        'dns': a.device.labels[CampusSource.netdisco],
        'active': seen.active,
        'time_first': _View.format(a.firstSeen),
        'time_last': _View.format(seen.timeLast),
        'router_ip': router.ip,
        'router_name': router.name,
        'vrf': '',
      },
      if (a.device.staleIp case final stale?)
        {
          'mac': a.macLower,
          'ip': stale,
          'dns': null,
          'active': false,
          'time_first': _View.format(a.firstSeen),
          'time_last': _View.format(a.staleLastSeen),
          'router_ip': router.ip,
          'router_name': router.name,
          'vrf': '',
        },
    ];
  }

  Map<String, Object?> _sightingRow(
    _View view,
    NetdiscoMockAttachment a, {
    required bool core,
    required bool withDevice,
  }) {
    final seen = view.seen(a.device);
    final sw = core ? network.core : a.access;
    return {
      'mac': a.macLower,
      'switch': sw.ip,
      'port': core ? a.corePort : a.edgePort,
      'vlan': a.vlan,
      'active': seen.active,
      'time_first': _View.format(a.firstSeen),
      'time_recent': _View.format(seen.timeLast),
      'time_last': _View.format(seen.timeLast),
      'time_first_stamp': _View.stamp(a.firstSeen),
      'time_last_stamp': _View.stamp(seen.timeLast),
      if (withDevice) 'device': {'dns': sw.dns, 'name': sw.name},
    };
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  static bool _truthy(String? value) =>
      value != null && {'1', 'true', 'yes', 'on'}.contains(value.toLowerCase());

  static Response _json(int status, Object? body) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  static Response _html(String text) => Response.ok(
    '<!DOCTYPE html><html><body>$text</body></html>',
    headers: {'content-type': 'text/html; charset=utf-8'},
  );

  static Response _notFound() => Response.notFound(
    '<!DOCTYPE html><html><body>Not found</body></html>',
    headers: {'content-type': 'text/html; charset=utf-8'},
  );
}

final class _KeyRecord {
  _KeyRecord(this.user, this.issuedAt);

  final String user;

  /// Null for a permanent key.
  final DateTime? issuedAt;
}

/// The fabricated network the NetDisco mock reports.
final class NetdiscoMockNetwork {
  NetdiscoMockNetwork._(this.core, this.switches, this.attachments)
    : switchByIp = {for (final sw in switches) sw.ip: sw},
      attachmentByMac = {for (final a in attachments) a.macLower: a};

  /// Builds the network for [campus]: a core switch, one access switch per
  /// building with NetDisco-known devices, and one edge port per device.
  factory NetdiscoMockNetwork.fromCampus(FakeCampus campus) {
    final core = NetdiscoMockSwitch._(
      ip: '10.40.0.2',
      name: 'core-sw1',
      location: 'Data Center',
      model: 'EN-C9500',
      serial: 'EN00000001',
      chassisId: '02:4e:44:00:00:01',
    );
    final switches = [core];
    final attachments = <NetdiscoMockAttachment>[];
    final reference = _View.lastPoll(campus.now);
    var downlink = 0;
    for (final b in campus.buildings) {
      final devices = [
        for (final r in b.rooms)
          for (final d in r.devices)
            if (d.knownTo(CampusSource.netdisco)) d,
      ];
      if (devices.isEmpty) continue;
      downlink++;
      final octet = int.parse(b.subnetPrefix.split('.').last);
      final vlan = '${200 + octet}';
      final hex = downlink.toRadixString(16).padLeft(2, '0');
      final access = NetdiscoMockSwitch._(
        ip: '${b.subnetPrefix}.2',
        name: '${b.code.toLowerCase()}-idf1-sw1',
        location: '${b.name} IDF 1',
        model: 'EN-2948P',
        serial: 'EN${(100000 + downlink).toString().padLeft(8, '0')}',
        chassisId: '02:4e:44:00:$hex:01',
      );
      switches.add(access);
      final corePort = 'TenGigabitEthernet1/0/$downlink';
      const uplink = 'TenGigabitEthernet1/1/1';
      core._addPort(
        NetdiscoMockPort._(
          corePort,
          description: 'Downlink to ${access.name}',
          vlan: '1',
          isUplink: true,
          remoteIp: access.ip,
          remotePort: uplink,
        ),
      );
      access._addPort(
        NetdiscoMockPort._(
          uplink,
          description: 'Uplink to ${core.name}',
          vlan: '1',
          isUplink: true,
          remoteIp: core.ip,
          remotePort: corePort,
        ),
      );
      for (var j = 0; j < devices.length; j++) {
        final d = devices[j];
        final edge = 'GigabitEthernet${1 + j ~/ 48}/0/${j % 48 + 1}';
        access._addPort(
          NetdiscoMockPort._(edge, description: d.id, vlan: vlan, device: d),
        );
        attachments.add(
          NetdiscoMockAttachment._(
            device: d,
            access: access,
            edgePort: edge,
            corePort: corePort,
            vlan: vlan,
            firstSeen: reference.subtract(Duration(days: 90 + j % 30)),
            staleLastSeen: reference.subtract(Duration(days: 20 + j % 7)),
          ),
        );
      }
    }
    return NetdiscoMockNetwork._(core, switches, attachments);
  }

  /// The core switch, which sees every MAC on its downlinks.
  final NetdiscoMockSwitch core;

  /// Every switch, core first.
  final List<NetdiscoMockSwitch> switches;

  /// Every NetDisco-known device and where it is patched.
  final List<NetdiscoMockAttachment> attachments;

  /// Switches by IP.
  final Map<String, NetdiscoMockSwitch> switchByIp;

  /// Attachments by lower-case MAC.
  final Map<String, NetdiscoMockAttachment> attachmentByMac;
}

/// A switch in the mock network.
final class NetdiscoMockSwitch {
  NetdiscoMockSwitch._({
    required this.ip,
    required this.name,
    required this.location,
    required this.model,
    required this.serial,
    required this.chassisId,
  });

  /// Management IP, NetDisco's key for the device.
  final String ip;

  /// System name.
  final String name;

  /// Location text.
  final String location;

  /// Model.
  final String model;

  /// Serial number.
  final String serial;

  /// Chassis MAC.
  final String chassisId;

  /// Vendor (fictional).
  String get vendor => 'Example Networks';

  /// Operating system version.
  String get osVersion => '17.9.4';

  /// DNS name.
  String get dns => '$name.net.tallowmere.example';

  /// Ports in creation order.
  final List<NetdiscoMockPort> ports = [];

  /// Ports by name.
  final Map<String, NetdiscoMockPort> portByName = {};

  void _addPort(NetdiscoMockPort port) {
    ports.add(port);
    portByName[port.name] = port;
  }
}

/// A switch port in the mock network.
final class NetdiscoMockPort {
  NetdiscoMockPort._(
    this.name, {
    required this.description,
    required this.vlan,
    this.isUplink = false,
    this.remoteIp,
    this.remotePort,
    this.device,
  });

  /// Port name, such as `GigabitEthernet1/0/14`.
  final String name;

  /// Port description.
  final String description;

  /// Access VLAN.
  final String vlan;

  /// Whether the port connects to another switch.
  final bool isUplink;

  /// The neighbour switch's IP.
  final String? remoteIp;

  /// The neighbour's port.
  final String? remotePort;

  /// The device patched into an edge port.
  final Device? device;
}

/// Where one NetDisco-known device is patched.
final class NetdiscoMockAttachment {
  NetdiscoMockAttachment._({
    required this.device,
    required this.access,
    required this.edgePort,
    required this.corePort,
    required this.vlan,
    required this.firstSeen,
    required this.staleLastSeen,
  }) : macLower = device.mac.toLowerCase();

  /// The device.
  final Device device;

  /// Its access switch.
  final NetdiscoMockSwitch access;

  /// Its edge port on [access].
  final String edgePort;

  /// The core port that leads to [access].
  final String corePort;

  /// Its VLAN.
  final String vlan;

  /// Lower-case colon form of the MAC, as NetDisco prints it.
  final String macLower;

  /// When NetDisco first saw the MAC.
  final DateTime firstSeen;

  /// When NetDisco last saw the device's stale IP, if it has one.
  final DateTime staleLastSeen;
}

/// One request's view of what NetDisco knows at its last poll.
final class _View {
  _View(this.sim, this.network) : poll = lastPoll(sim.now);

  final Simulation sim;
  final NetdiscoMockNetwork network;

  /// NetDisco's last switch poll before now.
  final DateTime poll;

  final Map<DateTime, SimSnapshot> _snapshots = {};
  final Map<String, ({bool active, DateTime timeLast})> _seen = {};

  /// NetDisco polls switches on the hour. Keeps the zone of [at].
  static DateTime lastPoll(DateTime at) => at.subtract(
    Duration(
      minutes: at.minute,
      seconds: at.second,
      milliseconds: at.millisecond,
      microseconds: at.microsecond,
    ),
  );

  /// Whether NetDisco saw [device] at its last poll, and when it last did.
  ({bool active, DateTime timeLast}) seen(Device device) =>
      _seen.putIfAbsent(device.id, () {
        if (_online(device, poll)) return (active: true, timeLast: poll);
        for (var h = 1; h <= 72; h++) {
          final t = poll.subtract(Duration(hours: h));
          if (_online(device, t)) return (active: false, timeLast: t);
        }
        return (
          active: false,
          timeLast: lastPoll(sim.campus.now.subtract(const Duration(days: 3))),
        );
      });

  bool _online(Device device, DateTime at) => _snapshots
      .putIfAbsent(at, () => sim.snapshot(at))
      .device(device.id)
      .isOnline;

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// `2026-12-23 09:50:02.445566`, local time with no zone.
  static String format(DateTime t) {
    final local = t.toLocal();
    return '${stamp(local)}:${_two(local.second)}.'
        '${(local.millisecond * 1000 + local.microsecond).toString().padLeft(6, '0')}';
  }

  /// `2026-12-23 09:50`, local time.
  static String stamp(DateTime t) {
    final local = t.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
        '${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}';
  }
}

/// A minimal IPv4 CIDR for the mock's `ip=` filter.
final class _Cidr {
  _Cidr(this.network, this.prefix);

  final int network;
  final int prefix;

  static _Cidr? tryParse(String text) {
    final parts = text.split('/');
    final ip = _ipValueOrNull(parts.first);
    if (ip == null || parts.length > 2) return null;
    final prefix = parts.length == 2 ? int.tryParse(parts[1]) : 32;
    if (prefix == null || prefix < 0 || prefix > 32) return null;
    return _Cidr(ip & _mask(prefix), prefix);
  }

  static int _mask(int prefix) =>
      prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;

  bool contains(String ip) {
    final value = _ipValueOrNull(ip);
    return value != null && (value & _mask(prefix)) == network;
  }
}

int? _ipValueOrNull(String text) {
  final parts = text.trim().split('.');
  if (parts.length != 4) return null;
  var value = 0;
  for (final p in parts) {
    final octet = int.tryParse(p);
    if (octet == null || octet < 0 || octet > 255) return null;
    value = (value << 8) | octet;
  }
  return value;
}

int _ipValue(String text) => _ipValueOrNull(text) ?? 0;

/// Lower-case colon form of a MAC in colon, dash, dotted or bare form, or
/// null.
String? _normalizeMac(String text) {
  final hex = text.trim().toLowerCase().replaceAll(RegExp(r'[:.\-]'), '');
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(hex)) return null;
  if (!RegExp(r'^[0-9a-f]{1,4}([:.\-][0-9a-f]{1,4})*$')
      .hasMatch(text.trim().toLowerCase())) {
    return null;
  }
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}
