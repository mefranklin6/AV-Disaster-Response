import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;

import 'campus/fake_campus.dart';
import 'server/mock_source.dart';
import 'server/server_host.dart';
import 'sim/sim_clock.dart';
import 'sim/simulation.dart';
import 'sources/all_sources.dart';

/// Default simulated start time with a manual clock: a weekday
/// mid-morning, 2026-12-23 10:20. Tests rely on it staying fixed.
final defaultSimStart = DateTime(2026, 12, 23, 10, 20);

/// The simulated start time used when none is given.
///
/// - [SimClockMode.manual]: [defaultSimStart], so tests are repeatable.
/// - [SimClockMode.real]: the current local time to the second, read from
///   [now] (the wall clock by default). The class schedule is laid out
///   around the start, so a demo on any day lines up with the app's
///   clock.
DateTime defaultStartFor(SimClockMode mode, {DateTime Function()? now}) {
  switch (mode) {
    case SimClockMode.manual:
      return defaultSimStart;
    case SimClockMode.real:
      final t = (now ?? DateTime.now)();
      return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
  }
}

/// A running mock server host, returned by [startMockServers].
final class MockServersHandle {
  MockServersHandle._(this.server, this.sim, this.sources)
    : baseUri = Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
      );

  /// The underlying HTTP server. It is bound to loopback only.
  final HttpServer server;

  /// The simulation the mocks report on. Tests can drive it directly
  /// (`sim.advance`, `sim.setScenario`) or through the control API.
  final Simulation sim;

  /// The mounted sources.
  final List<MockSource> sources;

  /// Base URI, for example `http://127.0.0.1:8700`.
  final Uri baseUri;

  /// Base URI of [source], for example `http://127.0.0.1:8700/gve`.
  Uri uriFor(MockSource source) => baseUri.replace(path: source.mountPrefix);

  /// Base URI of the control API.
  Uri get controlUri => baseUri.replace(path: '/_control');

  /// Stops the server and the simulation.
  Future<void> close() async {
    await server.close(force: true);
    await sim.close();
  }
}

/// Starts every mock source and the control API on one loopback server.
///
/// - [seed] picks the fake campus; the same seed gives the same campus.
/// - [scenario] is the scenario to start with (see `builtInScenarios`).
/// - [clock] is [SimClockMode.manual] by default, so tests move time with
///   `sim.advance`.
/// - [start] is the simulated start time. Without it, [defaultStartFor]
///   picks [defaultSimStart] for a manual clock and the current local
///   time for a real one.
/// - [port] 0 picks a free port.
/// - [timeoutDelay] is how long a timed-out source holds requests.
/// - [sources] defaults to [allMockSources].
Future<MockServersHandle> startMockServers({
  int seed = 42,
  String scenario = 'healthy',
  SimClockMode clock = SimClockMode.manual,
  DateTime? start,
  int port = 0,
  Duration timeoutDelay = defaultTimeoutDelay,
  List<MockSource>? sources,
}) async {
  final startAt = start ?? defaultStartFor(clock);
  final campus = FakeCampus.generate(seed: seed, now: startAt);
  final sim = Simulation(
    campus: campus,
    clock: SimClock(clock, startAt),
    scenario: scenario,
  );
  final mounted = sources ?? allMockSources();
  final handler = buildMockHandler(sim, mounted, timeoutDelay: timeoutDelay);
  final HttpServer server;
  try {
    server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, port);
  } catch (_) {
    await sim.close();
    rethrow;
  }
  return MockServersHandle._(server, sim, mounted);
}
