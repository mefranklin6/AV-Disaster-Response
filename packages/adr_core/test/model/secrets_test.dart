import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

const secretValues = [
  'hunter2-pass',
  'tok-9f8e7d6c',
  'key-abc123xyz',
  'cs-shhh',
  'nested-pw',
  'url-pass',
  'url-key',
];

void main() {
  group('secrets never reach a config export', () {
    final leaky = SourceConfig(
      id: 'netdisco',
      kind: SourceKind.netdisco,
      label: 'NetDisco',
      baseUrl: Uri.parse(
        'https://svc:url-pass@netdisco.campus.example.edu/api'
        '?api_key=url-key&site=main',
      ),
      options: const {
        'username': 'svc-readonly',
        'password': 'hunter2-pass',
        'token': 'tok-9f8e7d6c',
        'apiKey': 'key-abc123xyz',
        'Client-Secret': 'cs-shhh',
        'nested': {'db_password': 'nested-pw', 'port': 5432},
      },
      secretRef: 'source.netdisco',
    );

    test('the model strips secret-looking options on construction', () {
      expect(leaky.options.keys, unorderedEquals(['username', 'nested']));
      expect(leaky.options['nested'], {'port': 5432});
      expect(leaky.secretRef, 'source.netdisco');
    });

    test(
      'the model strips user info and secret query parameters from URLs',
      () {
        expect(
          leaky.baseUrl.toString(),
          'https://netdisco.campus.example.edu/api?site=main',
        );
      },
    );

    test('AppConfig.toJson contains none of the secret values', () {
      final config = AppConfig(campus: campus, sources: [leaky, gveSource]);
      final exported = jsonEncode(config.toJson());
      for (final secret in secretValues) {
        expect(exported, isNot(contains(secret)), reason: secret);
      }
      expect(exported, contains('source.netdisco'));
    });

    test('secrets added through copyWith or fromJson are stripped too', () {
      final viaCopy = gveSource.copyWith(
        options: {...gveSource.options, 'password': 'hunter2-pass'},
      );
      final viaJson = SourceConfig.fromJson(
        gveSource.toJson()
          ..['options'] = {'token': 'tok-9f8e7d6c', 'username': 'u'},
      );
      for (final source in [viaCopy, viaJson]) {
        final json = jsonEncode(source.toJson());
        expect(json, isNot(contains('hunter2-pass')));
        expect(json, isNot(contains('tok-9f8e7d6c')));
      }
    });

    test('toString never includes options', () {
      expect(leaky.toString(), isNot(contains('svc-readonly')));
    });
  });

  group('Redaction', () {
    test('isSecretKey', () {
      for (final key in [
        'password',
        'Password',
        'db_password',
        'passwd',
        'pwd',
        'token',
        'accessToken',
        'apiKey',
        'api_key',
        'X-Api-Key',
        'clientSecret',
        'Authorization',
        'cookie',
        'key',
        'PIN',
      ]) {
        expect(Redaction.isSecretKey(key), isTrue, reason: key);
      }
      for (final key in [
        'username',
        'secretRef',
        'tokenRef',
        'site',
        'deviceTypes',
        'authMode',
        'keyboard',
        'port',
      ]) {
        expect(Redaction.isSecretKey(key), isFalse, reason: key);
      }
    });

    test('redactMap masks values but keeps keys', () {
      final redacted = Redaction.redactMap({
        'user': 'svc',
        'password': 'hunter2-pass',
        'inner': {'token': 'tok-9f8e7d6c'},
      });
      expect(redacted['user'], 'svc');
      expect(redacted['password'], Redaction.mask);
      expect((redacted['inner']! as Map)['token'], Redaction.mask);
    });

    test('redactText masks headers, bearer tokens, URLs and pairs', () {
      const line =
          'GET https://svc:url-pass@gve.example.edu/api?token=tok-9f8e7d6c '
          'Authorization: Bearer abc.def.ghi\n'
          'body {"password": "hunter2-pass", "user": "svc"} '
          'api_key=key-abc123xyz&site=main';
      final redacted = Redaction.redactText(line);
      for (final secret in [
        'url-pass',
        'tok-9f8e7d6c',
        'abc.def.ghi',
        'hunter2-pass',
        'key-abc123xyz',
      ]) {
        expect(redacted, isNot(contains(secret)), reason: secret);
      }
      expect(redacted, contains('"user": "svc"'));
      expect(redacted, contains('site=main'));
    });

    test('redactText masks known secrets anywhere', () {
      expect(
        Redaction.redactText(
          'login failed for s3cr3t-value',
          knownSecrets: ['s3cr3t-value'],
        ),
        'login failed for ${Redaction.mask}',
      );
    });

    test('redactUri drops user info and masks secret parameters', () {
      final uri = Redaction.redactUri(
        Uri.parse('https://u:p@host.example.edu/x?apikey=k&q=1'),
      );
      expect(uri.userInfo, isEmpty);
      expect(uri.queryParameters['apikey'], Redaction.mask);
      expect(uri.queryParameters['q'], '1');
    });

    test('SourceHealth and SourceException messages are redacted', () {
      final health = SourceHealth(
        sourceId: 's',
        status: SourceStatus.authFailed,
        message: 'rejected token=tok-9f8e7d6c',
      );
      expect(health.message, isNot(contains('tok-9f8e7d6c')));

      final error = SourceAuthException('Authorization: Basic dXNlcjpwYXNz');
      expect(error.message, isNot(contains('dXNlcjpwYXNz')));
      expect(error.toString(), startsWith('SourceAuthException: '));
      final h = error.toHealth('s', attemptedAt: t0);
      expect(h.status, SourceStatus.authFailed);
      expect(h.lastAttempt, t0);
    });

    test('InMemorySecretResolver.toString lists references only', () async {
      final resolver = InMemorySecretResolver({'source.gve': 'hunter2-pass'});
      expect(await resolver.read('source.gve'), 'hunter2-pass');
      expect(await resolver.read('missing'), isNull);
      expect(resolver.toString(), isNot(contains('hunter2-pass')));
    });
  });

  test('ReadOnlyViolation maps to a safe message and misconfigured status', () {
    final violation = ReadOnlyViolation('POST', '/api/devices/1/reboot');
    expect(violation.message, contains('POST /api/devices/1/reboot'));
    expect(violation.status, SourceStatus.misconfigured);
  });
}
