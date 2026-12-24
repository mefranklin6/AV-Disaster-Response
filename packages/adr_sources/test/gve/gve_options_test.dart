import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:test/test.dart';

SourceConfig config(Map<String, Object?> options) => SourceConfig(
  id: 'gve',
  kind: SourceKind.gve,
  label: 'GVE',
  baseUrl: Uri.parse('https://gve.example.edu'),
  options: options,
  secretRef: 'gve-password',
);

void main() {
  group('GveOptions.fromConfig', () {
    test('defaults', () {
      final options = GveOptions.fromConfig(config({'username': ' svc '}));
      expect(options.username, 'svc');
      expect(options.deviceTypes, isEmpty);
      expect(options.ignoreRooms, isEmpty);
      expect(options.includeControllers, isTrue);
      expect(options.lookupModels, isTrue);
      expect(options.includesDeviceType(null), isTrue);
    });

    test('lists, comma-separated text and flags', () {
      final options = GveOptions.fromConfig(
        config({
          'username': 'svc',
          'deviceTypes': 'Video_Projector, Switcher',
          'ignoreRooms': ['SCI 101', 'Art-220', ''],
          'includeControllers': false,
          'lookupModels': false,
        }),
      );
      expect(options.deviceTypes, {'VIDEO_PROJECTOR', 'SWITCHER'});
      expect(options.ignoreRooms, {'SCI101', 'ART220'});
      expect(options.includeControllers, isFalse);
      expect(options.lookupModels, isFalse);
      expect(options.includesDeviceType('video_projector'), isTrue);
      expect(options.includesDeviceType('Scaler'), isFalse);
      expect(options.includesDeviceType(null), isFalse);
      expect(options.ignoresRoom('sci_101'), isTrue);
      expect(options.ignoresRoom('SCI 102'), isFalse);
    });

    test('option keys survive SourceConfig secret stripping', () {
      final c = config({
        'username': 'svc',
        'deviceTypes': ['Switcher'],
        'ignoreRooms': ['SCI 101'],
        'includeControllers': false,
        'lookupModels': false,
      });
      expect(c.options.keys, hasLength(5));
    });

    for (final (name, options) in [
      ('missing user name', <String, Object?>{}),
      ('blank user name', {'username': '  '}),
      ('numeric deviceTypes', {'username': 'svc', 'deviceTypes': 3}),
      (
        'non-text ignoreRooms',
        {
          'username': 'svc',
          'ignoreRooms': [1],
        },
      ),
      ('text flag', {'username': 'svc', 'includeControllers': 'no'}),
    ]) {
      test('$name is a configuration error', () {
        expect(
          () => GveOptions.fromConfig(config(options)),
          throwsA(
            isA<SourceConfigException>().having(
              (e) => e.sourceId,
              'sourceId',
              'gve',
            ),
          ),
        );
      });
    }
  });

  test('normalizeRoomName', () {
    expect(GveOptions.normalizeRoomName(' sci - 101 '), 'SCI101');
    expect(GveOptions.normalizeRoomName('Science_Hall 101'), 'SCIENCEHALL101');
  });

  group('GveCookieJar', () {
    test('keeps every cookie, including folded headers with Expires', () {
      final jar = GveCookieJar()
        ..absorb(
          'Ticket=abc123; Path=/; HttpOnly,Locale=en-US; Path=/; '
          'Expires=Wed, 01 Jan 2031 00:00:00 GMT, Other="q v"; Secure',
        );
      expect(jar.length, 3);
      expect(jar.header, 'Ticket=abc123; Locale=en-US; Other="q v"');
    });

    test('later cookies replace earlier ones; empty or expired remove', () {
      final jar = GveCookieJar()
        ..absorb('A=1, B=2, C=3')
        ..absorb('A=9')
        ..absorb('B=; Path=/')
        ..absorb('C=3; Max-Age=0');
      expect(jar.header, 'A=9');
    });

    test('ignores junk and never shows values', () {
      final jar = GveCookieJar()
        ..absorb(null)
        ..absorb('')
        ..absorb('=novalue; noequals')
        ..absorb('Session=s3cr3t-value');
      expect(jar.length, 1);
      expect(jar.toString(), isNot(contains('s3cr3t')));
      expect(jar.toString(), isNot(contains('Session')));
      jar.clear();
      expect(jar.isEmpty, isTrue);
      expect(jar.header, isNull);
    });
  });
}
