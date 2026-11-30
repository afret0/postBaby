import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/postman/postman_codec.dart';

void main() {
  group('response examples', () {
    const now = 1700000000000;
    Collection col() => Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Demo',
        description: '',
        folderDocs: '{}',
        sortKey: 0,
        createAt: now,
        updateAt: now);
    Request reqWith(List<RequestExample> examples) => Request(
        id: 'r1',
        collectionId: 'c1',
        name: 'Q',
        method: 'POST',
        url: 'https://a/q',
        headers: '[]',
        params: '[]',
        bodyMode: 'json',
        body: '{}',
        description: '',
        examples: RequestExample.listToJson(examples),
        folderPath: '[]',
        sortKey: 0,
        createAt: now,
        updateAt: now);
    final example = RequestExample(
        id: 'e1',
        name: '成功',
        status: 200,
        statusText: 'OK',
        headers: [
          {'key': 'Content-Type', 'value': 'application/json'},
        ],
        body: '{"code":1}',
        createAt: now,
        updateAt: now);

    test('export maps examples to v2.1 response[]', () {
      final exported =
          PostmanCodec.exportCollection(col(), [reqWith([example])]);
      final item = (exported['item'] as List).single as Map<String, dynamic>;
      final r = (item['response'] as List).single as Map<String, dynamic>;
      expect(r['name'], '成功');
      expect(r['code'], 200);
      expect(r['status'], 'OK');
      expect(r['header'], [
        {'key': 'Content-Type', 'value': 'application/json'},
      ]);
      expect(r['body'], '{"code":1}');
    });

    test('no examples exports empty response list', () {
      final exported = PostmanCodec.exportCollection(col(), [reqWith([])]);
      final item = (exported['item'] as List).single as Map<String, dynamic>;
      expect(item['response'], isEmpty);
    });

    test('import reads response[] into examples', () {
      final json = {
        'info': {'name': 'D', 'schema': PostmanCodec.collectionSchema},
        'item': [
          {
            'name': 'Q',
            'request': {'method': 'GET', 'url': 'https://a/q'},
            'response': [
              {
                'name': '模拟成功',
                'code': 200,
                'status': 'OK',
                'header': [
                  {'key': 'X', 'value': '1'},
                ],
                'body': '{"ok":true}',
              },
            ],
          },
        ],
      };
      final imported = PostmanCodec.importCollection(json, now)!;
      final examples =
          RequestExample.listFromJson(imported.requests.single.examples);
      expect(examples.single.name, '模拟成功');
      expect(examples.single.status, 200);
      expect(examples.single.statusText, 'OK');
      expect(examples.single.headers, [
        {'key': 'X', 'value': '1'},
      ]);
      expect(examples.single.body, '{"ok":true}');
    });

    test('export then import roundtrips example content', () {
      final exported =
          PostmanCodec.exportCollection(col(), [reqWith([example])]);
      final imported = PostmanCodec.importCollection(exported, now)!;
      final back =
          RequestExample.listFromJson(imported.requests.single.examples)
              .single;
      expect(back.name, example.name);
      expect(back.status, example.status);
      expect(back.statusText, example.statusText);
      expect(back.headers, example.headers);
      expect(back.body, example.body);
    });

    test('import caps examples at maxPerRequest', () {
      final json = {
        'info': {'name': 'D', 'schema': PostmanCodec.collectionSchema},
        'item': [
          {
            'name': 'Q',
            'request': {'method': 'GET', 'url': 'https://a/q'},
            'response': [
              for (var i = 0; i < RequestExample.maxPerRequest + 5; i++)
                {'name': 'e$i', 'code': 200, 'body': '$i'},
            ],
          },
        ],
      };
      final imported = PostmanCodec.importCollection(json, now)!;
      final examples =
          RequestExample.listFromJson(imported.requests.single.examples);
      expect(examples.length, RequestExample.maxPerRequest);
      expect(examples.last.name, 'e${RequestExample.maxPerRequest - 1}');
    });
  });

  group('postman codec roundtrip', () {
    test('export then import preserves requests', () {
      const now = 1700000000000;
      final collection = Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Demo',
        description: 'desc',
        folderDocs: '{}',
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
        examples: '[]',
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
        folderDocs: '{}',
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
        examples: '[]',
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
            'description': '文件夹说明',
            'item': [
              {
                'name': 'sub',
                'description': {'content': '对象形式说明', 'type': 'text/plain'},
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
      expect(FolderDocs.decode(imported.collections.single.folderDocs),
          {'internal': '文件夹说明', 'internal/sub': '对象形式说明'});
    });

    test('export rebuilds folder tree and roundtrips', () {
      const now = 1700000000000;
      final collection = Collection(
        id: 'c1',
        workspaceId: 'w1',
        name: 'Tree',
        description: '',
        folderDocs: FolderDocs.encode({
          'internal': '内层说明',
          'internal/sub': '深层说明',
        }),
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
            examples: '[]',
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

      expect(internal['description'], '内层说明');
      expect((internalChildren.first as Map)['description'], '深层说明');
      expect((internalChildren.last as Map).containsKey('description'), false);
      expect((items.last as Map).containsKey('description'), false);

      final imported = PostmanCodec.importCollection(
          jsonDecode(jsonEncode(exported)) as Map<String, dynamic>, now);
      expect(imported!.requests.map((r) => r.folderPath).toList(),
          ['["internal","sub"]', '["internal"]', '[]']);
      expect(FolderDocs.decode(imported.collections.single.folderDocs),
          {'internal': '内层说明', 'internal/sub': '深层说明'});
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