import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postbaby/sync/server_store.dart';

void main() {
  test('normalizeBaseUrl 自动补 scheme：域名 https，ip/端口/localhost http', () {
    expect(ServerStore.normalizeBaseUrl(' api-doc.example.com/ '),
        'https://api-doc.example.com');
    expect(ServerStore.normalizeBaseUrl('api-doc.example.com:443'),
        'https://api-doc.example.com:443');
    expect(ServerStore.normalizeBaseUrl('api-doc.example.com:8090'),
        'http://api-doc.example.com:8090');
    expect(ServerStore.normalizeBaseUrl('192.168.1.5'),
        'http://192.168.1.5');
    expect(ServerStore.normalizeBaseUrl('192.168.1.5:8090'),
        'http://192.168.1.5:8090');
    expect(ServerStore.normalizeBaseUrl('localhost:8090'),
        'http://localhost:8090');
    expect(ServerStore.normalizeBaseUrl('mbp-2023.local'),
        'http://mbp-2023.local');
    expect(ServerStore.normalizeBaseUrl('[::1]:8090'), 'http://[::1]:8090');
    expect(ServerStore.normalizeBaseUrl('https://a.example.com///'),
        'https://a.example.com');
    expect(ServerStore.normalizeBaseUrl('http://a.example.com/'),
        'http://a.example.com');
    expect(ServerStore.normalizeBaseUrl('  '), '');
    expect(ServerStore.hasScheme('https://a.example.com'), true);
    expect(ServerStore.hasScheme('http://a.example.com'), true);
    expect(ServerStore.hasScheme('a.example.com'), false);
  });

  test('displayAddress 去掉可推断的 scheme，保留显式非默认 scheme', () {
    expect(ServerStore.displayAddress('https://api-doc.example.com'),
        'api-doc.example.com');
    expect(ServerStore.displayAddress('http://192.168.1.5:8090/'),
        '192.168.1.5:8090');
    expect(ServerStore.displayAddress('http://localhost:8090'),
        'localhost:8090');
    expect(ServerStore.displayAddress('https://api.example.com:8090'),
        'https://api.example.com:8090');
    expect(ServerStore.displayAddress('http://api.example.com'),
        'http://api.example.com');
    expect(ServerStore.displayAddress(' 192.168.1.5:8090 '),
        '192.168.1.5:8090');
    expect(ServerStore.displayAddress('  '), '');
  });

  test('缺 scheme 构造后自动补全并正常探活', () async {
    final seen = <Uri>[];
    final store = ServerStore(
      baseUrl: 'api-doc.example.com',
      token: 't',
      client: MockClient((request) async {
        seen.add(request.url);
        return http.Response('{}', 200);
      }),
    );
    expect(store.baseUrl, 'https://api-doc.example.com');
    await store.ensureReady();
    expect(seen.single.toString(), 'https://api-doc.example.com/api/me');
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