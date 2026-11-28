import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/postman/postman_codec.dart';

void main() {
  group('postman codec roundtrip', () {
    test('export then import preserves requests', () {
      const now = 1700000000000;
      final collection = Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Demo',
        description: 'desc',
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      final request = Request(
        id: 'r1',
        collectionId: 'c1',
        name: 'Create user',
        method: 'POST',
        url: 'https://{{host}}/users',
        headers: KvEntry.listToJson([
          KvEntry(key: 'Authorization', value: 'Bearer {{token}}'),
          KvEntry(key: 'X-Off', value: '1', enabled: false),
        ]),
        params: KvEntry.listToJson([KvEntry(key: 'dry', value: 'true')]),
        bodyMode: 'json',
        body: '{"name": "a"}',
        description: 'create',
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      final exported = PostmanCodec.exportCollection(collection, [request]);
      expect(exported['info']['name'], 'Demo');

      final imported = PostmanCodec.importCollection(
          jsonDecode(jsonEncode(exported)) as Map<String, dynamic>, now);
      expect(imported, isNotNull);
      expect(imported!.collections.single.name, 'Demo');
      final back = imported.requests.single;
      expect(back.name, 'Create user');
      expect(back.method, 'POST');
      expect(back.url, contains('/users'));
      expect(back.bodyMode, 'json');
      expect(back.body, '{"name": "a"}');
      final headers = KvEntry.listFromJson(back.headers);
      expect(headers.firstWhere((h) => h.key == 'Authorization').value,
          'Bearer {{token}}');
      expect(headers.firstWhere((h) => h.key == 'X-Off').enabled, false);
      final params = KvEntry.listFromJson(back.params);
      expect(params.any((p) => p.key == 'dry' && p.value == 'true'), true);
    });

    test('grpc request exports as raw json body', () {
      const now = 1700000000000;
      final collection = Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Grpc',
        description: '',
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      final request = Request(
        id: 'r1',
        collectionId: 'c1',
        name: 'Call',
        method: 'GRPC',
        url: '127.0.0.1:50051',
        headers: '[]',
        params: '[]',
        bodyMode: 'grpc',
        body: '{"service":"demo.Svc","method":"Call"}',
        description: '',
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      final exported = PostmanCodec.exportCollection(collection, [request]);
      final item = (exported['item'] as List).single as Map<String, dynamic>;
      final req = item['request'] as Map<String, dynamic>;
      expect(req['method'], 'GRPC');
      expect(req['body']['mode'], 'raw');
      expect(req['body']['options']['raw']['language'], 'json');
    });

    test('non-collection json rejected', () {
      expect(PostmanCodec.importCollection({'foo': 1}, 0), isNull);
    });

    test('environment export import roundtrip', () {
      const now = 1700000000000;
      final env = Environment(
        id: 'e1',
        workspaceId: 'w1',
        name: 'Dev',
        vars: KvEntry.listToJson([KvEntry(key: 'host', value: 'a.com')]),
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      final exported = PostmanCodec.exportEnvironment(env);
      final imported = PostmanCodec.importEnvironment(
          jsonDecode(jsonEncode(exported)) as Map<String, dynamic>, 'w2', now);
      expect(imported, isNotNull);
      expect(imported!.name, 'Dev');
      expect(KvEntry.listFromJson(imported.vars).single.value, 'a.com');
    });
  });
}