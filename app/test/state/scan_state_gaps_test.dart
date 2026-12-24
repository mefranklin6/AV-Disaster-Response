// ScanState: the MAC lookup each sweep uses, the sweep settings it keeps
// and saves, and the comparison rows ignored per baseline.

import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/data/local_store.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:av_disaster_response/state/scan_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

final class _Pinger implements Pinger {
  _Pinger(this.up);

  final Set<String> up;

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async => up.contains(ip)
      ? PingResult(ip: ip, reachable: true)
      : PingResult.unreachable(ip);

  @override
  Future<void> close() async {}
}

final class _Netdisco implements RemoteMacLookup {
  final List<List<String>> asked = [];

  @override
  String get name => 'Campus NetDisco';

  @override
  int get batchSize => 64;

  @override
  Future<Map<String, String>> lookup(List<String> ips) async {
    asked.add([...ips]);
    return {for (final ip in ips) ip: 'AA:BB:CC:00:00:01'};
  }
}

/// A store whose preferences cannot be read or written. Only the calls
/// these tests make are supported.
final class _BrokenPrefs implements LocalStore {
  final MemoryLocalStore _inner = MemoryLocalStore();

  @override
  Future<AppConfig?> loadConfig() => _inner.loadConfig();

  @override
  Future<void> saveConfig(AppConfig config) => _inner.saveConfig(config);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Map<String, Object?>?> loadPreferences(String key) async =>
      throw const FileSystemException('locked');

  @override
  Future<void> savePreferences(String key, Map<String, Object?> values) async =>
      throw const FileSystemException('locked');
}

/// A memory store that counts preference writes. Only the calls these
/// tests make are supported.
final class _CountingStore implements LocalStore {
  final MemoryLocalStore _inner = MemoryLocalStore();
  int writes = 0;

  @override
  Future<AppConfig?> loadConfig() => _inner.loadConfig();

  @override
  Future<void> saveConfig(AppConfig config) => _inner.saveConfig(config);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Map<String, Object?>?> loadPreferences(String key) =>
      _inner.loadPreferences(key);

  @override
  Future<void> savePreferences(String key, Map<String, Object?> values) {
    writes++;
    return _inner.savePreferences(key, values);
  }
}

void main() {
  const subnet = SubnetSpec(cidr: '10.9.0.0/30', label: 'Test');

  Future<(ScanState, ScanService, LocalStore)> make({
    RemoteMacLookupFinder? remoteMacs,
    LocalStore? store,
  }) async {
    final memory = store ?? MemoryLocalStore();
    final config = ConfigService(memory);
    await config.save(testCampus(), force: true);
    final scan = ScanService(
      store: memory,
      config: config,
      ouiDirectory: Directory('adr_scan_state_gaps_unused'),
      sweeper: (oui) =>
          SubnetSweeper(pinger: _Pinger({'10.9.0.1'}), sleep: (_) async {}),
    );
    addTearDown(scan.dispose);
    final state = ScanState(scan: scan, config: config, remoteMacs: remoteMacs);
    addTearDown(state.dispose);
    return (state, scan, memory);
  }

  Future<void> sweepDone(ScanState state) async {
    for (var i = 0; i < 100 && state.running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('MAC lookup for sweeps', () {
    test('without a monitor or finder, NetDisco is not set up', () async {
      final (state, _, _) = await make();
      expect(state.remoteMacLookup(), isNull);
      expect(state.startSweep(subnets: const [subnet]), isTrue);
      await sweepDone(state);
      expect(
        state.status.outcome!.remoteMacs!.state,
        RemoteMacState.notConfigured,
      );
    });

    test('a sweep asks the lookup found when it starts', () async {
      final netdisco = _Netdisco();
      var calls = 0;
      final (state, _, _) = await make(
        remoteMacs: () {
          calls++;
          return netdisco;
        },
      );
      expect(state.startSweep(subnets: const [subnet]), isTrue);
      await sweepDone(state);
      expect(calls, 1);
      expect(netdisco.asked, [
        ['10.9.0.1'],
      ]);
      final outcome = state.status.outcome!;
      expect(outcome.remoteMacs!.source, 'Campus NetDisco');
      expect(outcome.results.single.mac, 'AA:BB:CC:00:00:01');
    });
  });

  group('sweep settings', () {
    test('load once, then save and keep the values', () async {
      final (state, scan, _) = await make();
      expect(state.sweepSettings, isNull);
      expect(await state.loadSweepSettings(), const SweepSettings());
      expect(state.sweepSettings, const SweepSettings());

      await state.saveSweepSettings(
        const SweepSettings(rate: 10, concurrency: 4),
      );
      expect(
        state.sweepSettings,
        const SweepSettings(rate: 10, concurrency: 4),
      );
      expect(
        await scan.loadSweepSettings(),
        const SweepSettings(rate: 10, concurrency: 4),
      );
      expect(
        () => state.saveSweepSettings(const SweepSettings(rate: 0)),
        throwsArgumentError,
      );
      expect(
        state.sweepSettings,
        const SweepSettings(rate: 10, concurrency: 4),
      );
    });

    test('a store that cannot be read gives the defaults', () async {
      final (state, _, _) = await make(store: _BrokenPrefs());
      expect(await state.loadSweepSettings(), const SweepSettings());
    });

    test('a failed save is tried again with the same values', () async {
      final (state, _, _) = await make(store: _BrokenPrefs());
      const settings = SweepSettings(rate: 10, concurrency: 4);
      await expectLater(
        state.saveSweepSettings(settings),
        throwsA(isA<FileSystemException>()),
      );
      // Still not saved, so the screen must keep saying so.
      await expectLater(
        state.saveSweepSettings(settings),
        throwsA(isA<FileSystemException>()),
      );
      expect(state.sweepSettings, settings);
    });

    test('values already saved are not written again; a change and a '
        'change back both reach the store', () async {
      final store = _CountingStore();
      final (state, scan, _) = await make(store: store);
      await state.loadSweepSettings();
      await state.saveSweepSettings(const SweepSettings());
      expect(store.writes, 0);

      await Future.wait([
        state.saveSweepSettings(const SweepSettings(rate: 10)),
        state.saveSweepSettings(const SweepSettings()),
      ]);
      expect(store.writes, 2);
      expect(await scan.loadSweepSettings(), const SweepSettings());
    });
  });

  group('ignored rows', () {
    test('ignore, stop ignoring, saved and notified', () async {
      final (state, scan, _) = await make();
      var notified = 0;
      state.addListener(() => notified++);
      expect(state.ignoredRows('b'), isEmpty);
      await state.loadIgnoredRows();
      expect(state.ignoredRowsLoaded, isTrue);

      await state.ignoreRow('b', 'missing:10.9.0.2');
      await state.ignoreRow('b', 'new:10.9.0.3');
      expect(state.ignoredRows('b'), {'missing:10.9.0.2', 'new:10.9.0.3'});
      expect(identical(state.ignoredRows('b'), state.ignoredRows('b')), isTrue);
      expect((await scan.loadIgnoredRows())['b'], {
        'missing:10.9.0.2',
        'new:10.9.0.3',
      });

      await state.unignoreRows('b', ['new:10.9.0.3']);
      expect(state.ignoredRows('b'), {'missing:10.9.0.2'});
      expect(notified, greaterThanOrEqualTo(4));
    });

    test('a new state over the same store sees them', () async {
      final store = MemoryLocalStore();
      final (first, _, _) = await make(store: store);
      await first.ignoreRow('b', 'missing:10.9.0.2');
      final (second, _, _) = await make(store: store);
      await second.loadIgnoredRows();
      expect(second.ignoredRows('b'), {'missing:10.9.0.2'});
    });

    test('rows ignored at once, or before the saved ones load, are all '
        'kept', () async {
      final store = MemoryLocalStore();
      final (first, _, _) = await make(store: store);
      await first.ignoreRow('b', 'missing:10.9.0.2');

      // A new state that has not loaded the saved rows yet.
      final (second, scan, _) = await make(store: store);
      await Future.wait([
        second.ignoreRow('b', 'new:10.9.0.3'),
        second.ignoreRow('b', 'new:10.9.0.4'),
      ]);
      const all = {'missing:10.9.0.2', 'new:10.9.0.3', 'new:10.9.0.4'};
      expect(second.ignoredRows('b'), all);
      expect((await scan.loadIgnoredRows())['b'], all);

      await Future.wait([
        second.unignoreRows('b', ['new:10.9.0.3']),
        second.ignoreRow('b', 'new:10.9.0.5'),
      ]);
      const after = {'missing:10.9.0.2', 'new:10.9.0.4', 'new:10.9.0.5'};
      expect(second.ignoredRows('b'), after);
      expect((await scan.loadIgnoredRows())['b'], after);
    });

    test('memory keeps the same newest rows the store keeps', () async {
      final (state, scan, _) = await make();
      final keys = [
        for (var n = 0; n < ScanService.maxIgnoredRows; n++) 'new:$n',
      ];
      await scan.saveIgnoredRows('b', keys.toSet());
      await state.ignoreRow('b', 'new:latest');
      final kept = state.ignoredRows('b');
      expect(kept, hasLength(ScanService.maxIgnoredRows));
      expect(kept, isNot(contains('new:0')));
      expect(kept, contains('new:latest'));
      expect((await scan.loadIgnoredRows())['b'], kept);
    });

    test('deleting the baseline drops them', () async {
      final (state, scan, _) = await make();
      expect(state.startSweep(subnets: const [subnet]), isTrue);
      await sweepDone(state);
      await state.createBaseline(id: 'b');
      await state.ignoreRow('b', 'missing:10.9.0.2');
      await state.deleteBaseline('b');
      expect(state.ignoredRows('b'), isEmpty);
      expect(await scan.loadIgnoredRows(), isEmpty);
    });

    test('a store that cannot be read ignores nothing; a failed save '
        'changes nothing', () async {
      final (state, _, _) = await make(store: _BrokenPrefs());
      await state.loadIgnoredRows();
      expect(state.ignoredRowsLoaded, isTrue);
      await expectLater(
        state.ignoreRow('b', 'new:10.9.0.3'),
        throwsA(isA<FileSystemException>()),
      );
      expect(state.ignoredRows('b'), isEmpty);
    });
  });
}
