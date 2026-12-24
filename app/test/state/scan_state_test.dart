// ScanState's vendor list and sign-off API: ouiError kept apart from the
// sweep's lastError, downloads that report which files failed, file
// imports, and the saved sign-off.

import 'dart:async';
import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:av_disaster_response/state/scan_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';
import '../services/scan_service_test.dart' show FakeIeee;

const String _maL =
    'Registry,Assignment,Organization Name\n'
    'MA-L,00005A,Example Displays\n';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('adr_scan_state'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(ScanState, ScanService, ConfigService)> make(
    Map<String, String> ieee,
  ) async {
    final (store, config) = await configured(testCampus());
    final scan = ScanService(
      store: store,
      config: config,
      ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      downloader: OuiDownloader(httpClientFactory: () => FakeIeee(ieee)),
    );
    addTearDown(scan.dispose);
    final state = ScanState(scan: scan, config: config);
    addTearDown(state.dispose);
    return (state, scan, config);
  }

  test('an unreadable saved list sets ouiError, not lastError', () async {
    final (state, scan, _) = await make({});
    File(scan.ouiFiles['oui.csv']!)
      ..createSync(recursive: true)
      ..writeAsStringSync('not,a,vendor list\n');
    await state.loadOui();
    expect(state.ouiError, ScanState.unreadableOui);
    expect(state.lastError, isNull);
  });

  test('download all reports the files that failed', () async {
    final (state, _, _) = await make({'oui.csv': _maL});
    var notified = 0;
    state.addListener(() => notified++);
    final failed = await state.downloadAllOui();
    expect(failed, ['mam.csv', 'oui36.csv', 'iab.csv']);
    expect(
      state.ouiError,
      'Downloaded 1 of 4 vendor list files. Not downloaded: mam.csv, '
      'oui36.csv, iab.csv.',
    );
    expect(state.lastError, isNull);
    expect(state.oui.length, 1);
    expect(state.downloadingOui, isFalse);
    expect(notified, greaterThanOrEqualTo(2));
    expect((await state.ouiSavedAt())!.origin, OuiOrigin.downloaded);
  });

  test('a download where every file fails says so plainly', () async {
    final (state, _, _) = await make({});
    expect(await state.downloadAllOui(), hasLength(4));
    expect(state.ouiError, ScanState.downloadFailed);
    expect(await state.ouiSavedAt(), isNull);
  });

  test('a download that works clears the earlier error', () async {
    final (state, scan, _) = await make({
      'oui.csv': _maL,
      'mam.csv': 'Registry,Assignment,Organization Name\nMA-M,0055DA1,X\n',
      'oui36.csv': 'Registry,Assignment,Organization Name\nMA-S,70B3D5001,Y\n',
      'iab.csv': 'Registry,Assignment,Organization Name\nIAB,0050C2001,Z\n',
    });
    File(scan.ouiFiles['oui.csv']!)
      ..createSync(recursive: true)
      ..writeAsStringSync('broken\n');
    await state.loadOui();
    expect(state.ouiError, isNotNull);
    expect(await state.downloadAllOui(), isEmpty);
    expect(state.ouiError, isNull);
    expect(state.oui.length, 4);
  });

  test('import returns what was loaded, or null with the reason', () async {
    final (state, _, _) = await make({});
    final good = File('${dir.path}${Platform.pathSeparator}in.csv')
      ..writeAsStringSync(_maL);
    final bad = File('${dir.path}${Platform.pathSeparator}bad.csv')
      ..writeAsStringSync('Registry,Assignment,Organization Name\n');

    expect(await state.importOuiFile(bad.path), isNull);
    expect(state.ouiError, 'The file has no vendor entries.');

    final loaded = await state.importOuiFile(good.path);
    expect(loaded, const OuiImport(fileName: 'oui.csv', entries: 1));
    expect(state.ouiError, isNull);
    expect(state.oui.length, 1);
    expect((await state.ouiSavedAt())!.origin, OuiOrigin.file);
  });

  test('the sign-off is saved and cleared', () async {
    final (state, _, _) = await make({});
    expect(await state.loadScanSignOff(), isNull);
    final at = DateTime.utc(2026, 12, 23, 14, 5);
    await state.saveScanSignOff(at);
    expect(await state.loadScanSignOff(), at);
    await state.saveScanSignOff(null);
    expect(await state.loadScanSignOff(), isNull);
  });

  group('only one vendor list action runs at a time', () {
    test('a download is refused while a file loads', () async {
      final (store, config) = await configured(testCampus());
      var requests = 0;
      final scan = ScanService(
        store: store,
        config: config,
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
        downloader: OuiDownloader(
          httpClientFactory: () {
            requests++;
            return FakeIeee({'oui.csv': _maL});
          },
        ),
      );
      addTearDown(scan.dispose);
      final state = ScanState(scan: scan, config: config);
      addTearDown(state.dispose);
      final file = File('${dir.path}${Platform.pathSeparator}in.csv')
        ..writeAsStringSync(_maL);

      final loading = state.importOuiFile(file.path);
      expect(state.importingOui, isTrue);
      expect(state.ouiBusy, isTrue);
      expect(await state.downloadAllOui(), isEmpty);
      expect(requests, 0);
      expect(await loading, isNotNull);
      expect(state.importingOui, isFalse);
      expect(state.ouiBusy, isFalse);
    });

    test('a file load is refused while a download runs', () async {
      final (store, config) = await configured(testCampus());
      final gate = Completer<void>();
      final scan = ScanService(
        store: store,
        config: config,
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
        downloader: OuiDownloader(
          httpClientFactory: () => _GatedOfflineClient(gate.future),
        ),
      );
      addTearDown(scan.dispose);
      final state = ScanState(scan: scan, config: config);
      addTearDown(state.dispose);
      final file = File('${dir.path}${Platform.pathSeparator}in.csv')
        ..writeAsStringSync(_maL);

      final downloading = state.downloadAllOui();
      expect(state.ouiBusy, isTrue);
      expect(await state.importOuiFile(file.path), isNull);
      expect(state.ouiError, ScanState.busyOui);
      expect(File(scan.ouiFiles['oui.csv']!).existsSync(), isFalse);
      gate.complete();
      expect(await downloading, hasLength(4));
      expect(state.ouiBusy, isFalse);
    });
  });
}

/// An HTTP client whose requests wait for [gate], then fail as if
/// offline.
final class _GatedOfflineClient implements HttpClient {
  _GatedOfflineClient(this.gate);

  final Future<void> gate;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    await gate;
    throw const SocketException('No network in tests');
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
