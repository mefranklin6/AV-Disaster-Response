import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../sim/simulation.dart';

/// The development-only control API, mounted at `/_control`.
///
/// - `GET  state`: JSON summary of the simulation.
/// - `GET  scenarios`: every scenario with its steps.
/// - `GET  campus`: the truth model (buildings, rooms, devices; no schedule).
/// - `POST scenario` `{"name": "building-power"}`: start a scenario now.
/// - `POST advance` `{"seconds": 120}`: move simulated time forward.
/// - `POST reset`: back to the start time and the initial scenario.
///
/// These endpoints drive the mock only. They never exist on a real system.
Handler controlApi(Simulation sim) {
  final router = Router(
    notFoundHandler: (_) => _json(404, {'error': 'not found'}),
  );

  router.get('/state', (Request _) => _json(200, sim.stateJson()));

  router.get(
    '/scenarios',
    (Request _) => _json(200, {
      'active': sim.scenario.name,
      'scenarios': [for (final s in sim.scenarios) s.toJson()],
    }),
  );

  router.get('/campus', (Request _) => _json(200, sim.campus.toJson()));

  router.post('/scenario', (Request request) async {
    final body = await _readJson(request);
    final name = body?['name'];
    if (name is! String) {
      return _json(400, {'error': 'body must be {"name": "<scenario>"}'});
    }
    if (!sim.scenarios.any((s) => s.name == name)) {
      return _json(404, {
        'error': 'unknown scenario',
        'scenarios': [for (final s in sim.scenarios) s.name],
      });
    }
    sim.setScenario(name);
    return _json(200, sim.stateJson());
  });

  router.post('/advance', (Request request) async {
    final body = await _readJson(request);
    final seconds = body?['seconds'];
    if (seconds is! num || seconds < 0 || !seconds.isFinite) {
      return _json(400, {'error': 'body must be {"seconds": <number >= 0>}'});
    }
    sim.advance(Duration(milliseconds: (seconds * 1000).round()));
    return _json(200, sim.stateJson());
  });

  router.post('/reset', (Request _) {
    sim.reset();
    return _json(200, sim.stateJson());
  });

  return router.call;
}

Future<Map<String, Object?>?> _readJson(Request request) async {
  final text = await request.readAsString();
  if (text.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Response _json(int status, Object body) => Response(
  status,
  body: const JsonEncoder.withIndent('  ').convert(body),
  headers: {'content-type': 'application/json'},
);
