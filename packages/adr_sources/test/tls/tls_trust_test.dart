import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

// A throwaway self-signed certificate and key, made for these tests only
// (CN=localhost, SAN localhost and 127.0.0.1, valid until 2126). The key
// protects nothing.
const testCertPem = '''
-----BEGIN CERTIFICATE-----
MIIBtzCCAV6gAwIBAgIUWrej+PRv2X4cBNLpdb1l1sUQWY4wCgYIKoZIzj0EAwIw
MzESMBAGA1UEAwwJbG9jYWxob3N0MR0wGwYDVQQKDBRUYWxsb3dtZXJlIFRlc3Qg
T25seTAgFw0yNjEyMjMxOTEyMjZaGA8yMTI2MTEyOTE5MTIyNlowMzESMBAGA1UE
AwwJbG9jYWxob3N0MR0wGwYDVQQKDBRUYWxsb3dtZXJlIFRlc3QgT25seTBZMBMG
ByqGSM49AgEGCCqGSM49AwEHA0IABBnpBoU4m1wh5e+TnXDe2ajltYfcwhX6ow1T
phpcurOSVdA2Cm2L8iajTHBfTsC5N4Zz0BEbkNxYPLpVLoxuPimjTjBMMB0GA1Ud
DgQWBBRerhmaVWYDL5E1LsbJeOEO0fZHmDAaBgNVHREEEzARgglsb2NhbGhvc3SH
BH8AAAEwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNHADBEAiA2IE/jdUQD
oQEtb8wRs9dFMFh5DlEG5KL2O49jpXt5SAIgKXAoG+NnJMopdvlOvinQ0SkyNKhI
TCEhaEbFdeJWF3w=
-----END CERTIFICATE-----
''';

const testKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg+7kPDNx68AkwswFy
FTqbqZ/QZOO7fW6xquOMfN4RCcihRANCAAQZ6QaFOJtcIeXvk51w3tmo5bWH3MIV
+qMNU6YaXLqzklXQNgpti/Imo0xwX07AuTeGc9ARG5DcWDy6VS6Mbj4p
-----END PRIVATE KEY-----
''';

/// `openssl x509 -noout -fingerprint -sha256` of [testCertPem].
const testCertFingerprint =
    'B7:D8:78:C6:33:57:88:A3:E0:C0:C6:6D:46:43:BA:A6:'
    '0D:2A:04:FC:13:B7:02:F7:57:53:A2:25:A5:53:1D:5C';

const testCertHex =
    'B7D878C6335788A3E0C0C66D4643BAA60D2A04FC13B702F75753A225A5531D5C';

SourceConfig config(Map<String, Object?> options) => SourceConfig(
  id: 'tls-source',
  kind: SourceKind.avsm,
  label: 'Test',
  baseUrl: Uri.parse('https://av.example.edu'),
  options: options,
);

Matcher configError() => throwsA(
  isA<SourceConfigException>().having(
    (e) => e.status,
    'status',
    SourceStatus.misconfigured,
  ),
);

void main() {
  group('normalizeFingerprint', () {
    test('accepts colons, spaces, dashes and lower case', () {
      expect(TlsTrust.normalizeFingerprint(testCertFingerprint), testCertHex);
      expect(
        TlsTrust.normalizeFingerprint(testCertHex.toLowerCase()),
        testCertHex,
      );
      expect(
        TlsTrust.normalizeFingerprint(
          testCertFingerprint.replaceAll(':', ' ').toLowerCase(),
        ),
        testCertHex,
      );
      expect(
        TlsTrust.normalizeFingerprint(
          ' ${testCertFingerprint.replaceAll(':', '-')}\n',
        ),
        testCertHex,
      );
    });

    test('rejects anything that is not 32 bytes of hex', () {
      for (final bad in [
        '',
        'abc',
        testCertHex.substring(2),
        '${testCertHex}00',
        testCertHex.replaceFirst('B', 'G'),
        // SHA-1 length.
        'A' * 40,
      ]) {
        expect(TlsTrust.normalizeFingerprint(bad), isNull, reason: bad);
      }
    });

    test('fingerprintOf hashes DER bytes', () {
      final der = base64.decode(
        testCertPem
            .split('\n')
            .where((l) => l.isNotEmpty && !l.startsWith('-----'))
            .join(),
      );
      expect(TlsTrust.fingerprintOf(der), testCertHex);
    });
  });

  group('constructor', () {
    test('normalizes pins and rejects malformed ones', () {
      final trust = TlsTrust(pinnedSha256: [testCertFingerprint]);
      expect(trust.pinnedSha256, {testCertHex});
      expect(() => TlsTrust(pinnedSha256: ['nope']), configError());
    });

    test('equality ignores pin order and spelling', () {
      final a = TlsTrust(
        caPem: testCertPem,
        pinnedSha256: [testCertHex, 'A' * 64],
      );
      final b = TlsTrust(
        caPem: testCertPem,
        pinnedSha256: ['a' * 64, testCertFingerprint],
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(TlsTrust(pinnedSha256: [testCertHex])));
    });

    test('toString never contains the PEM or the pins', () {
      final trust = TlsTrust(caPem: testCertPem, pinnedSha256: [testCertHex]);
      final text = trust.toString();
      expect(text, 'TlsTrust(ca: set, pins: 1)');
      expect(text, isNot(contains('BEGIN')));
      expect(text, isNot(contains(testCertHex)));
      expect(TlsTrust.system.toString(), 'TlsTrust(ca: none, pins: 0)');
    });
  });

  group('fromConfig', () {
    test('no options means system roots only', () {
      expect(TlsTrust.fromConfig(config({})), TlsTrust.system);
      expect(
        TlsTrust.fromConfig(
          config({TlsTrust.caPemOption: '  ', TlsTrust.pinnedSha256Option: ''}),
        ),
        TlsTrust.system,
      );
    });

    test('one pin as a string', () {
      final trust = TlsTrust.fromConfig(
        config({TlsTrust.pinnedSha256Option: testCertFingerprint}),
      );
      expect(trust.pinnedSha256, {testCertHex});
    });

    test('several pins as a list; blank entries are ignored', () {
      final trust = TlsTrust.fromConfig(
        config({
          TlsTrust.pinnedSha256Option: [testCertHex, '', 'b' * 64],
        }),
      );
      expect(trust.pinnedSha256, {testCertHex, 'B' * 64});
    });

    test('the CA PEM is kept', () {
      final trust = TlsTrust.fromConfig(
        config({TlsTrust.caPemOption: testCertPem}),
      );
      expect(trust.caPem, testCertPem);
    });

    test('the option keys survive SourceConfig secret stripping', () {
      final c = config({
        TlsTrust.caPemOption: testCertPem,
        TlsTrust.pinnedSha256Option: testCertHex,
      });
      expect(c.options.keys, hasLength(2));
    });

    for (final (name, options) in [
      ('a malformed pin', {TlsTrust.pinnedSha256Option: 'abc'}),
      (
        'a malformed pin in a list',
        {
          TlsTrust.pinnedSha256Option: [testCertHex, 'xyz'],
        },
      ),
      (
        'a pin list with a number',
        {
          TlsTrust.pinnedSha256Option: [42],
        },
      ),
      ('a numeric pin', {TlsTrust.pinnedSha256Option: 42}),
      ('a non-text CA', {TlsTrust.caPemOption: 7}),
    ]) {
      test('$name is a configuration error for the source', () {
        expect(
          () => TlsTrust.fromConfig(config(options)),
          throwsA(
            isA<SourceConfigException>()
                .having((e) => e.sourceId, 'sourceId', 'tls-source')
                .having((e) => e.message, 'message', isNot(contains('xyz'))),
          ),
        );
      });
    }
  });

  group('createIoHttpClient', () {
    for (final (name, pem) in [
      ('garbage', 'not a certificate'),
      (
        'a truncated certificate',
        '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n',
      ),
      ('a private key', testKeyPem),
    ]) {
      test('$name as CA is a configuration error', () {
        final trust = TlsTrust(caPem: pem);
        expect(trust.createIoHttpClient, configError());
        expect(trust.createInnerClient, configError());
      });
    }

    test('a valid CA PEM, pins, or neither build a client', () {
      // Whether each one trusts the right certificates is tested below
      // against a real TLS server.
      for (final trust in [
        TlsTrust(caPem: testCertPem),
        TlsTrust(pinnedSha256: [testCertHex]),
        TlsTrust.system,
      ]) {
        trust.createIoHttpClient().close(force: true);
      }
    });
  });

  group('against a server with a self-signed certificate', () {
    late HttpServer server;

    setUpAll(() async {
      final context = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(testCertPem))
        ..usePrivateKeyBytes(utf8.encode(testKeyPem));
      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      server.listen((request) {
        request.response
          ..headers.contentType = ContentType.json
          ..write('{"ok":true}')
          ..close();
      });
    });

    tearDownAll(() => server.close(force: true));

    Future<int> get(TlsTrust trust, {String host = 'localhost'}) async {
      final client = trust.createInnerClient();
      try {
        final res = await client
            .get(Uri.parse('https://$host:${server.port}/'))
            .timeout(const Duration(seconds: 10));
        return res.statusCode;
      } finally {
        client.close();
      }
    }

    test('system roots alone refuse it', () async {
      await expectLater(
        get(TlsTrust.system),
        throwsA(anyOf(isA<HandshakeException>(), isA<http.ClientException>())),
      );
    });

    test('the certificate imported as a CA is trusted', () async {
      expect(await get(TlsTrust(caPem: testCertPem)), 200);
    });

    test('a matching pin is trusted', () async {
      expect(await get(TlsTrust(pinnedSha256: [testCertFingerprint])), 200);
    });

    test('a different pin is refused', () async {
      await expectLater(
        get(TlsTrust(pinnedSha256: ['0' * 64])),
        throwsA(anyOf(isA<HandshakeException>(), isA<http.ClientException>())),
      );
    });

    test('through ReadOnlyHttpClient a refusal is a safe unreachable '
        'error', () async {
      final client = ReadOnlyHttpClient(
        inner: TlsTrust.system.createInnerClient(),
        sourceId: 'tls-source',
      );
      addTearDown(client.close);
      await expectLater(
        getJson(client, Uri.parse('https://localhost:${server.port}/')),
        throwsA(
          isA<SourceUnreachableException>().having(
            (e) => e.message,
            'message',
            contains('certificate'),
          ),
        ),
      );
    });
  });
}
