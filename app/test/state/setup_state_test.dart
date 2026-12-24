import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/setup_service.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:av_disaster_response/state/setup_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/fakes.dart';

/// A source whose connection test answers [status] and counts the tests.
final class _ScriptedSource implements DeviceSource {
  _ScriptedSource(this.id, this.kind, this.world);

  @override
  final String id;

  @override
  final SourceKind kind;

  final _World world;

  @override
  Future<SourceHealth> testConnection() async {
    world.tests++;
    return SourceHealth(sourceId: id, status: world.status);
  }

  @override
  Future<SourceSnapshot> poll() async => SourceSnapshot(
    sourceId: id,
    fetchedAt: DateTime.utc(2026, 12, 23),
    health: SourceHealth(sourceId: id, status: SourceStatus.ok),
  );

  @override
  Stream<SourceSnapshot>? watch() => null;

  @override
  Future<void> close() async {}
}

class _World {
  SourceStatus status = SourceStatus.authFailed;
  int tests = 0;
}

SourceConfig _gve({
  String url = 'https://gve.example.edu',
  String user = 'av-reader',
  List<String> types = const [],
}) => SourceConfig(
  id: 'gve',
  kind: SourceKind.gve,
  label: 'GVE',
  baseUrl: Uri.parse(url),
  options: {'username': user, if (types.isNotEmpty) 'deviceTypes': types},
);

void main() {
  late _World world;
  late SetupState state;
  late MemorySecretStore secrets;

  setUp(() async {
    world = _World();
    secrets = MemorySecretStore();
    final (_, config) = await configured(testCampus());
    final registry = SourceRegistry(
      secrets: secrets,
      deviceFactories: {
        SourceKind.gve: (c, _) => _ScriptedSource(c.id, c.kind, world),
      },
    );
    state = SetupState(
      setup: SetupService(config: config, registry: registry, secrets: secrets),
      config: config,
    );
    addTearDown(state.dispose);
    // A saved GVE source whose sign-in was rejected.
    await state.saveSource(_gve(), secret: 'old-password');
    await state.testSource(state.config.sourceById('gve')!);
    expect(state.testResults['gve']?.status, SourceStatus.authFailed);
  });

  test('a new password drops the rejected result', () async {
    var notified = 0;
    state.addListener(() => notified++);
    await state.saveSource(
      state.config.sourceById('gve')!,
      secret: 'new-password',
    );
    expect(state.testResults, isNot(contains('gve')));
    expect(notified, greaterThan(0));
    expect(world.tests, 1, reason: 'nothing is tested again by itself');
  });

  test('a new address drops the rejected result', () async {
    await state.saveSource(
      _gve(url: 'https://gve2.example.edu'),
      secret: 'old-password',
      secretTested: true,
    );
    expect(state.testResults, isNot(contains('gve')));
  });

  test('a new user name drops the rejected result', () async {
    final saved = state.config.sourceById('gve')!;
    await state.saveSource(
      saved.copyWith(options: {...saved.options, 'username': 'av-other'}),
    );
    expect(state.testResults, isNot(contains('gve')));
  });

  test('other changes keep the rejection, so it is not retried', () async {
    final saved = state.config.sourceById('gve')!;
    await state.saveSource(
      saved.copyWith(
        label: 'GVE main',
        options: {
          ...saved.options,
          'deviceTypes': ['Video_Projector'],
        },
      ),
    );
    expect(state.testResults['gve']?.status, SourceStatus.authFailed);
  });

  test('the secret just tested keeps its result when saved', () async {
    world.status = SourceStatus.ok;
    final edited = _gve(user: 'av-other');
    await state.testSource(edited, secret: 'typed-password');
    await state.saveSource(
      edited,
      secret: 'typed-password',
      secretTested: true,
    );
    // The user name differs from the saved source, so the result goes
    // anyway: the caller can only vouch for the secret.
    expect(state.testResults, isNot(contains('gve')));

    world.status = SourceStatus.authFailed;
    final same = state.config.sourceById('gve')!;
    await state.testSource(same, secret: 'typed-again');
    await state.saveSource(same, secret: 'typed-again', secretTested: true);
    expect(state.testResults['gve']?.status, SourceStatus.authFailed);
  });

  test('sign-in changes are told apart from other edits', () {
    final a = _gve();
    expect(SetupState.signInChanged(a, a.copyWith(label: 'Other')), isFalse);
    expect(SetupState.signInChanged(a, _gve(types: ['Display'])), isFalse);
    expect(SetupState.signInChanged(a, _gve(user: 'x')), isTrue);
    expect(
      SetupState.signInChanged(a, _gve(url: 'https://other.example.edu')),
      isTrue,
    );
    expect(
      SetupState.signInChanged(a, a.copyWith(kind: SourceKind.avsm)),
      isTrue,
    );
  });
}
