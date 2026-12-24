import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  final secrets = MemorySecretStore({
    SecretKeys.databaseKey: 'd' * 64,
    SecretKeys.source('gve'): 'gve-password',
    SecretKeys.source('other'): 'other-password',
    'SomeOtherProgram/token': 'not-ours',
  });

  SecretResolver? captured;
  SourceRegistry registry() => SourceRegistry(
    secrets: secrets,
    deviceFactories: {
      SourceKind.gve: (config, resolver) {
        captured = resolver;
        return FakeDeviceSource(config.id);
      },
    },
  );

  test('a source reads only its own secret entry', () async {
    registry().createDeviceSource(gveConfig());
    expect(await captured!.read(SecretKeys.source('gve')), 'gve-password');
  });

  test('a secretRef pointing at the database key, another source or '
      'another program reads as missing', () async {
    for (final ref in [
      SecretKeys.databaseKey,
      SecretKeys.source('other'),
      'SomeOtherProgram/token',
    ]) {
      registry().createDeviceSource(gveConfig().copyWith(secretRef: ref));
      expect(await captured!.read(ref), isNull, reason: ref);
    }
  });

  test('a factory that throws gives a misconfigured placeholder', () async {
    final broken = SourceRegistry(
      secrets: secrets,
      deviceFactories: {
        SourceKind.gve: (_, _) => throw ArgumentError('bad options'),
      },
    );
    final source = broken.createDeviceSource(gveConfig());
    expect(source, isA<UnavailableSource>());
    await expectLater(source!.poll(), throwsA(isA<SourceConfigException>()));
    final health = await broken.testConnection(gveConfig());
    expect(health.status, SourceStatus.misconfigured);
    expect(health.message, isNot(contains('bad options')));
  });
}
