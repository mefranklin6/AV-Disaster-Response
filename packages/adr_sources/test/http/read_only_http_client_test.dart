import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:adr_sources/adr_sources.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A fake server that records every request that reaches it.
class Recorder {
  final List<http.Request> requests = [];

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    return handler(request);
  });

  Future<http.Response> Function(http.Request) handler = (request) async =>
      http.Response('{"ok": true}', 200, request: request);
}

final Uri gveBase = Uri.parse('https://gve.campus.example.edu');

void main() {
  late Recorder server;

  setUp(() => server = Recorder());

  ReadOnlyHttpClient client({
    List<AllowedWrite> allowed = const [],
    bool loopback = false,
    Duration timeout = const Duration(seconds: 5),
  }) => ReadOnlyHttpClient(
    inner: server.client,
    allowedWrites: allowed,
    allowInsecureLoopback: loopback,
    timeout: timeout,
    sourceId: 'gve-main',
  );

  group('methods', () {
    test('GET and HEAD are sent', () async {
      final c = client();
      await c.get(gveBase.resolve('/GVE/api/rooms'));
      await c.head(gveBase.resolve('/GVE/api/rooms'));
      expect(server.requests.map((r) => r.method), ['GET', 'HEAD']);
    });

    for (final method in ['POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS']) {
      test('$method is blocked before it is sent', () async {
        final c = client();
        final request = http.Request(
          method,
          gveBase.resolve('/GVE/api/devices/1'),
        );
        await expectLater(
          c.send(request),
          throwsA(
            isA<ReadOnlyViolation>()
                .having((e) => e.method, 'method', method)
                .having((e) => e.path, 'path', '/GVE/api/devices/1')
                .having((e) => e.sourceId, 'sourceId', 'gve-main'),
          ),
        );
        expect(server.requests, isEmpty);
      });
    }

    test('the convenience write methods are blocked too', () async {
      final c = client();
      final url = gveBase.resolve('/GVE/api/devices/1');
      await expectLater(c.post(url), throwsA(isA<ReadOnlyViolation>()));
      await expectLater(c.put(url), throwsA(isA<ReadOnlyViolation>()));
      await expectLater(c.patch(url), throwsA(isA<ReadOnlyViolation>()));
      await expectLater(c.delete(url), throwsA(isA<ReadOnlyViolation>()));
      expect(server.requests, isEmpty);
    });

    test('an allow-listed login POST is sent', () async {
      final c = client(allowed: const [AllowedWrite('POST', '/GVE/api/auth')]);
      final response = await c.post(
        gveBase.resolve('/GVE/api/auth?lang=en'),
        body: '{"user":"svc"}',
      );
      expect(response.statusCode, 200);
      expect(server.requests.single.method, 'POST');
    });

    test('the allow-list matches method and path exactly', () async {
      final c = client(allowed: const [AllowedWrite('POST', '/GVE/api/auth')]);
      for (final (method, path) in [
        ('PUT', '/GVE/api/auth'),
        ('POST', '/GVE/api/auth/reset'),
        ('POST', '/GVE/api/Auth'),
        ('POST', '/GVE/api/auth/'),
        ('DELETE', '/GVE/api/auth'),
      ]) {
        await expectLater(
          c.send(http.Request(method, gveBase.resolve(path))),
          throwsA(isA<ReadOnlyViolation>()),
          reason: '$method $path',
        );
      }
      expect(server.requests, isEmpty);
    });
  });

  group('transport', () {
    test('plain http to a campus host is refused', () async {
      await expectLater(
        client(loopback: true).get(Uri.parse('http://gve.campus.example.edu/')),
        throwsA(isA<SourceConfigException>()),
      );
      expect(server.requests, isEmpty);
    });

    test('plain http to loopback is refused without the flag', () async {
      for (final url in [
        'http://localhost:8080/',
        'http://127.0.0.1:8080/',
        'http://[::1]:8080/',
      ]) {
        await expectLater(
          client().get(Uri.parse(url)),
          throwsA(isA<SourceConfigException>()),
          reason: url,
        );
      }
      expect(server.requests, isEmpty);
    });

    test('plain http to loopback is allowed with the flag', () async {
      final c = client(loopback: true);
      for (final url in [
        'http://localhost:8080/',
        'http://127.0.0.1:8080/',
        'http://[::1]:8080/',
      ]) {
        await c.get(Uri.parse(url));
      }
      expect(server.requests, hasLength(3));
    });

    test('other schemes are refused', () async {
      await expectLater(
        client().get(Uri.parse('ftp://gve.campus.example.edu/')),
        throwsA(isA<SourceConfigException>()),
      );
    });

    test('isLoopbackHost', () {
      expect(ReadOnlyHttpClient.isLoopbackHost('LOCALHOST'), isTrue);
      expect(ReadOnlyHttpClient.isLoopbackHost('127.10.0.1'), isTrue);
      expect(ReadOnlyHttpClient.isLoopbackHost('::1'), isTrue);
      expect(ReadOnlyHttpClient.isLoopbackHost('10.0.0.1'), isFalse);
      expect(
        ReadOnlyHttpClient.isLoopbackHost('localhost.evil.example'),
        isFalse,
      );
    });

    test('sets the identifying User-Agent, overriding any other', () async {
      await client().get(
        gveBase.resolve('/x'),
        headers: {'User-Agent': 'curl/8'},
      );
      expect(server.requests.single.headers['User-Agent'], adrUserAgent);
      expect(adrUserAgent, startsWith('AV-Disaster-Response/'));
    });

    test('a slow server becomes SourceUnreachableException', () async {
      server.handler = (request) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        return http.Response('', 200);
      };
      await expectLater(
        client(timeout: const Duration(milliseconds: 50)).get(gveBase),
        throwsA(isA<SourceUnreachableException>()),
      );
    });
  });

  group('denied paths', () {
    for (final path in [
      '/api/devices/7/reboot',
      '/api/v1/Delete/7',
      '/api/factory_reset',
    ]) {
      test('built-in deny blocks GET $path before it is sent', () async {
        await expectLater(
          client().get(gveBase.resolve(path)),
          throwsA(isA<ReadOnlyViolation>()),
        );
        expect(server.requests, isEmpty);
      });
    }

    test('signing out is not denied by default', () async {
      await client().get(gveBase.resolve('/logout'));
      expect(server.requests, hasLength(1));
    });

    test('an adapter can deny its own sign-out path', () async {
      final c = ReadOnlyHttpClient(
        inner: server.client,
        deniedPaths: [DeniedPath(r'^/logout$', 'revokes a pasted API key')],
      );
      await expectLater(
        c.get(gveBase.resolve('/logout')),
        throwsA(isA<ReadOnlyViolation>()),
      );
      expect(server.requests, isEmpty);
    });

    test('ordinary paths that merely contain a word are allowed', () async {
      await client().get(gveBase.resolve('/api/logouts-report/removed-items'));
      expect(server.requests, hasLength(1));
    });

    test('an adapter deny list blocks a path even when allow-listed', () async {
      final c = ReadOnlyHttpClient(
        inner: server.client,
        allowedWrites: const [AllowedWrite('POST', '/~api/entity')],
        deniedPaths: [DeniedPath(r'^/~api/entity', 'accepts writes')],
        sourceId: 'astra',
      );
      await expectLater(
        c.post(gveBase.resolve('/~api/entity')),
        throwsA(isA<ReadOnlyViolation>()),
      );
      await expectLater(
        c.get(gveBase.resolve('/~api/entity/x')),
        throwsA(isA<ReadOnlyViolation>()),
      );
      expect(server.requests, isEmpty);
    });

    test('a redirect to a denied path is refused', () async {
      server.handler = (request) async => request.url.path == '/start'
          ? http.Response('', 302, headers: {'location': '/api/reboot'})
          : http.Response('{}', 200);
      await expectLater(
        client().get(gveBase.resolve('/start')),
        throwsA(isA<ReadOnlyViolation>()),
      );
      expect(server.requests.map((r) => r.url.path), ['/start']);
    });
  });

  group('redirects', () {
    test('GET redirects are followed with each hop checked', () async {
      server.handler = (request) async => request.url.path == '/old'
          ? http.Response('', 302, headers: {'location': '/new'})
          : http.Response('done', 200);
      final response = await client().get(gveBase.resolve('/old'));
      expect(response.body, 'done');
      expect(server.requests.map((r) => r.url.path), ['/old', '/new']);
      expect(server.requests.last.headers['User-Agent'], adrUserAgent);
    });

    test('a redirect to plain http is refused', () async {
      server.handler = (request) async => http.Response(
        '',
        301,
        headers: {'location': 'http://gve.campus.example.edu/'},
      );
      await expectLater(
        client().get(gveBase),
        throwsA(isA<SourceConfigException>()),
      );
      expect(server.requests, hasLength(1));
    });

    test('credentials are dropped on a cross-origin redirect', () async {
      server.handler = (request) async => request.url.host == gveBase.host
          ? http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.net/file'},
            )
          : http.Response('ok', 200);
      await client().get(
        gveBase,
        headers: {'Authorization': 'Bearer abc', 'Cookie': 'sid=1'},
      );
      final hop = server.requests.last;
      expect(hop.url.host, 'cdn.example.net');
      expect(
        hop.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        hop.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
    });

    test('credentials are kept on a same-origin redirect', () async {
      server.handler = (request) async => request.url.path == '/a'
          ? http.Response('', 307, headers: {'location': '/b'})
          : http.Response('ok', 200);
      await client().get(
        gveBase.resolve('/a'),
        headers: {'Authorization': 'Bearer abc'},
      );
      expect(server.requests.last.headers['Authorization'], 'Bearer abc');
    });

    test('an allow-listed POST does not follow redirects', () async {
      server.handler = (request) async =>
          http.Response('', 302, headers: {'location': '/GVE/home'});
      final c = client(allowed: const [AllowedWrite('POST', '/GVE/api/auth')]);
      final response = await c.post(gveBase.resolve('/GVE/api/auth'));
      expect(response.statusCode, 302);
      expect(server.requests, hasLength(1));
    });

    test('redirect loops stop with a protocol error', () async {
      server.handler = (request) async =>
          http.Response('', 302, headers: {'location': '/loop'});
      await expectLater(
        client().get(gveBase.resolve('/loop')),
        throwsA(isA<SourceProtocolException>()),
      );
    });
  });

  group('bypass attempts', () {
    test('lower-case and mixed-case methods are blocked', () async {
      final c = client(allowed: const [AllowedWrite('POST', '/GVE/api/auth')]);
      for (final method in ['get', 'Get', 'head', 'post', 'Post', 'delete']) {
        await expectLater(
          c.send(http.Request(method, gveBase.resolve('/GVE/api/auth'))),
          throwsA(isA<ReadOnlyViolation>()),
          reason: method,
        );
      }
      expect(server.requests, isEmpty);
    });

    test('method-override headers are blocked on reads', () async {
      final c = client();
      for (final name in [
        'X-HTTP-Method-Override',
        'x-http-method',
        'X-Method-Override',
      ]) {
        await expectLater(
          c.get(
            gveBase.resolve('/GVE/api/devices/1'),
            headers: {name: 'DELETE'},
          ),
          throwsA(isA<ReadOnlyViolation>()),
          reason: name,
        );
      }
      expect(server.requests, isEmpty);
    });

    test('a _method query parameter is blocked', () async {
      await expectLater(
        client().get(gveBase.resolve('/GVE/api/devices/1?_method=DELETE')),
        throwsA(isA<ReadOnlyViolation>()),
      );
      expect(server.requests, isEmpty);
    });

    test('URLs with user info are refused', () async {
      await expectLater(
        client().get(Uri.parse('https://svc:pw@gve.campus.example.edu/')),
        throwsA(
          isA<SourceConfigException>().having(
            (e) => e.message,
            'message',
            isNot(contains('pw')),
          ),
        ),
      );
      expect(server.requests, isEmpty);
    });

    test('a streamed write is blocked before its body is read', () async {
      final request = http.StreamedRequest(
        'PUT',
        gveBase.resolve('/GVE/api/devices/1'),
      );
      unawaited(request.sink.close());
      await expectLater(
        client().send(request),
        throwsA(isA<ReadOnlyViolation>()),
      );
      expect(server.requests, isEmpty);
    });

    test(
      'a redirect cannot turn into a write or reach another scheme',
      () async {
        server.handler = (request) async => http.Response(
          '',
          302,
          headers: {'location': 'ftp://gve.campus.example.edu/x'},
        );
        await expectLater(
          client().get(gveBase),
          throwsA(isA<SourceConfigException>()),
        );
        server.requests.clear();
        server.handler = (request) async => http.Response(
          '',
          303,
          headers: {'location': '/GVE/api/devices/1?_method=DELETE'},
        );
        await expectLater(
          client().get(gveBase),
          throwsA(isA<ReadOnlyViolation>()),
        );
        expect(server.requests, hasLength(1));
      },
    );

    test('a redirect to loopback http is refused without the flag', () async {
      server.handler = (request) async => http.Response(
        '',
        302,
        headers: {'location': 'http://127.0.0.1:8080/'},
      );
      await expectLater(
        client().get(gveBase),
        throwsA(isA<SourceConfigException>()),
      );
      expect(server.requests, hasLength(1));
    });

    test('a cross-origin hop keeps only harmless headers', () async {
      server.handler = (request) async => request.url.host == gveBase.host
          ? http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.net/file'},
            )
          : http.Response('ok', 200);
      await client().get(
        gveBase,
        headers: {
          'Accept': 'application/json',
          'X-Api-Key': 'key-abc123',
          'X-Auth-Token': 'tok-1',
          'Proxy-Authorization': 'Basic abc',
        },
      );
      final hop = server.requests.last;
      expect(hop.url.host, 'cdn.example.net');
      final names = hop.headers.keys.map((k) => k.toLowerCase()).toSet();
      expect(names, containsAll(['accept', 'user-agent']));
      for (final dropped in [
        'x-api-key',
        'x-auth-token',
        'proxy-authorization',
      ]) {
        expect(names, isNot(contains(dropped)));
      }
    });

    test('credentials dropped once stay dropped on the way back', () async {
      server.handler = (request) async {
        if (request.url.host == gveBase.host && request.url.path == '/') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://sso.example.net/login'},
          );
        }
        if (request.url.host == 'sso.example.net') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://gve.campus.example.edu/back'},
          );
        }
        return http.Response('ok', 200);
      };
      await client().get(gveBase.resolve('/'), headers: {'Cookie': 'sid=1'});
      expect(server.requests.map((r) => r.url.path), ['/', '/login', '/back']);
      expect(server.requests.last.headers.containsKey('cookie'), isFalse);
    });

    test('an invalid Location is a protocol error', () async {
      server.handler = (request) async =>
          http.Response('', 302, headers: {'location': 'https://[bad'});
      await expectLater(
        client().get(gveBase),
        throwsA(isA<SourceProtocolException>()),
      );
    });
  });

  group('streamed requests', () {
    test('a streamed GET follows redirects with each hop checked', () async {
      final seen = <Uri>[];
      final inner = MockClient.streaming((request, body) async {
        await body.drain<void>();
        seen.add(request.url);
        if (request.url.path == '/stream') {
          return http.StreamedResponse(
            const Stream.empty(),
            307,
            headers: {'location': 'https://gve.campus.example.edu/live'},
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode('data: 1\n\n')),
          200,
        );
      });
      final c = ReadOnlyHttpClient(inner: inner);
      final request = http.StreamedRequest('GET', gveBase.resolve('/stream'))
        ..headers['Authorization'] = 'Bearer abc';
      unawaited(request.sink.close());
      final response = await c.send(request);
      expect(response.statusCode, 200);
      expect(seen.map((u) => u.path), ['/stream', '/live']);
    });

    test('the timeout covers headers, not a long-lived body', () async {
      final controller = StreamController<List<int>>();
      final inner = MockClient.streaming(
        (request, body) async => http.StreamedResponse(controller.stream, 200),
      );
      final c = ReadOnlyHttpClient(
        inner: inner,
        timeout: const Duration(milliseconds: 50),
      );
      final response = await c.send(http.Request('GET', gveBase));
      final body = response.stream.toBytes();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      controller
        ..add(utf8.encode('late'))
        ..close();
      expect(utf8.decode(await body), 'late');
    });

    test('getJson gives up on a body that never ends', () async {
      final inner = MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          StreamController<List<int>>().stream,
          200,
          request: request,
        ),
      );
      await expectLater(
        getJson(
          ReadOnlyHttpClient(inner: inner),
          gveBase,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<SourceUnreachableException>()),
      );
    });
  });

  group('getJson', () {
    Future<void> expectError<T>(
      Future<http.Response> Function(http.Request) handler,
    ) async {
      server.handler = handler;
      await expectLater(
        getJson(client(), gveBase.resolve('/GVE/api/rooms?token=tok-123')),
        throwsA(
          isA<T>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('/GVE/api/rooms'), isNot(contains('tok-123'))),
          ),
        ),
      );
    }

    test('decodes a JSON body', () async {
      server.handler = (request) async => http.Response(
        jsonEncode({
          'rooms': [1, 2],
        }),
        200,
      );
      expect(await getJsonObject(client(), gveBase), {
        'rooms': [1, 2],
      });
      expect(server.requests.single.headers['Accept'], 'application/json');
    });

    test('401 and 403 become SourceAuthException', () async {
      for (final code in [401, 403]) {
        await expectError<SourceAuthException>(
          (request) async => http.Response('', code, request: request),
        );
      }
    });

    test('5xx becomes SourceUnreachableException', () async {
      await expectError<SourceUnreachableException>(
        (request) async => http.Response('', 503, request: request),
      );
    });

    test('404 becomes SourceProtocolException', () async {
      await expectError<SourceProtocolException>(
        (request) async => http.Response('', 404, request: request),
      );
    });

    test('a body that is not JSON becomes SourceProtocolException', () async {
      await expectError<SourceProtocolException>(
        (request) async => http.Response('<html>', 200, request: request),
      );
    });

    test('network errors become SourceUnreachableException', () async {
      for (final error in [
        http.ClientException('connection reset'),
        const SocketException('no route'),
        TimeoutException('slow'),
      ]) {
        server.handler = (request) async => throw error;
        await expectLater(
          getJson(client(), gveBase),
          throwsA(isA<SourceUnreachableException>()),
          reason: '$error',
        );
      }
    });

    test('getJsonList rejects an object', () async {
      await expectLater(
        getJsonList(client(), gveBase),
        throwsA(isA<SourceProtocolException>()),
      );
    });
  });
}
