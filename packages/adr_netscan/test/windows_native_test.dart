@TestOn('windows')
library;

import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_netscan/src/windows/system_directory.dart';
import 'package:test/test.dart';

/// Real calls into the Windows IP Helper API and ping.exe. They touch only
/// this PC (loopback) and one reserved documentation address.
void main() {
  test('WindowsIcmpPinger reaches 127.0.0.1 through FFI', () async {
    final pinger = WindowsIcmpPinger(workers: 2);
    addTearDown(pinger.close);
    final result = await pinger.ping('127.0.0.1');
    expect(result.reachable, isTrue);
    expect(result.ip, '127.0.0.1');
    expect(result.roundTrip, isNotNull);
  });

  test('WindowsIcmpPinger reports no reply for a silent address', () async {
    final pinger = WindowsIcmpPinger(workers: 1);
    addTearDown(pinger.close);
    // 192.0.2.0/24 is reserved for documentation (RFC 5737).
    final result = await pinger.ping(
      '192.0.2.1',
      timeout: const Duration(milliseconds: 300),
    );
    expect(result.reachable, isFalse);
  });

  test('ProcessPinger reaches 127.0.0.1', () async {
    final result = await ProcessPinger().ping('127.0.0.1');
    expect(result.reachable, isTrue);
  });

  test('createSystemPinger picks the ICMP pinger', () async {
    final pinger = createSystemPinger(workers: 1);
    addTearDown(pinger.close);
    expect(pinger, isA<WindowsIcmpPinger>());
  });

  test('WindowsArpResolver never throws', () async {
    final resolver = WindowsArpResolver(workers: 1);
    addTearDown(resolver.close);
    await resolver.resolve('127.0.0.1');
    expect(await resolver.resolve('not an address'), isNull);
  });

  test('WindowsLocalNetworkInfo reads without throwing', () async {
    final local = await const WindowsLocalNetworkInfo().read();
    for (final nic in local.interfaces) {
      expect(nic.address, isNot(startsWith('127.')));
    }
  });

  test('system DLLs and programs are found by full path', () {
    final folder = windowsSystemDirectory();
    expect(folder, isNotNull);
    expect(Directory(folder!).isAbsolute, isTrue);
    expect(File(windowsSystemFile('iphlpapi.dll')!).existsSync(), isTrue);
    expect(File(ProcessPinger.defaultExecutable()).existsSync(), isTrue);
  });
}
