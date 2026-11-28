import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postbaby/sync/server_store.dart';

void main() {
  test('normalizeBaseUrl 只清理不补 scheme', () {
    expect(ServerStore.normalizeBaseUrl(' api-doc.example.com/ '),
        'api-doc.example.com');
    expect(ServerStore.normalizeBaseUrl('https://a.example.com///'),
        'https://a.example.com');
    expect(ServerStore.hasScheme('https://a.example.com'), true);
    expect(ServerStore.hasScheme('http://a.example.com'), true);
    expect(ServerStore.hasScheme('a.example.com'), false);
  });

  test('缺 scheme 探活直接报错', () async {
    final store = ServerStore(
      baseUrl: 'api-doc.example.com',
      token: 't',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await expectLater(
        store.ensureReady(),
        throwsA(predicate(
            (e) => '$e'.contains('must start with http:// or https://'))));
  });

  test('GET 遇 308 不跟随直接报错并给出最终地址', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      return http.Response('', 308,
          headers: {'location': 'https://api.example.com/api/me'});
    });
    final store = ServerStore(
        baseUrl: 'http://api.example.com', token: 't', client: client);
    await expectLater(
        store.ensureReady(),
        throwsA(predicate(
            (e) => '$e'.contains('https://api.example.com/api/me'))));
    expect(seen.length, 1);
    expect(seen.single.followRedirects, false);
    expect(seen.single.headers['Authorization'], 'Bearer t');
  });

  test('PUT 遇重定向报错且凭证在请求上', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      return http.Response('', 308,
          headers: {'location': 'https://api.example.com/api/sync/file'});
    });
    final store = ServerStore(
        baseUrl: 'http://api.example.com', token: 't', client: client);
    await expectLater(
        store.write('a.json', Uint8List.fromList(utf8.encode('{"x":1}'))),
        throwsA(predicate((e) => '$e'.contains('change server url'))));
    expect(seen.single.method, 'PUT');
    expect(seen.single.headers['Authorization'], 'Bearer t');
    expect(seen.single.body, '{"x":1}');
  });

  test('login 遇重定向报错', () async {
    final client = MockClient((request) async => http.Response('', 308,
        headers: {'location': 'https://api.example.com/api/login'}));
    final auth =
        ServerAuthClient('http://api.example.com', client: client);
    await expectLater(auth.login('admin', 'pw'),
        throwsA(predicate((e) => '$e'.contains('change server url'))));
  });

  test('正常 200 读写与登录不受影响', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/api/login') {
        return http.Response('{"token":"abc"}', 200);
      }
      if (request.method == 'PUT') {
        return http.Response('{}', 200, headers: {'etag': '"e1"'});
      }
      return http.Response('{"id":"u"}', 200);
    });
    final auth = ServerAuthClient('https://api.example.com', client: client);
    expect(await auth.login('admin', 'pw'), 'abc');
    final store = ServerStore(
        baseUrl: 'https://api.example.com', token: 't', client: client);
    await store.ensureReady();
    expect(
        await store.write(
            'a.json', Uint8List.fromList(utf8.encode('{"x":1}'))),
        '"e1"');
    final read = await store.read('a.json');
    expect(read.object, isNotNull);
  });

  test('401 仍报令牌无效', () async {
    final store = ServerStore(
      baseUrl: 'https://api.example.com',
      token: 't',
      client: MockClient(
          (_) async => http.Response('{"error":"unauthorized"}', 401)),
    );
    await expectLater(store.ensureReady(),
        throwsA(predicate((e) => '$e'.contains('token invalid'))));
  });
}