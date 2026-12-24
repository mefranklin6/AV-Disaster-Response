import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

void main() {
  group('ProcessPinger.parseWindowsOutput', () {
    test('a reply with TTL= is reachable and reads the time', () {
      const output = '''
Pinging 10.20.30.40 with 32 bytes of data:
Reply from 10.20.30.40: bytes=32 time=12ms TTL=63

Ping statistics for 10.20.30.40:
    Packets: Sent = 1, Received = 1, Lost = 0 (0% loss),
''';
      final result = ProcessPinger.parseWindowsOutput('10.20.30.40', output);
      expect(result.reachable, isTrue);
      expect(result.roundTrip, const Duration(milliseconds: 12));
    });

    test('time<1ms reads as zero', () {
      final result = ProcessPinger.parseWindowsOutput(
        '127.0.0.1',
        'Reply from 127.0.0.1: bytes=32 time<1ms TTL=128',
      );
      expect(result.roundTrip, Duration.zero);
    });

    test('works for other display languages', () {
      final result = ProcessPinger.parseWindowsOutput(
        '10.20.30.40',
        'Antwort von 10.20.30.40: Bytes=32 Zeit=7ms TTL=64',
      );
      expect(result.reachable, isTrue);
      expect(result.roundTrip, const Duration(milliseconds: 7));
    });

    test('"Destination host unreachable" is not a reply', () {
      // Windows exits with code 0 here, because a router answered.
      const output = '''
Pinging 10.20.99.9 with 32 bytes of data:
Reply from 10.20.0.1: Destination host unreachable.

Ping statistics for 10.20.99.9:
    Packets: Sent = 1, Received = 1, Lost = 0 (0% loss),
''';
      expect(
        ProcessPinger.parseWindowsOutput('10.20.99.9', output).reachable,
        isFalse,
      );
    });

    test('a TTL= line from another address is not a reply', () {
      // Only a reply line naming the pinged address counts, and a longer
      // address that merely starts with it does not.
      expect(
        ProcessPinger.parseWindowsOutput(
          '10.20.30.4',
          'Reply from 10.20.30.40: bytes=32 time=1ms TTL=64',
        ).reachable,
        isFalse,
      );
      expect(
        ProcessPinger.parseWindowsOutput(
          '10.20.30.4',
          'Reply from 10.20.0.1: bytes=32 time=1ms TTL=255',
        ).reachable,
        isFalse,
      );
      expect(
        ProcessPinger.parseWindowsOutput(
          '10.20.30.4',
          'Reply from 10.20.30.4: bytes=32 time=1ms TTL=64',
        ).reachable,
        isTrue,
      );
    });

    test('reads the time from the reply line only', () {
      const output = '''
Pinging 10.20.30.40 with 32 bytes of data:
Reply from 10.20.30.40: bytes=32 time=12ms TTL=63
Approximate round trip times in milli-seconds:
    Minimum = 12ms, Maximum = 12ms, Average = 12ms
''';
      expect(
        ProcessPinger.parseWindowsOutput('10.20.30.40', output).roundTrip,
        const Duration(milliseconds: 12),
      );
    });

    test('a timeout is not a reply', () {
      expect(
        ProcessPinger.parseWindowsOutput(
          '10.20.99.9',
          'Request timed out.',
        ).reachable,
        isFalse,
      );
    });
  });

  test('runs ping once with the timeout and ignores the exit code', () async {
    final calls = <List<String>>[];
    final pinger = ProcessPinger(
      runner: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(
          1,
          0,
          'Reply from 10.20.0.1: Destination host unreachable.',
          '',
        );
      },
    );
    final result = await pinger.ping(
      '10.20.30.40',
      timeout: const Duration(milliseconds: 750),
    );
    expect(result.reachable, isFalse);
    expect(calls.single, [
      pinger.executable,
      '-n',
      '1',
      '-w',
      '750',
      '10.20.30.40',
    ]);
  });

  test(
    'a missing ping program throws rather than reporting no reply',
    () async {
      final pinger = ProcessPinger(
        runner: (exe, args) async => throw const ProcessException('ping', []),
      );
      await expectLater(
        pinger.ping('10.20.30.40'),
        throwsA(isA<NetscanException>()),
      );
    },
  );

  test('rejects invalid addresses before running anything', () async {
    var ran = false;
    final pinger = ProcessPinger(
      runner: (exe, args) async {
        ran = true;
        return ProcessResult(1, 0, '', '');
      },
    );
    await expectLater(pinger.ping('10.0.0.1 & calc'), throwsArgumentError);
    expect(ran, isFalse);
  });

  test('runs ping.exe from the system folder by full path', () {
    final executable = ProcessPinger.defaultExecutable();
    if (Platform.isWindows) {
      // A bare name would let a ping.exe in the current folder run instead.
      expect(executable, endsWith(r'\PING.EXE'));
      expect(File(executable).isAbsolute, isTrue);
      expect(File(executable).existsSync(), isTrue);
    } else {
      expect(executable, 'ping');
    }
    expect(ProcessPinger(executable: 'custom').executable, 'custom');
  });
}
