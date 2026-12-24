import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:mock_servers/mock_servers.dart';

/// Runs every mock source and the control API on one loopback server.
///
/// For development and demos only. Never deploy it.
Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'port',
      abbr: 'p',
      defaultsTo: '$defaultMockPort',
      help: 'Port on 127.0.0.1 (0 picks a free port).',
    )
    ..addOption('seed', defaultsTo: '42', help: 'Fake campus seed.')
    ..addOption(
      'scenario',
      defaultsTo: 'healthy',
      help: 'Scenario to start with.',
    )
    ..addOption(
      'clock',
      allowed: ['real', 'manual'],
      defaultsTo: 'real',
      help:
          'real: simulated time runs with the wall clock. manual: time moves '
          'only through POST /_control/advance.',
    )
    ..addOption(
      'start',
      help:
          'Simulated start time (local), e.g. 2026-12-23T10:20:00. '
          'Default: now with --clock real, 2026-12-23T10:20:00 with '
          '--clock manual.',
    )
    ..addOption(
      'timeout-delay',
      defaultsTo: '${defaultTimeoutDelay.inSeconds}',
      help: 'Seconds a timed-out source holds each request before HTTP 504.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');

  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    stderr.writeln(parser.usage);
    exitCode = 64;
    return;
  }
  if (args.flag('help')) {
    stdout.writeln('Usage: dart run mock_servers [options]\n');
    stdout.writeln(parser.usage);
    return;
  }

  final port = int.tryParse(args.option('port')!);
  final seed = int.tryParse(args.option('seed')!);
  final timeoutSeconds = int.tryParse(args.option('timeout-delay')!);
  final startText = args.option('start');
  final start = startText == null ? null : DateTime.tryParse(startText);
  if (port == null || port < 0 || port > 65535) {
    return _usageError('--port must be 0-65535', parser);
  }
  if (seed == null) return _usageError('--seed must be an integer', parser);
  if (timeoutSeconds == null || timeoutSeconds < 0) {
    return _usageError('--timeout-delay must be a whole number >= 0', parser);
  }
  if (startText != null && start == null) {
    return _usageError('--start must look like 2026-12-23T10:20:00', parser);
  }

  final MockServersHandle mocks;
  try {
    mocks = await startMockServers(
      seed: seed,
      scenario: args.option('scenario')!,
      clock: SimClockMode.values.byName(args.option('clock')!),
      start: start,
      port: port,
      timeoutDelay: Duration(seconds: timeoutSeconds),
    );
  } on ArgumentError catch (e) {
    return _usageError('--scenario: ${e.message}', parser);
  } on SocketException catch (e) {
    stderr.writeln('Could not listen on 127.0.0.1:$port: ${e.message}');
    exitCode = 1;
    return;
  }

  final sim = mocks.sim;
  final out = StringBuffer()
    ..writeln(
      'AV-Disaster-Response mock servers. FOR DEVELOPMENT ONLY. '
      'NEVER DEPLOY.',
    )
    ..writeln()
    ..writeln(
      'Campus:   ${FakeCampus.campusName} (seed $seed): '
      '${sim.campus.buildings.length} buildings, '
      '${sim.campus.rooms.length} rooms, '
      '${sim.campus.devices.length} devices',
    )
    ..writeln(
      'Clock:    ${sim.clock.mode.name}, starting '
      '${sim.clock.start.toIso8601String()}',
    )
    ..writeln(
      'Scenario: ${sim.scenario.name} '
      '(scenarios: ${sim.scenarios.map((s) => s.name).join(', ')})',
    )
    ..writeln()
    ..writeln('Sources (fake credentials):');
  for (final source in mocks.sources) {
    out.writeln('  ${source.name.padRight(18)} ${mocks.uriFor(source)}');
    for (final e in source.fakeCredentials.entries) {
      out.writeln('      ${e.key.padRight(9)} ${e.value}');
    }
  }
  out
    ..writeln()
    ..writeln('Control:  ${mocks.controlUri}/state')
    ..writeln('          POST ${mocks.controlUri}/scenario {"name": "..."}')
    ..writeln('          POST ${mocks.controlUri}/advance {"seconds": 60}')
    ..writeln('          POST ${mocks.controlUri}/reset')
    ..writeln()
    ..writeln('Press Ctrl+C to stop.');
  stdout.write(out);

  final done = Completer<void>();
  late final StreamSubscription<ProcessSignal> sub;
  sub = ProcessSignal.sigint.watch().listen((_) async {
    await sub.cancel();
    await mocks.close();
    if (!done.isCompleted) done.complete();
  });
  await done.future;
}

void _usageError(String message, ArgParser parser) {
  stderr.writeln(message);
  stderr.writeln(parser.usage);
  exitCode = 64;
}
