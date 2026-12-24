import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:shelf/shelf.dart';

import '../campus/models.dart';
import '../server/mock_source.dart';
import '../sim/simulation.dart';

/// Counters a test can hand to [AvsmMockSource] to see how a client used
/// the mock.
final class AvsmMockStats {
  /// Every request, as `METHOD /path` relative to the mount prefix, in
  /// arrival order. Query strings are left out.
  final List<String> requests = [];

  /// Highest number of non-stream API requests in progress at once.
  int peakInFlight = 0;

  /// Requests answered `429` by the concurrency or stream limit.
  int rateLimited = 0;

  /// Event streams opened.
  int streamsOpened = 0;

  /// Event streams open now.
  int openStreams = 0;

  /// `reset` messages sent at the start of a stream.
  int resetsSent = 0;
}

/// Fake AV-System-Metrics v2 API (`avsm-api`), shaped after its OpenAPI
/// document and the parsers in `avsm_client`.
///
/// Paths are relative to [mountPrefix]:
///
/// - `GET /health` (no auth): `{"ok": true}`.
/// - `GET /api/v1/info`, `/api/v1/status/clients`,
///   `/api/v1/status/clients/{clientname}`, `/api/v1/status/attention`.
/// - `GET /api/v1/stream`: server-sent events with `id`, `event` and one
///   line of JSON `data`, `retry: 5000` first and a `: keep-alive` comment
///   every [keepAliveInterval]. Resumes after `Last-Event-ID` (header) or
///   `last_event_id` (query); a position from another server start, or one
///   older than the last [bufferLimit] messages, gets a `reset` first.
///
/// Every route but `/health` needs `Authorization: Bearer mock-token`: a
/// missing or malformed header is `401` with `WWW-Authenticate`, another
/// token `403`. Errors are RFC 9457 problem documents with a `code`. The
/// live status routes take no query parameters and answer `400` to any.
/// Sign-in (`/auth/...`) is not implemented: the app uses a token only.
///
/// How the campus maps onto AVSM:
///
/// 1. One client per room in `sim.campus.roomsKnownTo(CampusSource.avsm)`,
///    named `room.names[CampusSource.avsm]`.
/// 2. The room's control processor sends a heartbeat every 60 s while it is
///    online. When it goes offline, presence stays `online` until nothing
///    has arrived for more than 180 s, then turns `offline`, as on the real
///    server.
/// 3. The room's other AVSM devices (Crestron touch panels) are its
///    `devices`, named by their AVSM label, `Connected` or `Disconnected`
///    from the simulation. A room that is not reporting keeps the device
///    states it last reported.
/// 4. Attention items: `room_offline` and `device_disconnected`. The
///    repeated-change kinds are not simulated.
///
/// Snapshots and the stream share one message log: each snapshot's
/// `stream_position` is the last message it includes, so a client that
/// resumes from it misses nothing and repeats nothing.
///
/// Optional limits mimic the server's: at most [maxConcurrentRequests]
/// non-stream requests at once and [maxStreams] open streams, both answered
/// `429` with `Retry-After`. Set [responseDelay] to make the concurrency
/// limit observable in tests.
final class AvsmMockSource implements MockSource {
  /// Creates the AVSM mock.
  const AvsmMockSource({
    this.keepAliveInterval = const Duration(seconds: 15),
    this.bufferLimit = 10000,
    this.maxConcurrentRequests = 3,
    this.maxStreams = 5,
    this.responseDelay = Duration.zero,
    this.stats,
  });

  /// The bearer token the mock accepts.
  static const String token = 'mock-token';

  /// Heartbeat interval every simulated room declares.
  static const Duration heartbeatInterval = Duration(seconds: 60);

  /// Silence after which a room's presence turns `offline`.
  static const Duration offlineAfter = Duration(seconds: 180);

  /// How often an open stream gets a `: keep-alive` comment.
  final Duration keepAliveInterval;

  /// Stream messages kept for resuming (the real server keeps 10,000).
  final int bufferLimit;

  /// Non-stream requests allowed in progress at once.
  final int maxConcurrentRequests;

  /// Streams allowed open at once.
  final int maxStreams;

  /// Delay before each non-stream API response.
  final Duration responseDelay;

  /// Where to count requests, or null.
  final AvsmMockStats? stats;

  @override
  String get name => 'AV-System-Metrics';

  @override
  CampusSource get source => CampusSource.avsm;

  @override
  String get mountPrefix => '/avsm';

  @override
  Map<String, String> get fakeCredentials => const {
    'token': token,
    'username': 'mock-avsm-user',
    'password': 'mock-avsm-password',
  };

  @override
  Handler build(Simulation sim) => _AvsmMock(sim, this).handle;
}

/// Formats [t] the way avsm-api does: RFC 3339 UTC with six fractional
/// digits, such as `2026-11-11T00:22:09.709041Z`.
String avsmTimestamp(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  final micros = (u.millisecond * 1000 + u.microsecond).toString().padLeft(
    6,
    '0',
  );
  return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-${two(u.day)}'
      'T${two(u.hour)}:${two(u.minute)}:${two(u.second)}.${micros}Z';
}

typedef _Json = Map<String, Object?>;

const _deepEquality = DeepCollectionEquality();

/// One stream message.
final class _Message {
  _Message(this.sequence, this.position, this.type, this.clientName, _Json data)
    : frame = 'id: $position\nevent: $type\ndata: ${jsonEncode(data)}\n\n';

  final int sequence;
  final String position;
  final String type;

  /// The room the message is about, for the `client` filter.
  final String? clientName;
  final String frame;
}

/// One room as the server would report it at one moment.
final class _RoomView {
  _RoomView(this.name, this.client, this.devices, this.attention);

  final String name;
  final _Json client;

  /// By device name.
  final Map<String, _Json> devices;

  /// By attention item id.
  final Map<String, _Json> attention;
}

final class _AvsmMock {
  _AvsmMock(this.sim, this.config)
    : instance =
          '${(sim.campus.seed & 0xffffff).toRadixString(16).padLeft(6, '0')}'
          '${(_starts++ & 0xffffff).toRadixString(16).padLeft(6, '0')}' {
    _rooms = _compute();
  }

  // Each build is a new "server start" with its own stream instance.
  static int _starts = 0;

  final Simulation sim;
  final AvsmMockSource config;
  final String instance;

  int _sequence = 0;
  late Map<String, _RoomView> _rooms;
  final ListQueue<_Message> _buffer = ListQueue();
  final StreamController<_Message> _live = StreamController.broadcast(
    sync: true,
  );
  final Set<StreamController<List<int>>> _streams = {};
  StreamSubscription<void>? _simSubscription;
  int _inFlight = 0;

  AvsmMockStats? get _stats => config.stats;

  String get _position => '$instance-$_sequence';

  // ------------------------------------------------------------ routing

  Future<Response> handle(Request request) async {
    final segments = request.url.pathSegments;
    _stats?.requests.add('${request.method} /${request.url.path}');
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _problem(
        405,
        'method_not_allowed',
        'This endpoint allows only GET.',
        headers: {'allow': 'GET'},
      );
    }
    if (segments.length == 1 && segments[0] == 'health') {
      return _json({'ok': true});
    }
    // Everything but /health needs the token, so an unauthenticated probe
    // learns nothing about which paths exist.
    final auth = request.headers['authorization'];
    if (auth == null || !auth.startsWith('Bearer ') || auth.length <= 7) {
      return _problem(
        401,
        'unauthorized',
        'A bearer token is required.',
        headers: {'www-authenticate': 'Bearer realm="avsm-api"'},
      );
    }
    if (auth.substring(7).trim() != AvsmMockSource.token) {
      return _problem(403, 'forbidden', 'The token is not valid.');
    }
    final Response Function()? respond = switch (segments) {
      ['api', 'v1', 'stream'] => () => _stream(request),
      ['api', 'v1', 'info'] => () => _json(_info()),
      ['api', 'v1', 'status', 'clients'] => () => _json(_statusClients()),
      ['api', 'v1', 'status', 'attention'] => () => _json(_statusAttention()),
      ['api', 'v1', 'status', 'clients', final name] => () => _statusClient(
        name,
      ),
      _ => null,
    };
    if (respond == null) {
      return _problem(404, 'not_found', 'No such endpoint.');
    }
    if (segments case ['api', 'v1', 'stream']) return respond();
    if (request.url.query.isNotEmpty) {
      return _problem(
        400,
        'bad_request',
        'This endpoint takes no query parameters.',
      );
    }
    return _limited(() {
      _sync();
      return respond();
    });
  }

  Future<Response> _limited(Response Function() respond) async {
    if (_inFlight >= config.maxConcurrentRequests) {
      _stats?.rateLimited++;
      return _problem(
        429,
        'too_many_requests',
        'Too many requests in progress.',
        headers: {'retry-after': '1'},
      );
    }
    _inFlight++;
    final stats = _stats;
    if (stats != null && _inFlight > stats.peakInFlight) {
      stats.peakInFlight = _inFlight;
    }
    try {
      if (config.responseDelay > Duration.zero) {
        await Future<void>.delayed(config.responseDelay);
      }
      return respond();
    } finally {
      _inFlight--;
    }
  }

  // ------------------------------------------------------------ responses

  _Json _monitor() => {
    'state': 'live',
    'since': avsmTimestamp(sim.clock.start.subtract(const Duration(hours: 1))),
    'rooms': _rooms.length,
  };

  _Json _envelope() => {
    'server_time': avsmTimestamp(sim.now),
    'monitor': _monitor(),
    'stream_position': _position,
  };

  _Json _info() => {
    'server_time': avsmTimestamp(sim.now),
    'activity_range': {
      'first_event': avsmTimestamp(
        sim.campus.now.subtract(const Duration(days: 30)),
      ),
      'last_event': avsmTimestamp(sim.now),
    },
    'heartbeat_purge': {
      'enabled_status': 'succeeded',
      'finished_at': avsmTimestamp(
        sim.campus.now.subtract(const Duration(hours: 8)),
      ),
      'retention_days': 30,
    },
    'tls': {'mode': 'off', 'expires_at': null},
    'monitor': _monitor(),
  };

  _Json _statusClients() => {
    ..._envelope(),
    'clients': [for (final room in _rooms.values) room.client],
  };

  _Json _statusAttention() => {
    ..._envelope(),
    'attention': _sortedAttention(
      _rooms.values.expand((r) => r.attention.values),
    ),
  };

  Response _statusClient(String name) {
    final room = _rooms[name];
    if (room == null) {
      return _problem(404, 'not_found', 'No live status for that client.');
    }
    return _json({
      ..._envelope(),
      'client': room.client,
      'devices': [for (final d in room.devices.values) d],
      'attention': _sortedAttention(room.attention.values),
      'recent_events': const <Object?>[],
      'recent_records': const <Object?>[],
    });
  }

  static List<_Json> _sortedAttention(Iterable<_Json> items) {
    const order = ['room_offline', 'device_disconnected'];
    int rank(_Json item) {
      final i = order.indexOf(item['kind']! as String);
      return i < 0 ? order.length : i;
    }

    return items.toList()..sort((a, b) {
      final byKind = rank(a).compareTo(rank(b));
      if (byKind != 0) return byKind;
      final byOpened = (b['opened_at']! as String).compareTo(
        a['opened_at']! as String,
      );
      return byOpened != 0
          ? byOpened
          : (a['id']! as String).compareTo(b['id']! as String);
    });
  }

  // ------------------------------------------------------------ the stream

  Response _stream(Request request) {
    final params = request.url.queryParametersAll;
    final unknown = params.keys.where(
      (k) => k != 'last_event_id' && k != 'client',
    );
    if (unknown.isNotEmpty) {
      return _problem(400, 'bad_request', 'Unknown query parameter.');
    }
    if (_streams.length >= config.maxStreams) {
      _stats?.rateLimited++;
      return _problem(
        429,
        'too_many_requests',
        'Too many open streams.',
        headers: {'retry-after': '5'},
      );
    }
    _sync();

    final from =
        request.headers['last-event-id'] ?? params['last_event_id']?.last;
    final filter = params['client']?.toSet() ?? const <String>{};
    bool wanted(_Message m) =>
        filter.isEmpty || m.clientName == null || filter.contains(m.clientName);

    late final StreamController<List<int>> controller;
    StreamSubscription<_Message>? liveSubscription;
    Timer? keepAlive;
    void write(String text) {
      if (!controller.isClosed) controller.add(utf8.encode(text));
    }

    controller = StreamController<List<int>>(
      onCancel: () {
        liveSubscription?.cancel();
        keepAlive?.cancel();
        _forget(controller);
      },
    );
    // The first bytes also make the server send the response headers.
    write('retry: 5000\n\n');
    if (from != null && from.isNotEmpty) {
      final start = _resumeAfter(from);
      if (start == null) {
        _stats?.resetsSent++;
        write(
          'id: $_position\nevent: reset\n'
          'data: ${jsonEncode({'reason': 'resume_unavailable'})}\n\n',
        );
      } else {
        for (final m in _buffer) {
          if (m.sequence > start && wanted(m)) write(m.frame);
        }
      }
    }
    liveSubscription = _live.stream.listen((m) {
      if (wanted(m)) write(m.frame);
    });
    keepAlive = Timer.periodic(
      config.keepAliveInterval,
      (_) => write(': keep-alive\n\n'),
    );
    _streams.add(controller);
    final stats = _stats;
    if (stats != null) {
      stats.streamsOpened++;
      stats.openStreams = _streams.length;
    }
    _simSubscription ??= sim.changes.listen(
      (_) => _sync(),
      onDone: _closeStreams,
    );

    return Response.ok(
      controller.stream,
      headers: {
        'content-type': 'text/event-stream',
        'cache-control': 'no-cache',
      },
      context: {'shelf.io.buffer_output': false},
    );
  }

  /// The sequence to resume after, or null when [lastEventId] cannot be
  /// resumed and the client must reload.
  int? _resumeAfter(String lastEventId) {
    final dash = lastEventId.lastIndexOf('-');
    if (dash <= 0) return null;
    if (lastEventId.substring(0, dash) != instance) return null;
    final seq = int.tryParse(lastEventId.substring(dash + 1));
    if (seq == null || seq < 0 || seq > _sequence) return null;
    if (seq == _sequence) return seq;
    if (_buffer.isEmpty || _buffer.first.sequence > seq + 1) return null;
    return seq;
  }

  void _forget(StreamController<List<int>> controller) {
    _streams.remove(controller);
    _stats?.openStreams = _streams.length;
    if (_streams.isEmpty) {
      _simSubscription?.cancel();
      _simSubscription = null;
    }
  }

  void _closeStreams() {
    for (final c in _streams.toList()) {
      c.close();
    }
  }

  // ------------------------------------------------------------ state

  /// Brings the published state up to the simulation's current moment and
  /// appends a message for every change.
  void _sync() {
    if (!sim.sourceAvailable(CampusSource.avsm)) {
      // A server that went down drops its streams; reconnects get 503.
      _closeStreams();
      return;
    }
    final next = _compute();
    for (final MapEntry(key: name, value: room) in next.entries) {
      final old = _rooms[name];
      for (final MapEntry(key: device, value: json) in room.devices.entries) {
        if (!_deepEquality.equals(old?.devices[device], json)) {
          _append('device', name, {'clientname': name, 'device': json});
        }
      }
      for (final MapEntry(key: device, value: json)
          in old?.devices.entries ?? const <MapEntry<String, _Json>>[]) {
        if (!room.devices.containsKey(device)) {
          _append('device', name, {
            'clientname': name,
            'device': json,
            'removed': true,
          });
        }
      }
      for (final MapEntry(key: id, value: item) in room.attention.entries) {
        final before = old?.attention[id];
        if (before == null) {
          _append('attention', name, {'op': 'opened', 'item': item});
        } else if (!_deepEquality.equals(before, item)) {
          _append('attention', name, {'op': 'updated', 'item': item});
        }
      }
      for (final MapEntry(key: id, value: item)
          in old?.attention.entries ?? const <MapEntry<String, _Json>>[]) {
        if (!room.attention.containsKey(id)) {
          _append('attention', name, {'op': 'closed', 'item': item});
        }
      }
      // Heartbeats alone (last_seen_at moving on) are not stream messages.
      if (old == null ||
          !_deepEquality.equals(
            _significant(old.client),
            _significant(room.client),
          )) {
        _append('client', name, room.client);
      }
    }
    _rooms = next;
  }

  static _Json _significant(_Json client) => {
    ...client,
    'presence': {
      ...(client['presence']! as _Json),
      'last_seen_at': null,
      'last_heartbeat_at': null,
    },
    'status_at': null,
  };

  void _append(String type, String? clientName, _Json data) {
    _sequence++;
    final message = _Message(_sequence, _position, type, clientName, data);
    _buffer.add(message);
    while (_buffer.length > config.bufferLimit) {
      _buffer.removeFirst();
    }
    _live.add(message);
  }

  /// What the server reports at the simulation's current time.
  Map<String, _RoomView> _compute() {
    final now = sim.now;
    final snapshots = <DateTime, SimSnapshot>{};
    SimSnapshot at(DateTime t) =>
        snapshots.putIfAbsent(t, () => sim.snapshot(t));
    final current = at(now);
    // A room whose processor has been off since before the scenario.
    final longAgo = sim.campus.now.subtract(const Duration(days: 2));
    final defaultProgramStart = sim.campus.now.subtract(
      const Duration(hours: 6),
    );

    final rooms = SplayTreeMap<String, _RoomView>();
    for (final room in sim.campus.roomsKnownTo(CampusSource.avsm)) {
      final name = room.names[CampusSource.avsm]!;
      final known = room.devices.where((d) => d.knownTo(CampusSource.avsm));
      final processor =
          known.firstWhereOrNull(
            (d) => d.role == DeviceRole.controlProcessor,
          ) ??
          known.firstOrNull;
      final cp = processor == null ? null : current.device(processor.id);
      final reporting = cp == null || cp.isOnline;

      final DateTime programStart;
      final DateTime lastSeen;
      final DateTime frozenAt;
      final String presence;
      if (reporting) {
        programStart = cp?.since ?? defaultProgramStart;
        final beats =
            now.difference(programStart).inMicroseconds ~/
            AvsmMockSource.heartbeatInterval.inMicroseconds;
        lastSeen = programStart.add(AvsmMockSource.heartbeatInterval * beats);
        frozenAt = now;
        presence = 'online';
      } else {
        programStart = cp.since == null
            ? longAgo.subtract(const Duration(hours: 6))
            : defaultProgramStart;
        lastSeen = cp.since ?? longAgo;
        // The processor could not report what happened as it went down.
        frozenAt = lastSeen.subtract(const Duration(milliseconds: 1));
        presence = now.difference(lastSeen) > AvsmMockSource.offlineAfter
            ? 'offline'
            : 'online';
      }

      final devices = <String, _Json>{};
      final attention = <String, _Json>{};
      var connected = 0;
      var disconnected = 0;
      final reported = at(frozenAt);
      for (final device in known) {
        if (device == processor) continue;
        final label = device.labels[CampusSource.avsm] ?? device.hostname;
        final status = reported.device(device.id);
        final state = status.isOnline ? 'Connected' : 'Disconnected';
        final since = status.since ?? programStart;
        status.isOnline ? connected++ : disconnected++;
        devices[label] = {
          'name': label,
          'connection': {
            'state': state,
            'since': avsmTimestamp(since),
            'source': 'event',
          },
          'power': null,
          'changes_in_window': 0,
          'in_snapshot': true,
        };
        if (!status.isOnline) {
          final id =
              'device_disconnected/${Uri.encodeComponent(name)}/'
              '${Uri.encodeComponent(label)}';
          attention[id] = {
            'id': id,
            'kind': 'device_disconnected',
            'clientname': name,
            'device': label,
            'opened_at': avsmTimestamp(since),
            'updated_at': avsmTimestamp(since),
            'summary': '$label in $name is Disconnected.',
            'facts': {
              'state': 'Disconnected',
              'since': avsmTimestamp(since),
              'source': 'event',
            },
          };
        }
      }
      if (presence == 'offline') {
        final id = 'room_offline/${Uri.encodeComponent(name)}';
        final opened = avsmTimestamp(lastSeen.add(AvsmMockSource.offlineAfter));
        attention[id] = {
          'id': id,
          'kind': 'room_offline',
          'clientname': name,
          'device': null,
          'opened_at': opened,
          'updated_at': opened,
          'summary':
              '$name has not reported for more than 3 minutes. It reports '
              'every minute.',
          'facts': {
            'last_seen_at': avsmTimestamp(lastSeen),
            'offline_after_seconds': AvsmMockSource.offlineAfter.inSeconds,
            'heartbeat_interval_seconds':
                AvsmMockSource.heartbeatInterval.inSeconds,
            'interval_source': 'declared',
          },
        };
      }

      rooms[name] = _RoomView(
        name,
        {
          'clientname': name,
          'contract': 1,
          'presence': {
            'state': presence,
            'last_seen_at': avsmTimestamp(lastSeen),
            'last_heartbeat_at': avsmTimestamp(lastSeen),
            'heartbeat_interval_seconds':
                AvsmMockSource.heartbeatInterval.inSeconds,
            'interval_source': 'declared',
            'offline_after_seconds': AvsmMockSource.offlineAfter.inSeconds,
          },
          'system_power': {
            'state': 'Started',
            'since': avsmTimestamp(programStart),
            'source': 'event',
          },
          'main_source': null,
          'devices': {
            'total': devices.length,
            'connected': connected,
            'disconnected': disconnected,
          },
          'attention_count': attention.length,
          'client_version': 'mock-control/1.0.0',
          'program_start': avsmTimestamp(programStart),
          'status_at': avsmTimestamp(lastSeen),
        },
        devices,
        attention,
      );
    }
    return rooms;
  }

  // ------------------------------------------------------------ helpers

  static Response _json(Object body) => Response.ok(
    jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  static Response _problem(
    int status,
    String code,
    String detail, {
    Map<String, String> headers = const {},
  }) => Response(
    status,
    body: jsonEncode({
      'type': 'about:blank',
      'title': _titles[status] ?? 'Error',
      'status': status,
      'code': code,
      'detail': detail,
    }),
    headers: {'content-type': 'application/problem+json', ...headers},
  );

  static const Map<int, String> _titles = {
    400: 'Bad Request',
    401: 'Unauthorized',
    403: 'Forbidden',
    404: 'Not Found',
    405: 'Method Not Allowed',
    429: 'Too Many Requests',
  };
}
