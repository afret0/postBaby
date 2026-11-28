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
        folderPath: '[]',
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
        folderPath: '[]',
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

    test('nested folders import keeps folderPath and order', () {
      const now = 1700000000000;
      final json = {
        'info': {'name': 'Tree', 'schema': PostmanCodec.collectionSchema},
        'item': [
          {
            'name': 'internal',
            'item': [
              {
                'name': 'sub',
                'item': [
                  {
                    'name': 'deep',
                    'request': {'method': 'GET', 'url': 'https://a/deep'},
                  },
                ],
              },
              {
                'name': 'list',
                'request': {'method': 'POST', 'url': 'https://a/list'},
              },
            ],
          },
          {
            'name': 'ping',
            'request': {'method': 'GET', 'url': 'https://a/ping'},
          },
        ],
      };
      final imported = PostmanCodec.importCollection(json, now);
      expect(imported, isNotNull);
      final requests = imported!.requests;
      expect(requests.map((r) => r.name).toList(), ['deep', 'list', 'ping']);
      expect(requests.map((r) => r.folderPath).toList(),
          ['["internal","sub"]', '["internal"]', '[]']);
      expect(requests.map((r) => r.sortKey).toList(), [0, 1, 2]);
    });

    test('export rebuilds folder tree and roundtrips', () {
      const now = 1700000000000;
      final collection = Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Tree',
        description: '',
        sortKey: 0,
        createAt: now,
        updateAt: now,
      );
      Request req(String id, String name, String folderPath, int order) =>
          Request(
            id: id,
            collectionId: 'c1',
            name: name,
            method: 'GET',
            url: 'https://a/$id',
            headers: '[]',
            params: '[]',
            bodyMode: 'none',
            body: '',
            description: '',
            folderPath: folderPath,
            sortKey: order,
            createAt: now,
            updateAt: now,
          );
      final exported = PostmanCodec.exportCollection(collection, [
        req('r1', 'deep', '["internal","sub"]', 0),
        req('r2', 'list', '["internal"]', 1),
        req('r3', 'ping', '[]', 2),
      ]);
      final items = exported['item'] as List;
      expect(items.length, 2);
      final internal = items.first as Map<String, dynamic>;
      expect(internal['name'], 'internal');
      final internalChildren = internal['item'] as List;
      expect(internalChildren.length, 2);
      expect((internalChildren.first as Map)['name'], 'sub');
      expect(((internalChildren.first as Map)['item'] as List).single['name'],
          'deep');
      expect((internalChildren.last as Map)['name'], 'list');
      expect((items.last as Map)['name'], 'ping');

      final imported = PostmanCodec.importCollection(
          jsonDecode(jsonEncode(exported)) as Map<String, dynamic>, now);
      expect(imported!.requests.map((r) => r.folderPath).toList(),
          ['["internal","sub"]', '["internal"]', '[]']);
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