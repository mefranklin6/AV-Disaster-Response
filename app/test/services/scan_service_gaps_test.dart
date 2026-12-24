// ScanService: MAC addresses from NetDisco for hosts ARP cannot resolve,
// saved sweep settings, saved ignored comparison rows and conditional
// vendor list downloads with saved ETags.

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

/// NetDisco for sweeps: answers from [macs], or throws [fail].
final class _Netdisco implements RemoteMacLookup {
  _Netdisco(this.macs);

  final Map<String, String> macs;
  final List<List<String>> asked = [];
  Object? fail;

  @override
  String get name => 'NetDisco';

  @override
  int get batchSize => 64;

  @override
  Future<Map<String, String>> lookup(List<String> ips) async {
    asked.add([...ips]);
    if (fail case final error?) throw error;
    return {for (final ip in ips) ip: ?macs[ip]};
  }
}

/// An IEEE server in memory that supports conditional GETs: each file in
/// [files] has an ETag, and a request whose `If-None-Match` matches it
/// gets HTTP 304. Records the `If-None-Match` sent for each file.
final class _EtagIeee implements HttpClient {
  _EtagIeee(this.files, this.sent);

  /// (body, ETag) by registry file name.
  final Map<String, (String, String)> files;

  /// The `If-None-Match` sent for each file, or null when none was sent.
  final Map<String, String?> sent;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final name = url.pathSegments.last;
    final file = files[name];
    if (file == null) throw const SocketException('No network in tests');
    return _EtagRequest(name, file, sent);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EtagRequest implements HttpClientRequest {
  _EtagRequest(this.name, this.file, this.sent);

  final String name;
  final (String, String) file;
  final Map<String, String?> sent;
  final _Headers _headers = _Headers({});

  @override
  bool followRedirects = true;

  @override
  HttpHeaders get headers => _headers;

  @override
  Future<HttpClientResponse> close() async {
    final match = _headers.values[HttpHeaders.ifNoneMatchHeader];
    sent[name] = match;
    final (body, etag) = file;
    return _EtagResponse(
      match == etag ? HttpStatus.notModified : HttpStatus.ok,
      match == etag ? const [] : utf8.encode(body),
      etag,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EtagResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _EtagResponse(this.statusCode, this._body, String etag)
    : headers = _Headers({HttpHeaders.etagHeader: etag});

  final List<int> _body;

  @override
  final int statusCode;

  @override
  final HttpHeaders headers;

  @override
  int get contentLength => _body.length;

  @override
  Future<E> drain<E>([E? futureValue]) async => futureValue as E;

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

final class _Headers implements HttpHeaders {
  _Headers(this.values);

  final Map<String, String> values;

  @override
  String? value(String name) => values[name];

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name] = '$value';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const String _maL =
    'Registry,Assignment,Organization Name,Organization Address\n'
    'MA-L,00005A,Example Displays,1 Main St\n'
    'MA-L,0005A6,"Sample AV Systems, Ltd.",2 Main St\n';

void main() {
  const subnet = SubnetSpec(cidr: '10.9.0.0/29', label: 'Test');
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('adr_scan_gaps'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(ScanService, MemoryLocalStore, ConfigService)> make({
    Set<String> up = const {},
    OuiDownloader? downloader,
  }) async {
    final (store, config) = await configured(testCampus());
    final service = ScanService(
      store: store,
      config: config,
      ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      // No ARP: every host is as if on a routed subnet.
      sweeper: (oui) =>
          SubnetSweeper(pinger: _Pinger(up), oui: oui, sleep: (_) async {}),
      downloader: downloader,
    );
    addTearDown(service.dispose);
    return (service, store, config);
  }

  Future<SweepOutcome> sweep(
    ScanService service, {
    RemoteMacLookup? remoteMacs,
  }) async {
    final outcome = await service
        .startSweep(subnets: const [subnet], remoteMacs: remoteMacs)
        .result;
    await Future<void>.delayed(Duration.zero);
    return outcome;
  }

  String write(String name, String content) {
    final file = File('${dir.path}${Platform.pathSeparator}$name')
      ..writeAsStringSync(content);
    return file.path;
  }

  group('MAC addresses from NetDisco', () {
    test('fill hosts ARP could not resolve, with vendors, into the '
        'baseline', () async {
      final (service, _, _) = await make(up: {'10.9.0.1', '10.9.0.2'});
      await service.importOuiFile(write('oui.csv', _maL));
      final netdisco = _Netdisco({'10.9.0.1': '00-05-a6-00-00-01'});
      final outcome = await sweep(service, remoteMacs: netdisco);
      expect(netdisco.asked, [
        ['10.9.0.1', '10.9.0.2'],
      ]);
      final report = outcome.remoteMacs!;
      expect(report.state, RemoteMacState.complete);
      expect(report.found, {'10.9.0.1'});
      expect(service.status.outcome!.macFromRemote('10.9.0.1'), isTrue);

      final base = await service.createBaseline(id: 'b');
      final entry = base.entryFor('10.9.0.1')!;
      expect(entry.mac, '00:05:A6:00:00:01');
      expect(entry.ouiVendor, 'Sample AV Systems, Ltd.');
      expect(base.entryFor('10.9.0.2')!.mac, isNull);
    });

    test('without NetDisco the sweep still finishes and says the MACs are '
        'unknown', () async {
      final (service, _, _) = await make(up: {'10.9.0.1'});
      final outcome = await sweep(service);
      expect(outcome.cancelled, isFalse);
      expect(outcome.results.single.mac, isNull);
      expect(outcome.remoteMacs!.state, RemoteMacState.notConfigured);
      expect(service.status.error, isNull);
    });

    test('a NetDisco failure does not fail the sweep', () async {
      final (service, _, _) = await make(up: {'10.9.0.1'});
      final netdisco = _Netdisco({})
        ..fail = NetscanException('NetDisco could not be reached.');
      final outcome = await sweep(service, remoteMacs: netdisco);
      expect(service.status.error, isNull);
      expect(outcome.results, hasLength(1));
      expect(outcome.remoteMacs!.state, RemoteMacState.failed);
      expect(outcome.remoteMacs!.error, 'NetDisco could not be reached.');
    });
  });

  group('sweep settings', () {
    test('the defaults when nothing is saved', () async {
      final (service, _, _) = await make();
      expect(await service.loadSweepSettings(), const SweepSettings());
      expect(const SweepSettings().rate, 50);
      expect(const SweepSettings().concurrency, 32);
    });

    test('are saved in the network group and come back', () async {
      final (service, store, _) = await make();
      await service.saveScanSignOff(DateTime.utc(2026, 12, 1));
      await service.saveSweepSettings(
        const SweepSettings(rate: 20, concurrency: 8),
      );
      final values = (await store.loadPreferences('network'))!;
      expect(values['sweepRate'], 20);
      expect(values['sweepConcurrency'], 8);
      expect(values['scanSignOffConfirmedAt'], isNotNull, reason: 'kept');
      expect(
        await service.loadSweepSettings(),
        const SweepSettings(rate: 20, concurrency: 8),
      );
    });

    test('the defaults are saved as nothing', () async {
      final (service, store, _) = await make();
      await service.saveSweepSettings(
        const SweepSettings(rate: 20, concurrency: 8),
      );
      await service.saveSweepSettings(const SweepSettings());
      final values = await store.loadPreferences('network');
      expect(values!.containsKey('sweepRate'), isFalse);
      expect(values.containsKey('sweepConcurrency'), isFalse);
    });

    test('values out of range are refused and never loaded', () async {
      final (service, store, _) = await make();
      for (final bad in const [
        SweepSettings(rate: 0),
        SweepSettings(rate: 201),
        SweepSettings(concurrency: 0),
        SweepSettings(concurrency: 65),
      ]) {
        expect(() => service.saveSweepSettings(bad), throwsArgumentError);
      }
      await store.savePreferences('network', {
        'sweepRate': 5000,
        'sweepConcurrency': 'many',
      });
      expect(await service.loadSweepSettings(), const SweepSettings());
      await store.savePreferences('network', {
        'sweepRate': 200,
        'sweepConcurrency': 1,
      });
      expect(
        await service.loadSweepSettings(),
        const SweepSettings(rate: 200, concurrency: 1),
      );
    });
  });

  group('ignored comparison rows', () {
    test('are kept per baseline and an empty set removes them', () async {
      final (service, store, _) = await make();
      expect(await service.loadIgnoredRows(), isEmpty);
      await service.saveIgnoredRows('b1', {'missing:10.9.0.2'});
      await service.saveIgnoredRows('b2', {'new:10.9.0.3', 'mac:10.9.0.1:X'});
      expect(await service.loadIgnoredRows(), {
        'b1': {'missing:10.9.0.2'},
        'b2': {'new:10.9.0.3', 'mac:10.9.0.1:X'},
      });
      await service.saveIgnoredRows('b1', const {});
      expect((await service.loadIgnoredRows()).keys, ['b2']);
      await service.saveIgnoredRows('b2', const {});
      expect(
        (await store.loadPreferences('network'))!
            .containsKey('ignoredComparisonRows'),
        isFalse,
      );
    });

    test('keep at most the newest rows', () async {
      final (service, _, _) = await make();
      final keys = {
        for (var n = 0; n < ScanService.maxIgnoredRows + 3; n++) 'new:$n',
      };
      await service.saveIgnoredRows('b', keys);
      final saved = (await service.loadIgnoredRows())['b']!;
      expect(saved, hasLength(ScanService.maxIgnoredRows));
      expect(saved.contains('new:0'), isFalse);
      expect(saved.contains('new:${ScanService.maxIgnoredRows + 2}'), isTrue);
    });

    test('go with their baseline', () async {
      final (service, _, _) = await make(up: {'10.9.0.1'});
      await sweep(service);
      await service.createBaseline(id: 'b');
      await service.saveIgnoredRows('b', {'missing:10.9.0.2'});
      await service.deleteBaseline('b');
      expect(await service.loadIgnoredRows(), isEmpty);
    });
  });

  group('vendor list ETags', () {
    final files = {
      for (final name in OuiDownloader.registries.keys)
        name: (_maL, '"$name-v1"'),
    };

    test(
      'the second download is conditional and skips unchanged files',
      () async {
        final sent = <String, String?>{};
        final (service, store, _) = await make(
          downloader: OuiDownloader(
            httpClientFactory: () => _EtagIeee(files, sent),
          ),
        );
        expect(await service.downloadAllOui(), isEmpty);
        expect(sent.values, everyElement(isNull), reason: 'no saved copy yet');
        expect(service.lastOuiUnchanged, isEmpty);
        expect((await store.loadPreferences('network'))!['ouiEtags'], {
          for (final name in OuiDownloader.registries.keys) name: '"$name-v1"',
        });

        sent.clear();
        expect(await service.downloadAllOui(), isEmpty);
        expect(sent, {
          for (final name in OuiDownloader.registries.keys) name: '"$name-v1"',
        });
        expect(service.lastOuiUnchanged, OuiDownloader.registries.keys);
        expect(service.oui.length, 2);
      },
    );

    test('a file loaded from disk or deleted is fetched in full', () async {
      final sent = <String, String?>{};
      final (service, store, _) = await make(
        downloader: OuiDownloader(
          httpClientFactory: () => _EtagIeee(files, sent),
        ),
      );
      await service.downloadAllOui();
      await service.importOuiFile(write('own.csv', _maL));
      expect(
        ((await store.loadPreferences('network'))!['ouiEtags'] as Map).keys,
        isNot(contains('oui.csv')),
      );
      File(service.ouiFiles['mam.csv']!).deleteSync();

      sent.clear();
      expect(await service.downloadAllOui(), isEmpty);
      expect(sent['oui.csv'], isNull);
      expect(sent['mam.csv'], isNull);
      expect(sent['oui36.csv'], '"oui36.csv-v1"');
      expect(service.lastOuiUnchanged, ['oui36.csv', 'iab.csv']);
      expect(File(service.ouiFiles['mam.csv']!).existsSync(), isTrue);
    });

    test('a failed download keeps the saved ETag', () async {
      final sent = <String, String?>{};
      var online = true;
      final (service, store, _) = await make(
        downloader: OuiDownloader(
          httpClientFactory: () => _EtagIeee(online ? files : const {}, sent),
        ),
      );
      await service.downloadAllOui();
      online = false;
      expect(await service.downloadAllOui(), hasLength(4));
      expect(
        ((await store.loadPreferences('network'))!['ouiEtags'] as Map).length,
        4,
      );
    });
  });
}
