import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/secrets/secure_secret_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'other.app.token': 'theirs'});
  });

  test('reads, writes and deletes through secure storage', () async {
    final store = SecureSecretStore();
    final ref = SecretKeys.source('gve');
    expect(await store.read(ref), isNull);
    expect(await store.contains(ref), isFalse);
    await store.write(ref, 'hunter2');
    expect(await store.read(ref), 'hunter2');
    expect(await store.contains(ref), isTrue);
    await store.delete(ref);
    expect(await store.read(ref), isNull);
  });

  test('deleting everything leaves other programs\' entries', () async {
    final store = SecureSecretStore();
    await store.write(SecretKeys.databaseKey, 'a' * 64);
    await store.write(SecretKeys.source('avsm'), 'token');
    await store.deleteAllOwned();
    expect(await store.read(SecretKeys.databaseKey), isNull);
    expect(await store.read(SecretKeys.source('avsm')), isNull);
    expect(await store.read('other.app.token'), 'theirs');
  });

  test('never shows a value in toString', () async {
    final store = SecureSecretStore();
    await store.write(SecretKeys.source('gve'), 'hunter2');
    expect(store.toString(), isNot(contains('hunter2')));
  });

  test('only adr.* keys are owned', () {
    expect(SecretKeys.isOwned(SecretKeys.source('x')), isTrue);
    expect(SecretKeys.isOwned(SecretKeys.databaseKey), isTrue);
    expect(SecretKeys.isOwned('other.app.token'), isFalse);
  });
}
