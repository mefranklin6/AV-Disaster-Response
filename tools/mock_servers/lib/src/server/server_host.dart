import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../campus/fake_campus.dart';
import '../campus/models.dart';
import '../sim/scenario.dart';
import '../sim/simulation.dart';
import 'control_api.dart';
import 'mock_source.dart';

/// Default port of the mock server host.
const defaultMockPort = 8700;

/// How long a source in [SourceStatus.timeout] holds a request before
/// answering 504.
const defaultTimeoutDelay = Duration(seconds: 30);

/// Builds the single handler that serves every mock source under its
/// prefix, plus the control API under `/_control`.
///
/// Each source is wrapped in [sourceOutageMiddleware], so scenarios that take
/// a source down work without the source's own code knowing.
Handler buildMockHandler(
  Simulation sim,
  List<MockSource> sources, {
  Duration timeoutDelay = defaultTimeoutDelay,
}) {
  final router = Router(notFoundHandler: (_) => Response.notFound('Not found'));
  router.get('/', (Request _) => _index(sim, sources));
  router.mount('/_control', controlApi(sim));
  final seen = <String>{};
  for (final source in sources) {
    final prefix = source.mountPrefix;
    if (!prefix.startsWith('/') || prefix.endsWith('/') || prefix == '/') {
      throw ArgumentError.value(
        prefix,
        '${source.name}.mountPrefix',
        'must start with "/" and not end with "/"',
      );
    }
    if (prefix == '/_control' || !seen.add(prefix)) {
      throw ArgumentError.value(prefix, 'mountPrefix', 'is already in use');
    }
    final handler = const Pipeline()
        .addMiddleware(sourceOutageMiddleware(sim, source.source, timeoutDelay))
        .addHandler(source.build(sim));
    router.mount(prefix, handler);
  }
  return router.call;
}

/// Middleware that answers for a source the simulation has taken down:
/// HTTP 503 while it is [SourceStatus.unavailable], and HTTP 504 after
/// [timeoutDelay] while it is [SourceStatus.timeout].
Middleware sourceOutageMiddleware(
  Simulation sim,
  CampusSource source,
  Duration timeoutDelay,
) =>
    (inner) => (request) async {
      switch (sim.sourceStatus(source)) {
        case SourceStatus.up:
          return inner(request);
        case SourceStatus.unavailable:
          return Response(
            503,
            body: 'Service Unavailable',
            headers: {'content-type': 'text/plain', 'retry-after': '60'},
          );
        case SourceStatus.timeout:
          await Future<void>.delayed(timeoutDelay);
          return Response(
            504,
            body: 'Gateway Timeout',
            headers: {'content-type': 'text/plain'},
          );
      }
    };

Response _index(Simulation sim, List<MockSource> sources) => Response.ok(
  const JsonEncoder.withIndent('  ').convert({
    'warning': 'Mock servers for development and tests only. Never deploy.',
    'campus': FakeCampus.campusName,
    'sources': [
      for (final s in sources) {'name': s.name, 'prefix': s.mountPrefix},
    ],
    'control': '/_control/state',
  }),
  headers: {'content-type': 'application/json'},
);
