import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/setup_service.dart';
import 'package:av_disaster_response/state/app_config_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

const String gvePassword = 'gve-Pa55word-do-not-export';
const String avsmToken = 'avsm-token-do-not-export';

void main() {
  late MemorySecretStore secrets;
  late ConfigService config;
  late SetupService setup;
  late AppConfigState state;

  setUp(() async {
    secrets = MemorySecretStore();
    (_, config) = await configured(testCampus());
    setup = SetupService(
      config: config,
      registry: fakeRegistry(),
      secrets: secrets,
    );
    state = AppConfigState(config: config, secrets: secrets);
    await setup.saveSource(
      SourceConfig(
        id: 'gve',
        kind: SourceKind.gve,
        label: 'GVE',
        baseUrl: Uri.parse('https://gve.example.edu'),
        options: const {'username': 'av-reader', 'password': gvePassword},
      ),
      secret: gvePassword,
    );
    await setup.saveSource(
      SourceConfig(
        id: 'avsm',
        kind: SourceKind.avsm,
        label: 'AV-System-Metrics',
        baseUrl: Uri.parse(
          'https://user:$avsmToken@avsm.example.edu/?token=$avsmToken',
        ),
      ),
      secret: avsmToken,
    );
  });

  tearDown(() => state.dispose());

  test('the export holds no secrets', () async {
    final text = state.exportJson();
    expect(text, isNot(contains(gvePassword)));
    expect(text, isNot(contains(avsmToken)));
    expect(text, contains('adr.source.gve'), reason: 'only the reference');
    expect(await secrets.read(SecretKeys.source('gve')), gvePassword);
    final json = jsonDecode(text) as Map<String, Object?>;
    expect(json['format'], AppConfig.formatId);
  });

  test('an export imports back unchanged, keeping saved secrets', () async {
    final preview = await state.previewImport(state.exportJson());
    expect(preview.canApply, isTrue);
    expect(preview.sourcesKeepingSecrets, ['GVE', 'AV-System-Metrics']);
    expect(preview.sourcesNeedingSecrets, isEmpty);
    expect(await state.applyImport(preview), isEmpty);
    expect(state.config, preview.config);
    expect(state.config.sourceById('gve')!.secretRef, SecretKeys.source('gve'));
  });

  test('an imported source pointing elsewhere loses its secret', () async {
    final json = jsonDecode(state.exportJson()) as Map<String, Object?>;
    final sources = (json['sources']! as List).cast<Map<String, Object?>>();
    sources[0]['baseUrl'] = 'https://attacker.example.com';
    sources[1]['secretRef'] = 'other.app.token';
    sources[1]['id'] = 'new-avsm';
    final preview = await state.previewImport(jsonEncode(json));
    expect(preview.canApply, isTrue);
    expect(preview.sourcesKeepingSecrets, isEmpty);
    expect(
      preview.sourcesNeedingSecrets,
      unorderedEquals(['GVE', 'AV-System-Metrics']),
    );
    expect(
      preview.config!.sources.map((s) => s.secretRef),
      everyElement(isNull),
    );
  });

  test('a file that is not a configuration is refused', () async {
    final notJson = await state.previewImport('hello');
    expect(notJson.canApply, isFalse);
    expect(notJson.error, isNotNull);
    final wrong = await state.previewImport('{"format": "something-else"}');
    expect(wrong.canApply, isFalse);
    expect(wrong.error, contains('not an AV-Disaster-Response'));
    expect(await state.applyImport(wrong), isNotEmpty);
  });

  test('invalid configurations are not saved', () async {
    final before = state.config;
    final broken = before.copyWith(
      rooms: [...before.rooms, before.rooms.first],
    );
    final issues = await state.save(broken);
    expect(issues, isNotEmpty);
    expect(state.config, before);
  });
}
