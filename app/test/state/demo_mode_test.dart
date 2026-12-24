import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/demo_mode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A trimmed copy of what `GET /_control/campus` returns.
Map<String, Object?> mockCampus() => {
  'name': 'Tallowmere University',
  'seed': 1,
  'center': {'lat': 45.0, 'lon': -120.0},
  'shop': {
    'building': 'SCI',
    'location': {'lat': 45.0005, 'lon': -120.0005},
  },
  'buildings': [
    {
      'code': 'SCI',
      'name': 'Science Hall',
      'aliases': ['Sciences'],
      'sourceCodes': {'gve': 'SCIH', 'astra': 'SCI'},
      'hostnameCode': 'sci',
      'center': {'lat': 45.001, 'lon': -120.0},
      'outline': [
        {'lat': 45.0, 'lon': -120.0},
        {'lat': 45.002, 'lon': -120.0},
        {'lat': 45.002, 'lon': -120.002},
      ],
      'entrance': {'lat': 45.001, 'lon': -120.0},
      'subnet': '10.40.11.0/24',
      'rooms': ['SCI-101'],
    },
  ],
  'rooms': [
    {
      'id': 'SCI-101',
      'building': 'SCI',
      'number': '101',
      'names': {'gve': 'SCIH 101', 'astra': 'SCI 101'},
      'hasSwitchedPdu': true,
    },
  ],
  'devices': <Object?>[],
};

void main() {
  final base = DemoMode.defaultBaseUrl;

  test('only loopback addresses are accepted', () {
    DemoMode.checkBaseUrl(Uri.parse('http://127.0.0.1:8700'));
    DemoMode.checkBaseUrl(Uri.parse('http://localhost:8700'));
    expect(
      () => DemoMode.checkBaseUrl(Uri.parse('http://10.40.11.5:8700')),
      throwsArgumentError,
    );
    expect(
      () => DemoMode.checkBaseUrl(Uri.parse('https://mock.example.edu')),
      throwsArgumentError,
    );
  });

  test('builds the fictional campus with four labelled demo sources', () {
    final config = DemoMode.configFromMockCampus(mockCampus(), base);
    expect(config.campus!.name, 'Tallowmere University (demo)');
    expect(config.campus!.defaultShop, isNotNull);
    final sci = config.buildingById('sci')!;
    expect(sci.acronym, 'SCI');
    expect(sci.aliases, containsAll(<String>['Sciences', 'SCIH']));
    expect(config.roomById('sci-101')!.aliases, contains('SCIH 101'));
    expect(config.roomById('sci-101')!.hasSwitchedPdu, isTrue);
    expect(
      config.settings.matching.subnetBuildings.single.cidr,
      '10.40.11.0/24',
    );
    expect(config.sources.map((s) => s.kind), [
      SourceKind.gve,
      SourceKind.avsm,
      SourceKind.netdisco,
      SourceKind.astra,
    ]);
    expect(config.sources.every((s) => s.label.endsWith('(demo)')), isTrue);
    expect(
      config.sources.every((s) => DemoMode.isLoopback(s.baseUrl!)),
      isTrue,
    );
    expect(config.sources.any((s) => s.kind == SourceKind.ping), isFalse);
    expect(config.validate(), isEmpty);
    for (final s in config.sources) {
      expect(DemoMode.secrets().containsKey(s.secretRef), isTrue);
      expect(SecretKeys.isOwned(s.secretRef!), isTrue);
    }
  });

  test('reads the campus from the control API over loopback', () async {
    late http.BaseRequest seen;
    final config = await DemoMode.load(
      base,
      inner: MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode(mockCampus()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    expect(seen.method, 'GET');
    expect(seen.url.toString(), 'http://127.0.0.1:8700/_control/campus');
    expect(config.isConfigured, isTrue);
    expect(config.buildings, hasLength(1));
  });

  test('without the mock servers, only the sources are set', () async {
    final config = await DemoMode.load(
      base,
      inner: MockClient((_) async => throw http.ClientException('refused')),
    );
    expect(config.isConfigured, isFalse);
    expect(config.sources, hasLength(4));
  });

  test('the demo registry refuses ping and non-loopback sources', () async {
    final registry = DemoMode.registry(MemorySecretStore());
    final ping = await registry.testConnection(
      SourceConfig(id: 'p', kind: SourceKind.ping, label: 'Ping'),
    );
    expect(ping.status, SourceStatus.misconfigured);
    final remote = await registry.testConnection(
      SourceConfig(
        id: 'g',
        kind: SourceKind.gve,
        label: 'GVE',
        baseUrl: Uri.parse('https://gve.example.edu'),
      ),
    );
    expect(remote.status, SourceStatus.misconfigured);
    expect(remote.message, contains('Demo mode'));
  });
}
