/// Fake vendor APIs and a scenario simulator for a fictional campus.
///
/// For development, tests and demos only. Never deploy it.
///
/// ```dart
/// final mocks = await startMockServers(scenario: 'building-power');
/// mocks.sim.advance(const Duration(minutes: 3));
/// // point an adapter at mocks.uriFor(const GveMockSource()) ...
/// await mocks.close();
/// ```
library;

export 'src/campus/fake_campus.dart' show FakeCampus;
export 'src/campus/geo.dart';
export 'src/campus/models.dart';
export 'src/campus/naming.dart';
export 'src/mock_servers_api.dart';
export 'src/schedule_files.dart';
export 'src/server/control_api.dart';
export 'src/server/mock_source.dart';
export 'src/server/server_host.dart';
export 'src/sim/builtin_scenarios.dart';
export 'src/sim/device_selector.dart';
export 'src/sim/scenario.dart';
export 'src/sim/sim_clock.dart';
export 'src/sim/simulation.dart';
export 'src/sources/all_sources.dart';
export 'src/sources/astra.dart';
export 'src/sources/avsm.dart';
export 'src/sources/gve.dart';
export 'src/sources/netdisco.dart';
