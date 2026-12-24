import 'dart:async';
import 'dart:io';

import '../errors.dart';
import '../windows/system_directory.dart';
import 'pinger.dart';

/// Runs an external program and returns its result; matches
/// [Process.run]'s shape so tests can substitute a fake.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// A [Pinger] that runs the Windows `ping` command once per host.
///
/// This is the fallback when the ICMP API cannot be loaded. It is slower
/// than `WindowsIcmpPinger` (one process per ping) but needs nothing beyond
/// the system `ping.exe`.
///
/// A reply counts only when a line of the output contains `TTL=` and the
/// pinged address. Windows `ping` exits with code 0 for "Destination host
/// unreachable" replies from a router, so the exit code alone is not
/// trusted. The `TTL=` marker and the address are printed on the reply
/// line in every Windows display language.
final class ProcessPinger implements Pinger {
  /// Creates a pinger. [runner] defaults to [Process.run]; [executable]
  /// defaults to [defaultExecutable].
  ProcessPinger({ProcessRunner? runner, String? executable})
    : _runner = runner ?? _defaultRunner,
      executable = executable ?? defaultExecutable();

  /// The full path of `PING.EXE` in the Windows system folder, or `ping`
  /// when that folder cannot be read.
  ///
  /// The full path matters: run by bare name, Windows looks in the
  /// application folder and the current folder before the system folder,
  /// so a planted `ping.exe` there would run instead.
  static String defaultExecutable() => windowsSystemFile('PING.EXE') ?? 'ping';

  static Future<ProcessResult> _defaultRunner(
    String executable,
    List<String> arguments,
  ) => Process.run(executable, arguments);

  final ProcessRunner _runner;

  /// The ping program to run.
  final String executable;

  bool _closed = false;

  static final RegExp _ttl = RegExp('TTL=', caseSensitive: false);
  static final RegExp _time = RegExp(
    r'([=<])\s*(\d+)\s*ms\b[^\r\n]*TTL=',
    caseSensitive: false,
  );
  static final RegExp _lines = RegExp(r'\r?\n');

  /// The Windows `ping` arguments for one echo request to [ip] with
  /// [timeout].
  static List<String> windowsArguments(String ip, Duration timeout) => [
    '-n',
    '1',
    '-w',
    '${timeout.inMilliseconds.clamp(1, 60000)}',
    ip,
  ];

  /// Reads Windows `ping` output for [ip]. A reply needs a line holding
  /// both `TTL=` and [ip] (as a whole address, so `10.0.0.4` does not
  /// match `10.0.0.40`); the round trip is read from `time=12ms` or
  /// `time<1ms` on that line when present (`time<1ms` reads as zero).
  static PingResult parseWindowsOutput(String ip, String output) {
    final address = RegExp('(?<![0-9.])${RegExp.escape(ip)}(?![0-9]|\\.[0-9])');
    final line = output
        .split(_lines)
        .where((l) => _ttl.hasMatch(l) && address.hasMatch(l))
        .firstOrNull;
    if (line == null) return PingResult.unreachable(ip);
    final time = _time.firstMatch(line);
    return PingResult(
      ip: ip,
      reachable: true,
      roundTrip: time == null
          ? null
          // `time<1ms` means under a millisecond.
          : time.group(1) == '<'
          ? Duration.zero
          : Duration(milliseconds: int.parse(time.group(2)!)),
    );
  }

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    if (_closed) throw StateError('ProcessPinger is closed.');
    final address = requireIpv4(ip);
    try {
      final result = await _runner(
        executable,
        windowsArguments(address, timeout),
      ).timeout(timeout + const Duration(seconds: 5));
      return parseWindowsOutput(address, '${result.stdout}');
    } on TimeoutException {
      return PingResult.unreachable(address);
    } on ProcessException {
      // A missing ping program must not look like every host being down.
      throw NetscanException('The ping program could not be started.');
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}
