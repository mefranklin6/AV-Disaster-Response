import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  late Uri base;
  final userAgents = <String?>[];
  final methods = <String>[];

  setUp(() async {
    userAgents.clear();
    methods.clear();
    dir = await Directory.systemTemp.createTemp('adr_oui_dl_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((request) async {
      userAgents.add(request.headers.value(HttpHeaders.userAgentHeader));
      methods.add(request.method);
      final response = request.response;
      switch (request.uri.path) {
        case '/oui.csv':
          if (request.headers.value(HttpHeaders.ifNoneMatchHeader) == '"v1"') {
            response.statusCode = HttpStatus.notModified;
          } else {
            response.headers.set(HttpHeaders.etagHeader, '"v1"');
            response.write(sampleMaL);
          }
        case '/html':
          response.write('<html><body>Please try again later</body></html>');
        case '/empty':
          response.write(
            'Registry,Assignment,Organization Name,Organization Address\r\n',
          );
        case '/big':
          response.write(sampleMaL * 50);
        case '/redirect':
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, '/oui.csv');
        default:
          response.statusCode = HttpStatus.internalServerError;
      }
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  OuiDownloader loopback({int maxBytes = 1024 * 1024}) =>
      OuiDownloader(allowInsecureLoopback: true, maxBytes: maxBytes);

  String target() => '${dir.path}${Platform.pathSeparator}oui.csv';

  test('downloads, validates and writes the file with a User-Agent', () async {
    final result = await loopback().download(
      base.resolve('/oui.csv'),
      target(),
    );
    expect(result.notModified, isFalse);
    expect(result.assignments, 4);
    expect(result.etag, '"v1"');
    expect(File(target()).readAsStringSync(), sampleMaL);
    expect(userAgents.single, startsWith('AV-Disaster-Response/'));
    expect(methods.single, 'GET');
    expect(dir.listSync(), hasLength(1), reason: 'no temporary file left');
  });

  test('replaces an existing file', () async {
    File(target()).writeAsStringSync('old');
    final result = await loopback().download(
      base.resolve('/oui.csv'),
      target(),
    );
    expect(result.bytes, sampleMaL.length);
    expect(File(target()).readAsStringSync(), sampleMaL);
    expect(dir.listSync(), hasLength(1));
  });

  test('an ETag that is not a valid header value fails cleanly', () async {
    await expectLater(
      loopback().download(
        base.resolve('/oui.csv'),
        target(),
        etag: '"v1"\r\nX-Injected: 1',
      ),
      throwsA(isA<NetscanException>()),
    );
    expect(File(target()).existsSync(), isFalse);
  });

  test('conditional request returns notModified and writes nothing', () async {
    File(target()).writeAsStringSync('old');
    final result = await loopback().download(
      base.resolve('/oui.csv'),
      target(),
      etag: '"v1"',
    );
    expect(result.notModified, isTrue);
    expect(File(target()).readAsStringSync(), 'old');
  });

  for (final (path, why) in [
    ('/html', 'a page without the IEEE header'),
    ('/empty', 'a file with no entries'),
    ('/fail', 'an HTTP error'),
    ('/redirect', 'a redirect, which is not followed'),
  ]) {
    test('rejects $why and keeps the old file', () async {
      File(target()).writeAsStringSync('old');
      await expectLater(
        loopback().download(base.resolve(path), target()),
        throwsA(isA<NetscanException>()),
      );
      expect(File(target()).readAsStringSync(), 'old');
      expect(dir.listSync(), hasLength(1));
    });
  }

  test('enforces the size limit', () async {
    await expectLater(
      loopback(maxBytes: 1000).download(base.resolve('/big'), target()),
      throwsA(
        isA<NetscanException>().having(
          (e) => e.message,
          'message',
          contains('larger than'),
        ),
      ),
    );
    expect(File(target()).existsSync(), isFalse);
  });

  test('requires HTTPS unless loopback testing is allowed', () async {
    await expectLater(
      OuiDownloader().download(base.resolve('/oui.csv'), target()),
      throwsA(isA<NetscanException>()),
    );
    await expectLater(
      loopback().download(Uri.parse('http://example.com/oui.csv'), target()),
      throwsA(isA<NetscanException>()),
    );
    expect(methods, isEmpty);
  });

  test('the IEEE registry URLs are HTTPS', () {
    for (final url in OuiDownloader.registries.values) {
      expect(url.scheme, 'https');
      expect(url.host, 'standards-oui.ieee.org');
    }
  });

  test('every registry name maps to one of the downloaded files', () {
    expect(
      OuiDownloader.fileForRegistry.values.toSet(),
      OuiDownloader.registries.keys.toSet(),
    );
    expect(OuiDownloader.fileForRegistry.keys, ['MA-L', 'MA-M', 'MA-S', 'IAB']);
  });
}
