import 'package:shelf/shelf.dart';

import '../campus/models.dart';
import '../sim/simulation.dart';

/// One fake vendor API, mounted by the server host under [mountPrefix].
///
/// The handler that [build] returns sees request paths relative to the
/// prefix: with prefix `/gve`, a request for `/gve/GVE/api/rooms` reaches the
/// handler as `GVE/api/rooms`.
///
/// The host wraps every source in outage middleware, so a handler never has
/// to simulate its own 503 or timeout: it only runs while the simulation
/// says the source is up.
abstract interface class MockSource {
  /// Display name, for example `GVE`.
  String get name;

  /// The campus source this mock stands in for.
  CampusSource get source;

  /// URL prefix, starting with `/` and without a trailing slash, for example
  /// `/gve`.
  String get mountPrefix;

  /// Fake credentials an adapter should use against this mock, by field name
  /// (for example `username`, `password`, `token`). The values are fake and
  /// printed by the CLI.
  Map<String, String> get fakeCredentials;

  /// Builds the request handler. Called once when the server starts.
  ///
  /// Read device and source state from [sim] on every request so responses
  /// follow the scenario.
  Handler build(Simulation sim);
}
