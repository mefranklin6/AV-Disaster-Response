import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:adr_sources/src/netdisco/netdisco_records.dart';
import 'package:test/test.dart';

SourceConfig _config(Map<String, Object?> options) => SourceConfig(
  id: 'nd',
  kind: SourceKind.netdisco,
  label: 'NetDisco',
  baseUrl: Uri.parse('https://netdisco.example.edu'),
  options: options,
  secretRef: 'netdisco',
);

void main() {
  group('NetdiscoCredentials', () {
    test('a bare key is an API key', () {
      final c = NetdiscoCredentials.parse(
        '  9d8ff4b68dbedb804c90e9b375eea48a\n',
      );
      expect(c, isA<NetdiscoApiKey>());
      expect((c as NetdiscoApiKey).apiKey, '9d8ff4b68dbedb804c90e9b375eea48a');
      expect(c.mode, NetdiscoAuthMode.apiKey);
    });

    test('Apikey and Bearer prefixes are dropped', () {
      for (final raw in ['Apikey abc123', 'Bearer abc123', 'bearer  abc123']) {
        expect(
          (NetdiscoCredentials.parse(raw) as NetdiscoApiKey).apiKey,
          'abc123',
        );
      }
    });

    test('JSON apiKey and JSON login', () {
      expect(
        (NetdiscoCredentials.parse(
          '{"apiKey": "k1"}',
        ) as NetdiscoApiKey).apiKey,
        'k1',
      );
      final login = NetdiscoCredentials.parse(
        '{"username": "svc-adr", "password": "p:w d"}',
      );
      expect(login, isA<NetdiscoLogin>());
      login as NetdiscoLogin;
      expect(login.username, 'svc-adr');
      expect(login.password, 'p:w d');
      expect(login.basicAuthorization, 'Basic c3ZjLWFkcjpwOncgZA==');
    });

    test('bad secrets are config errors that never echo the secret', () {
      for (final raw in [
        '',
        'two words',
        '{not json',
        '{"username": "u"}',
        '{"apiKey": "k", "password": "hunter2secret"}',
        '{"apiKey": 5}',
        '{"username": "a:b", "password": "hunter2secret"}',
      ]) {
        expect(
          () => NetdiscoCredentials.parse(raw),
          throwsA(
            isA<SourceConfigException>().having(
              (e) => e.message,
              'message',
              isNot(contains('hunter2secret')),
            ),
          ),
          reason: raw,
        );
      }
    });

    test('toString never shows a secret', () {
      final key = NetdiscoCredentials.parse('topsecretkey123');
      final login = NetdiscoCredentials.parse(
        '{"username": "svc", "password": "topsecretpw"}',
      );
      expect('$key', isNot(contains('topsecretkey123')));
      expect('$login', isNot(contains('topsecretpw')));
      expect('$login', isNot(contains('svc')));
    });
  });

  group('NetdiscoOptions', () {
    test('defaults', () {
      final o = NetdiscoOptions.fromConfig(_config(const {}));
      expect(o.authMode, NetdiscoAuthMode.apiKey);
      expect(o.subnets, isEmpty);
      expect(o.reportOnline, isFalse);
      expect(o.freshness, const Duration(minutes: 120));
      expect(o.maxConcurrentRequests, 2);
      expect(o.pageSize, 100);
      expect(o.maxRequestsPerPoll, 200);
      expect(o.timestampsUtc, isFalse);
    });

    test('reads every option', () {
      final o = NetdiscoOptions.fromConfig(
        _config({
          'authMode': 'login',
          'subnets': ['10.40.11.5/24', '10.40.12.0/24', '10.40.11.0/24'],
          'vlans': [211, '212'],
          'ips': ['10.40.11.20'],
          'macs': ['0005.a612.3456'],
          'tenant': 'campus',
          'reportOnline': true,
          'freshnessMinutes': 90,
          'includeSwitches': true,
          'pageSize': 50,
          'maxConcurrentRequests': 1,
          'maxRequestsPerPoll': 500,
          'timestampsUtc': true,
        }),
      );
      expect(o.authMode, NetdiscoAuthMode.login);
      expect(o.subnets.map((c) => '$c'), ['10.40.11.0/24', '10.40.12.0/24']);
      expect(o.vlans, [211, 212]);
      expect(o.ips, ['10.40.11.20']);
      expect(o.macs, ['00:05:A6:12:34:56']);
      expect(o.tenant, 'campus');
      expect(o.reportOnline, isTrue);
      expect(o.freshness, const Duration(minutes: 90));
      expect(o.includeSwitches, isTrue);
      expect(o.pageSize, 50);
      expect(o.maxConcurrentRequests, 1);
      expect(o.maxRequestsPerPoll, 500);
      expect(o.timestampsUtc, isTrue);
    });

    test('option keys are not mistaken for secrets', () {
      for (final key in [
        NetdiscoOptions.authModeOption,
        NetdiscoOptions.subnetsOption,
        NetdiscoOptions.vlansOption,
        NetdiscoOptions.ipsOption,
        NetdiscoOptions.macsOption,
        NetdiscoOptions.tenantOption,
        NetdiscoOptions.reportOnlineOption,
        NetdiscoOptions.freshnessMinutesOption,
        NetdiscoOptions.includeSwitchesOption,
        NetdiscoOptions.pageSizeOption,
        NetdiscoOptions.maxConcurrentRequestsOption,
        NetdiscoOptions.maxRequestsPerPollOption,
        NetdiscoOptions.timestampsUtcOption,
      ]) {
        expect(Redaction.isSecretKey(key), isFalse, reason: key);
      }
    });

    test('rejects bad values', () {
      for (final options in <Map<String, Object?>>[
        {'authMode': 'cookie'},
        {
          'subnets': ['10.0.0.0/8'],
        },
        {
          'subnets': ['not-a-subnet'],
        },
        {'subnets': 5},
        {
          'vlans': [0],
        },
        {
          'ips': ['10.1.2.300'],
        },
        {
          'macs': ['zz'],
        },
        {
          'ips': [for (var i = 1; i <= 65; i++) '10.40.11.$i'],
        },
        {'pageSize': 5},
        {'maxConcurrentRequests': 10},
        {'reportOnline': 'yes'},
        {'tenant': 'a/b'},
      ]) {
        expect(
          () => NetdiscoOptions.fromConfig(_config(options)),
          throwsA(isA<SourceConfigException>()),
          reason: '$options',
        );
      }
    });
  });

  group('records', () {
    test('timestamps are local unless timestampsUtc', () {
      final local = parseNetdiscoTime('2026-12-23 09:50:02.445566')!;
      expect(local.isUtc, isFalse);
      expect(local, DateTime(2026, 12, 23, 9, 50, 2, 445, 566));
      final utc = parseNetdiscoTime('2026-12-23 09:50:02', utc: true)!;
      expect(utc, DateTime.utc(2026, 12, 23, 9, 50, 2));
      expect(parseNetdiscoTime('2026-12-23T09:50:02Z')!.isUtc, isTrue);
      expect(parseNetdiscoTime('yesterday'), isNull);
      expect(parseNetdiscoTime(null), isNull);
    });

    test('booleans in every form NetDisco may print', () {
      expect(parseNetdiscoBool(true), isTrue);
      expect(parseNetdiscoBool(1), isTrue);
      expect(parseNetdiscoBool('1'), isTrue);
      expect(parseNetdiscoBool(0), isFalse);
      expect(parseNetdiscoBool('false'), isFalse);
      expect(parseNetdiscoBool('maybe'), isNull);
    });

    test('device rows keep only known columns', () {
      final device = NetdiscoDevice.tryParse({
        'ip': '10.40.11.2',
        'name': 'sci-idf1-sw1',
        'snmp_comm': 'public-secret',
      })!;
      expect(device.label, 'sci-idf1-sw1');
      expect(
        '${device.ip}${device.name}${device.dns}',
        isNot(contains('public')),
      );
    });

    test('rows without key fields are skipped', () {
      expect(NetdiscoNodeIp.tryParse({'mac': 'zz', 'ip': '10.0.0.1'}), isNull);
      expect(
        NetdiscoNodeIp.tryParse({'mac': '00:05:a6:00:00:01', 'ip': 'fe80::1'}),
        isNull,
      );
      expect(NetdiscoSighting.tryParse({'mac': '00:05:a6:00:00:01'}), isNull);
      final s = NetdiscoSighting.tryParse({
        'mac': '00:05:a6:00:00:01',
        'switch': '10.40.11.2',
        'port': 'Gi1/0/1',
        'vlan': 211,
        'active': 1,
      })!;
      expect(s.vlan, '211');
      expect(s.active, isTrue);
      expect(s.ips, isNull);
    });
  });
}
