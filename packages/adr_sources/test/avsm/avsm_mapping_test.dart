import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:avsm_client/avsm_client.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2026, 12, 23, 18, 30);

String _ts(DateTime t) => t.toUtc().toIso8601String();

ClientStatus _client(
  String name, {
  String presence = 'online',
  int total = 0,
  int disconnected = 0,
  int attention = 0,
  Duration lastSeenAgo = const Duration(minutes: 10),
}) => ClientStatus.fromJson(
  JsonReader({
    'clientname': name,
    'contract': 1,
    'presence': {
      'state': presence,
      'last_seen_at': _ts(_now.subtract(lastSeenAgo)),
      'last_heartbeat_at': null,
      'heartbeat_interval_seconds': 60,
      'interval_source': 'declared',
      'offline_after_seconds': 180,
    },
    'system_power': null,
    'devices': {
      'total': total,
      'connected': total - disconnected,
      'disconnected': disconnected,
    },
    'attention_count': attention,
    'client_version': 'extron-python/2.2.0',
  }),
);

AttentionItem _item(
  String kind,
  String client, {
  String? device,
  Map<String, Object?> facts = const {},
}) => AttentionItem.fromJson(
  JsonReader({
    'id': [
      kind,
      Uri.encodeComponent(client),
      if (device != null) Uri.encodeComponent(device),
    ].join('/'),
    'kind': kind,
    'clientname': client,
    'device': device,
    'opened_at': _ts(_now.subtract(const Duration(minutes: 5))),
    'updated_at': _ts(_now.subtract(const Duration(minutes: 5))),
    'summary': 'not parsed',
    'facts': facts,
  }),
);

DeviceStatus _device(String name, String? connection) => DeviceStatus.fromJson(
  JsonReader({
    'name': name,
    'connection': connection == null
        ? null
        : {'state': connection, 'since': _ts(_now), 'source': 'event'},
    'power': {'state': 'Stopped', 'since': _ts(_now), 'source': 'event'},
    'changes_in_window': 0,
    'in_snapshot': true,
  }),
);

MonitorInfo _monitor(String state, Duration ago) =>
    MonitorInfo(state: state, since: _now.subtract(ago), rooms: 3);

SourceSnapshot _map({
  required List<ClientStatus> clients,
  List<AttentionItem> attention = const [],
  MonitorInfo? monitor,
  Map<String, List<DeviceStatus>> roomDevices = const {},
  Map<String, Set<String>> knownDevices = const {},
  bool hostnames = false,
  DateTime? readingsAt,
}) => avsmSnapshot(
  sourceId: 'avsm',
  fetchedAt: _now,
  health: SourceHealth(sourceId: 'avsm', status: SourceStatus.ok),
  clients: clients,
  attention: attention,
  monitor: monitor,
  roomDevices: roomDevices,
  knownDevices: knownDevices,
  clientNamesAreHostnames: hostnames,
  readingsAt: readingsAt,
);

Observation _obs(SourceSnapshot s, String nativeId) =>
    s.observations.singleWhere((o) => o.nativeId == nativeId);

void main() {
  test('room presence maps to online, offline and unknown', () {
    final s = _map(
      clients: [
        _client('SCI-101'),
        _client('SCI-102', presence: 'offline'),
        _client('SCI-103', presence: 'no_heartbeats'),
      ],
    );
    expect(_obs(s, AvsmIds.room('SCI-101')).state, ObservedState.online);
    final offline = _obs(s, AvsmIds.room('SCI-102'));
    expect(offline.state, ObservedState.offline);
    expect(offline.detail, 'Has not reported for more than 3 minutes.');
    expect(_obs(s, AvsmIds.room('SCI-103')).state, ObservedState.unknown);

    final room = s.identities.first;
    expect(room.kind, SourceKind.avsm);
    expect(room.name, 'SCI-101');
    expect(room.roomHint, 'SCI-101');
    expect(room.hostname, isNull);
    expect(room.extra['clientVersion'], 'extron-python/2.2.0');
    expect(s.observations.every((o) => o.observedAt == _now), isTrue);
  });

  test('attention items name disconnected devices; details are facts', () {
    final s = _map(
      clients: [_client('LIB 130', total: 2, disconnected: 1, attention: 1)],
      attention: [
        _item(
          AttentionKind.deviceDisconnected,
          'LIB 130',
          device: 'Projector 1',
        ),
      ],
    );
    final room = _obs(s, AvsmIds.room('LIB 130'));
    expect(room.state, ObservedState.online);
    expect(room.detail, '1 of 2 devices report Disconnected.');
    final device = s.identities.singleWhere(
      (i) => i.nativeId == AvsmIds.device('LIB 130', 'Projector 1'),
    );
    expect(device.name, 'Projector 1');
    expect(device.roomHint, 'LIB 130');
    expect(device.nativeId, 'device:LIB%20130/Projector%201');
    final obs = _obs(s, device.nativeId);
    expect(obs.state, ObservedState.offline);
    expect(obs.detail, 'Reports Disconnected.');
  });

  test('a remembered device is online once its item closes', () {
    final known = {
      'ENG-110': {'eng110-tp1'},
    };
    final online = _map(clients: [_client('ENG-110')], knownDevices: known);
    expect(
      _obs(online, AvsmIds.device('ENG-110', 'eng110-tp1')).state,
      ObservedState.online,
    );

    // A room that stopped reporting cannot vouch for it.
    final silent = _map(
      clients: [_client('ENG-110', presence: 'offline')],
      knownDevices: known,
    );
    final obs = _obs(silent, AvsmIds.device('ENG-110', 'eng110-tp1'));
    expect(obs.state, ObservedState.unknown);
    expect(obs.detail, contains('not reporting'));
  });

  test('a silent room keeps a Disconnected device offline only until the '
      'reading is stale', () {
    final item = _item(
      AttentionKind.deviceDisconnected,
      'ENG-110',
      device: 'eng110-proj',
    );
    final id = AvsmIds.device('ENG-110', 'eng110-proj');

    // Just went silent: the last reading still stands, dated when the room
    // was last seen, so the fuser ages it like any other reading.
    final recent = _map(
      clients: [
        _client(
          'ENG-110',
          presence: 'offline',
          lastSeenAgo: const Duration(minutes: 1),
        ),
      ],
      attention: [item],
    );
    final fresh = _obs(recent, id);
    expect(fresh.state, ObservedState.offline);
    expect(fresh.observedAt, _now.subtract(const Duration(minutes: 1)));
    expect(fresh.detail, contains('before the room stopped reporting'));

    // Silent for longer than staleAfter (3 minutes): Unknown, never
    // Offline forever.
    final old = _map(
      clients: [_client('ENG-110', presence: 'offline')],
      attention: [item],
    );
    final stale = _obs(old, id);
    expect(stale.state, ObservedState.unknown);
    expect(stale.observedAt, _now.subtract(const Duration(minutes: 10)));
    expect(
      stale.detail,
      'The room has not reported for 10 minutes; its last reading was '
      'Disconnected.',
    );
    // The same holds for the per-room detail.
    final detail = _map(
      clients: [_client('ENG-110', presence: 'no_heartbeats')],
      roomDevices: {
        'ENG-110': [_device('eng110-proj', 'Disconnected')],
      },
    );
    expect(_obs(detail, id).state, ObservedState.unknown);
    // The room itself is still reported offline, at the time of the read.
    final room = _obs(old, AvsmIds.room('ENG-110'));
    expect(room.state, ObservedState.offline);
    expect(room.observedAt, _now);
  });

  test('rememberAvsmDevices collects names by room', () {
    final known = <String, Set<String>>{};
    rememberAvsmDevices(known, [
      _item(AttentionKind.deviceDisconnected, 'A', device: 'TP 1'),
      _item(AttentionKind.roomOffline, 'B'),
    ]);
    expect(known, {
      'A': {'TP 1'},
    });
    rememberAvsmDevices(
      known,
      const [],
      roomDevices: {
        'A': [_device('TP 2', 'Connected')],
      },
    );
    expect(known, {
      'A': {'TP 2'},
    });
  });

  test('room detail gives every device; power is not connectivity', () {
    final s = _map(
      clients: [_client('PAC-101', total: 3, disconnected: 1)],
      roomDevices: {
        'PAC-101': [
          _device('Display', 'Connected'),
          _device('Switcher', 'Disconnected'),
          _device('Camera', null),
        ],
      },
    );
    expect(
      _obs(s, AvsmIds.device('PAC-101', 'Display')).state,
      ObservedState.online,
      reason: 'power Stopped must not read as offline',
    );
    expect(
      _obs(s, AvsmIds.device('PAC-101', 'Switcher')).state,
      ObservedState.offline,
    );
    expect(
      _obs(s, AvsmIds.device('PAC-101', 'Camera')).state,
      ObservedState.unknown,
    );
  });

  test('repeated changes add a factual detail', () {
    final s = _map(
      clients: [_client('BUS-236', total: 1)],
      attention: [
        _item(
          AttentionKind.deviceRepeatedChanges,
          'BUS-236',
          device: 'Display 1',
          facts: {'changes': 6, 'window_seconds': 1800},
        ),
        _item(
          AttentionKind.roomRepeatedlyOffline,
          'BUS-236',
          facts: {'returned_online_times': 4, 'window_seconds': 86400},
        ),
      ],
    );
    final device = _obs(s, AvsmIds.device('BUS-236', 'Display 1'));
    expect(device.state, ObservedState.online);
    expect(device.detail, 'Changed connection state 6 times in 30 minutes.');
    expect(
      _obs(s, AvsmIds.room('BUS-236')).detail,
      'Returned online 4 times in 24 hours.',
    );
  });

  test('a reconnecting monitor dates readings, then makes them unknown', () {
    final recent = _map(
      clients: [_client('A')],
      monitor: _monitor('reconnecting', const Duration(minutes: 1)),
    );
    final obs = _obs(recent, AvsmIds.room('A'));
    expect(obs.state, ObservedState.online);
    expect(obs.observedAt, _now.subtract(const Duration(minutes: 1)));

    final stale = _map(
      clients: [_client('A')],
      monitor: _monitor('reconnecting', const Duration(minutes: 10)),
    );
    final staleObs = _obs(stale, AvsmIds.room('A'));
    expect(staleObs.state, ObservedState.unknown);
    expect(staleObs.detail, contains('has not updated room status'));
  });

  test('readingsAt dates readings while the stream is down', () {
    final at = _now.subtract(const Duration(seconds: 40));
    final s = _map(clients: [_client('A')], readingsAt: at);
    expect(s.observations.single.observedAt, at);
  });

  test('client names can double as hostnames', () {
    final s = _map(clients: [_client('lhc146-cp1')], hostnames: true);
    expect(s.identities.single.hostname, 'lhc146-cp1');
    expect(s.identities.single.hostnameKey, 'lhc146-cp1');
  });

  test('IDs cannot collide through a slash', () {
    expect(AvsmIds.device('A/B', 'C'), isNot(AvsmIds.device('A', 'B/C')));
  });

  test('output is sorted and deterministic', () {
    List<AttentionItem> items() => [
      _item(AttentionKind.deviceDisconnected, 'B', device: 'Z'),
      _item(AttentionKind.deviceDisconnected, 'B', device: 'Y'),
    ];
    final a = _map(clients: [_client('B'), _client('A')], attention: items());
    final b = _map(
      clients: [_client('A'), _client('B')],
      attention: items().reversed.toList(),
    );
    expect(a, b);
    expect(a.identities.map((i) => i.nativeId), [
      'room:A',
      'room:B',
      'device:B/Y',
      'device:B/Z',
    ]);
  });
}
