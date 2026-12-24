import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Answers for the addresses in [up]; every other address is silent.
final class _FakePinger implements Pinger {
  _FakePinger(this.up);

  final Set<String> up;
  final List<String> pinged = [];

  @override
  Future<PingResult> ping(
    String ip, {
    Duration timeout = Pinger.defaultTimeout,
  }) async {
    pinged.add(ip);
    return up.contains(ip)
        ? PingResult(ip: ip, reachable: true)
        : PingResult.unreachable(ip);
  }

  @override
  Future<void> close() async {}
}

/// An IEEE server in memory: answers each registry file in [files] (by
/// file name) and fails the others as if the network were down. Used
/// through `OuiDownloader(httpClientFactory: ...)`, so no request leaves
/// the test.
final class FakeIeee implements HttpClient {
  /// Creates the server.
  FakeIeee(this.files);

  /// Body by registry file name, such as `oui.csv`.
  final Map<String, String> files;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final body = files[url.pathSegments.last];
    if (body == null) throw const SocketException('No network in tests');
    return _FakeRequest(utf8.encode(body));
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this._body);

  final List<int> _body;

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async => _FakeResponse(_body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeResponse(this._body);

  final List<int> _body;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _body.length;

  @override
  HttpHeaders get headers => _NoHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(_body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _NoHeaders implements HttpHeaders {
  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const subnet = SubnetSpec(cidr: '10.9.0.0/29', label: 'Test');
  late Directory ouiDir;

  setUp(() => ouiDir = Directory.systemTemp.createTempSync('adr_scan_test'));
  tearDown(() => ouiDir.deleteSync(recursive: true));

  Future<(ScanService, _FakePinger, MemoryLocalStore, ConfigService)> make(
    Set<String> up, {
    String? sweepRefusal,
  }) async {
    final pinger = _FakePinger(up);
    final (store, config) = await configured(testCampus());
    final service = ScanService(
      store: store,
      config: config,
      ouiDirectory: ouiDir,
      sweeper: (oui) =>
          SubnetSweeper(pinger: pinger, oui: oui, sleep: (_) async {}),
      sweepRefusal: sweepRefusal,
    );
    return (service, pinger, store, config);
  }

  Future<SweepOutcome> sweep(ScanService service) async {
    final job = service.startSweep(subnets: const [subnet]);
    final outcome = await job.result;
    // Let the service's own listener record the outcome.
    await Future<void>.delayed(Duration.zero);
    return outcome;
  }

  test('a sweep reports progress, then its results', () async {
    final (service, _, _, _) = await make({'10.9.0.1', '10.9.0.2'});
    final statuses = <ScanStatus>[];
    service.statuses.listen(statuses.add);
    await sweep(service);
    expect(statuses.first.running, isTrue);
    expect(service.status.running, isFalse);
    expect(
      {for (final r in service.lastResults) r.ip},
      {'10.9.0.1', '10.9.0.2'},
    );
    await service.dispose();
  });

  test('only one sweep runs at a time', () async {
    final (service, _, _, _) = await make({'10.9.0.1'});
    final job = service.startSweep(subnets: const [subnet]);
    expect(() => service.startSweep(subnets: const [subnet]), throwsStateError);
    await job.result;
    await service.dispose();
  });

  test('baseline: create, diff, merge, retire, versions', () async {
    final (service, pinger, store, config) = await make({
      '10.9.0.1',
      '10.9.0.2',
    });
    await sweep(service);
    final base = await service.createBaseline(id: 'b1', label: 'Fall');
    expect(base.entries, hasLength(2));
    expect(config.current.baselines.single.id, 'b1');

    // .2 goes quiet and .3 appears.
    pinger.up
      ..remove('10.9.0.2')
      ..add('10.9.0.3');
    await sweep(service);
    final diff = service.diff('b1');
    expect([for (final h in diff.newHosts) h.ip], ['10.9.0.3']);
    expect([for (final e in diff.missingHosts) e.ip], ['10.9.0.2']);

    final merged = await service.merge('b1', acceptNew: {'10.9.0.3'});
    expect(merged.entryFor('10.9.0.3'), isNotNull);
    final retired = await service.retire('b1', ['10.9.0.2']);
    expect(retired.entryFor('10.9.0.2')!.retired, isTrue);

    final versions = await service.versions('b1');
    expect(versions.length, greaterThanOrEqualTo(3));
    expect(config.current.baselines.single.version, versions.last.version);
    expect(await store.loadBaselineVersions('b1'), hasLength(versions.length));

    await service.deleteBaseline('b1');
    expect(config.current.baselines, isEmpty);
    expect(await store.loadBaselineVersions('b1'), isEmpty);
    await service.dispose();
  });

  test('a refused sweep sends nothing', () async {
    final (service, pinger, _, _) = await make({
      '10.9.0.1',
    }, sweepRefusal: 'Demo mode does not sweep networks.');
    expect(
      () => service.startSweep(subnets: const [subnet]),
      throwsA(isA<SweepRefusedException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(pinger.pinged, isEmpty);
    await service.dispose();
  });

  test('a missing vendor list loads as empty', () async {
    final (service, _, _, _) = await make({});
    final oui = await service.loadOui();
    expect(oui.isEmpty, isTrue);
    await service.dispose();
  });

  group('saveBaseline', () {
    test('replaces a baseline in place and keeps the order', () async {
      final (service, _, _, config) = await make({'10.9.0.1'});
      await sweep(service);
      await service.createBaseline(id: 'first');
      await service.createBaseline(id: 'second');
      expect(
        [for (final b in config.current.baselines) b.id],
        ['first', 'second'],
      );
      // A change to the first baseline must not move it behind the second:
      // a ping source with no baselineId watches the first one.
      await service.retire('first', ['10.9.0.1']);
      await service.merge('first');
      expect(
        [for (final b in config.current.baselines) b.id],
        ['first', 'second'],
      );
      expect(config.current.baselines.first.version, 3);
      await service.dispose();
    });
  });

  test('a baseline records the subnets the sweep finished', () async {
    final (service, _, _, config) = await make({'10.9.0.1'});
    // The configuration has other subnets (or none) than the one swept.
    expect(config.current.subnets, isNot([subnet]));
    await sweep(service);
    final base = await service.createBaseline(id: 'b');
    expect(base.subnets, [subnet]);
    await service.dispose();
  });

  group('diff scope', () {
    const other = SubnetSpec(cidr: '10.9.1.0/29', label: 'Other');

    test(
      'hosts in subnets the last sweep did not cover are not missing',
      () async {
        final (service, pinger, _, _) = await make({'10.9.0.1', '10.9.1.1'});
        final job = service.startSweep(subnets: const [subnet, other]);
        await job.result;
        await Future<void>.delayed(Duration.zero);
        await service.createBaseline(id: 'b', subnets: const [subnet, other]);

        // The next sweep covers only the first subnet; both hosts are quiet.
        pinger.up.clear();
        await sweep(service);
        final diff = service.diff('b');
        expect([for (final e in diff.missingHosts) e.ip], ['10.9.0.1']);
        expect(service.status.outcome!.sweptSubnets, [subnet]);
        await service.dispose();
      },
    );

    test('a cancelled sweep reports only the subnets it finished', () async {
      final (service, pinger, _, _) = await make({'10.9.0.1', '10.9.1.1'});
      final job = service.startSweep(subnets: const [subnet, other]);
      await job.result;
      await Future<void>.delayed(Duration.zero);
      await service.createBaseline(id: 'b', subnets: const [subnet, other]);

      pinger.up.clear();
      final again = service.startSweep(
        subnets: const [subnet, other],
        options: const SweepOptions(concurrency: 1, packetsPerSecond: 0),
      );
      again.progress.listen((p) {
        if (p.phase == SweepPhase.pinging && p.done == 6) again.cancel();
      });
      await again.result;
      await Future<void>.delayed(Duration.zero);
      expect(service.status.outcome!.cancelled, isTrue);
      expect(
        [for (final e in service.diff('b').missingHosts) e.ip],
        ['10.9.0.1'],
      );
      await service.dispose();
    });

    test('with no finished sweep, no host is missing', () async {
      final (service, _, _, _) = await make({'10.9.0.1'});
      await sweep(service);
      await service.createBaseline(id: 'b');
      final running = service.startSweep(subnets: const [subnet]);
      expect(service.diff('b').missingHosts, isEmpty);
      await running.result;
      await service.dispose();
    });
  });

  test('coverage ignores NetDisco and ping, counts other sources', () async {
    final (service, _, _, _) = await make({'10.9.0.1', '10.9.0.2'});
    await sweep(service);
    await service.createBaseline(id: 'b');
    DeviceIdentity identity(String source, SourceKind kind, String ip) =>
        DeviceIdentity(sourceId: source, kind: kind, nativeId: ip, ip: ip);
    final marked = await service.markCoverage('b', [
      identity('gve', SourceKind.gve, '10.9.0.1'),
      identity('nd', SourceKind.netdisco, '10.9.0.2'),
      identity('ping', SourceKind.ping, '10.9.0.2'),
    ]);
    expect(marked.entryFor('10.9.0.1')!.coveredBySourceIds, {'gve'});
    expect(marked.entryFor('10.9.0.2')!.coveredBySourceIds, isEmpty);
    await service.dispose();
  });

  group('sign-off', () {
    test(
      'is kept as ISO-8601 UTC under network/scanSignOffConfirmedAt',
      () async {
        final (service, _, store, _) = await make({});
        expect(await service.loadScanSignOff(), isNull);
        final at = DateTime.utc(2026, 12, 23, 14, 5);
        await service.saveScanSignOff(at);
        expect(
          (await store.loadPreferences('network'))!['scanSignOffConfirmedAt'],
          '2026-12-23T14:05:00.000Z',
        );
        expect(await service.loadScanSignOff(), at);
        await service.saveScanSignOff(null);
        expect(await service.loadScanSignOff(), isNull);
        await service.dispose();
      },
    );

    test('a value saved by the earlier page carries over', () async {
      final (service, _, store, _) = await make({});
      await store.savePreferences('network', {
        'scanSignOffConfirmedAt': '2026-12-01T09:00:00.000Z',
      });
      expect(await service.loadScanSignOff(), DateTime.utc(2026, 12, 1, 9));
      await service.dispose();
    });
  });

  group('vendor list files', () {
    const maL =
        'Registry,Assignment,Organization Name,Organization Address\n'
        'MA-L,00005A,Example Displays,1 Main St\n'
        'MA-L,0005A6,"Sample AV Systems, Ltd.",2 Main St\n';
    const maS =
        'Registry,Assignment,Organization Name,Organization Address\n'
        'MA-S,70B3D5001,Example Sensors,3 Main St\n';

    late Directory inbox;
    setUp(() => inbox = Directory.systemTemp.createTempSync('adr_oui_in'));
    tearDown(() => inbox.deleteSync(recursive: true));

    String write(String name, Object content) {
      final file = File('${inbox.path}${Platform.pathSeparator}$name');
      if (content is String) {
        file.writeAsStringSync(content);
      } else {
        file.writeAsBytesSync(content as List<int>);
      }
      return file.path;
    }

    test('import saves each registry under its own file name', () async {
      final (service, _, _, _) = await make({});
      final a = await service.importOuiFile(write('download.csv', maL));
      expect(a, const OuiImport(fileName: 'oui.csv', entries: 2));
      final b = await service.importOuiFile(write('small.csv', maS));
      expect(b, const OuiImport(fileName: 'oui36.csv', entries: 1));
      expect(File(service.ouiFiles['oui.csv']!).readAsStringSync(), maL);
      expect(File(service.ouiFiles['oui36.csv']!).readAsStringSync(), maS);
      expect(service.oui.length, 3);
      expect(
        service.oui.lookup('00:05:A6:12:34:56'),
        'Sample AV Systems, Ltd.',
      );
      await service.dispose();
    });

    test('import refuses bad files and keeps the saved one', () async {
      final (service, _, _, _) = await make({});
      await service.importOuiFile(write('good.csv', maL));
      Future<String> refusal(String path) async {
        try {
          await service.importOuiFile(path);
        } on FormatException catch (e) {
          return e.message;
        }
        fail('$path was accepted');
      }

      expect(
        await refusal(
          write('empty.csv', 'Registry,Assignment,Organization Name\n'),
        ),
        'The file has no vendor entries.',
      );
      expect(
        await refusal(write('notes.csv', 'name,room\nA,B\n')),
        contains('header row is missing'),
      );
      expect(
        await refusal(write('latin1.csv', [0x52, 0xE9, 0xFF, 0x0A])),
        'The file is not UTF-8 text.',
      );
      expect(
        await refusal(
          write(
            'cid.csv',
            'Registry,Assignment,Organization Name\nCID,ABCDEF,X\n',
          ),
        ),
        anyOf(
          'The file has no vendor entries.',
          contains('MA-L, MA-M, MA-S or IAB'),
        ),
      );
      expect(
        await refusal('${inbox.path}${Platform.pathSeparator}missing.csv'),
        'The file could not be read.',
      );
      final big = File('${inbox.path}${Platform.pathSeparator}big.csv');
      final raf = big.openSync(mode: FileMode.write)
        ..setPositionSync(ScanService.maxOuiFileBytes)
        ..writeByteSync(0x0A);
      raf.closeSync();
      expect(await refusal(big.path), contains('larger than 32 MB'));

      expect(File(service.ouiFiles['oui.csv']!).readAsStringSync(), maL);
      expect(service.oui.length, 2);
      await service.dispose();
    });

    test(
      'says whether the list was downloaded or loaded from a file',
      () async {
        final (store, config) = await configured(testCampus());
        final service = ScanService(
          store: store,
          config: config,
          ouiDirectory: ouiDir,
          downloader: OuiDownloader(
            httpClientFactory: () =>
                FakeIeee({'oui.csv': maL, 'oui36.csv': maS}),
          ),
        );
        expect(await service.ouiSavedAt(), isNull);

        // Two registries answer; the other two fail but do not stop them.
        expect(await service.downloadAllOui(), ['mam.csv', 'iab.csv']);
        expect(service.oui.length, 3);
        expect((await service.ouiSavedAt())!.origin, OuiOrigin.downloaded);

        await service.importOuiFile(write('download.csv', maL));
        expect((await service.ouiSavedAt())!.origin, OuiOrigin.file);
        await service.dispose();
      },
    );

    test('a file saved some other way has an unknown origin', () async {
      final (service, _, _, _) = await make({});
      File(service.ouiFiles['oui.csv']!)
        ..createSync(recursive: true)
        ..writeAsStringSync(maL);
      final saved = await service.ouiSavedAt();
      expect(saved!.origin, OuiOrigin.unknown);
      await service.dispose();
    });

    test('download all tries every registry and lists the failures', () async {
      final (store, config) = await configured(testCampus());
      final service = ScanService(
        store: store,
        config: config,
        ouiDirectory: ouiDir,
        downloader: OuiDownloader(httpClientFactory: () => FakeIeee({})),
      );
      expect(await service.downloadAllOui(), [
        'oui.csv',
        'mam.csv',
        'oui36.csv',
        'iab.csv',
      ]);
      expect(await service.ouiSavedAt(), isNull);
      expect(await store.loadPreferences('network'), isNull);
      await service.dispose();
    });
  });
}
