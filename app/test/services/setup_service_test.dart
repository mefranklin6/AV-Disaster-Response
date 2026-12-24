import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/setup_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const String password = 'correct-horse-battery-staple';

void main() {
  late MemorySecretStore secrets;
  late SetupService setup;
  late AppConfig Function() current;

  setUp(() async {
    secrets = MemorySecretStore({'other.app.token': 'not ours'});
    final (_, config) = await configured(testCampus());
    current = () => config.current;
    setup = SetupService(
      config: config,
      registry: fakeRegistry(devices: {'gve': FakeDeviceSource('gve')}),
      secrets: secrets,
    );
  });

  SourceConfig gve({String url = 'https://gve.example.edu'}) => SourceConfig(
    id: 'gve',
    kind: SourceKind.gve,
    label: 'GVE',
    baseUrl: Uri.parse(url),
    options: const {'username': 'av-reader'},
  );

  test('a saved source keeps its secret in the secret store only', () async {
    await setup.saveSource(gve(), secret: password);
    final saved = current().sourceById('gve')!;
    expect(saved.secretRef, SecretKeys.source('gve'));
    expect(await secrets.read(SecretKeys.source('gve')), password);
    expect(saved.toJson().toString(), isNot(contains(password)));
    expect(await setup.hasSecret('gve'), isTrue);
  });

  test('changing the address drops the saved secret', () async {
    await setup.saveSource(gve(), secret: password);
    final moved = current()
        .sourceById('gve')!
        .copyWith(baseUrl: Uri.parse('https://elsewhere.example.com'));
    expect(setup.savedSecretApplies(moved), isFalse);
    await setup.saveSource(moved);
    expect(current().sourceById('gve')!.secretRef, isNull);
    expect(await secrets.contains(SecretKeys.source('gve')), isFalse);
  });

  test('saving unchanged keeps the secret', () async {
    await setup.saveSource(gve(), secret: password);
    final same = current().sourceById('gve')!.copyWith(label: 'GVE main');
    expect(setup.savedSecretApplies(same), isTrue);
    await setup.saveSource(same);
    expect(current().sourceById('gve')!.secretRef, SecretKeys.source('gve'));
    expect(await secrets.read(SecretKeys.source('gve')), password);
  });

  test('a reference to another program\'s entry is never used', () async {
    final foreign = gve().copyWith(secretRef: 'other.app.token');
    expect(setup.savedSecretApplies(foreign), isFalse);
    await setup.saveSource(foreign);
    expect(current().sourceById('gve')!.secretRef, isNull);
    expect(await secrets.read('other.app.token'), 'not ours');
  });

  test('removing a source deletes its secret', () async {
    await setup.saveSource(gve(), secret: password);
    await setup.removeSource('gve');
    expect(current().sourceById('gve'), isNull);
    expect(await secrets.contains(SecretKeys.source('gve')), isFalse);
    expect(secrets.refs, {'other.app.token'});
  });

  test('importing buildings merges by OpenStreetMap ID', () async {
    final added = await setup.importBuildings([
      Building(id: 'sci', name: 'Science Hall', osmId: 'way/1'),
      Building(id: 'gym', name: 'Gymnasium', osmId: 'way/2'),
    ]);
    expect(added, 2);
    expect(current().buildings.map((b) => b.id), contains('sci-2'));
    final again = await setup.importBuildings([
      Building(id: 'gym', name: 'Field House', osmId: 'way/2'),
    ]);
    expect(again, 0);
    expect(
      current().buildings.where((b) => b.osmId == 'way/2').single.name,
      'Field House',
    );
  });
}
