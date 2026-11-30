import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/state/manage_server.dart';
import 'package:postbaby/sync/sync_engine.dart';

void main() {
  const base = 1700000000000;
  var now = base;
  late AppDb db;
  late AppState state;
  late ManageServer server;

  setUp(() async {
    now = base;
    db = AppDb(NativeDatabase.memory(), clock: () => now);
    state = AppState(db, SyncEngine(db));
    server = state.manageApi;
    await server.reload(portOverride: 0);
    expect(server.running, isTrue);
  });

  tearDown(() async {
    await server.stop();
    await state.sync.requestSync('manual');
    state.dispose();
    await db.close();
  });

  Future<(int, Map<String, dynamic>)> call(String method, String path,
      {Object? body, String? host}) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(
          method, Uri.parse('http://127.0.0.1:${server.port}$path'));
      if (host != null) {
        req.headers.set('host', host);
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      return (res.statusCode, jsonDecode(text) as Map<String, dynamic>);
    } finally {
      client.close(force: true);
    }
  }

  Map<String, dynamic> putBody({
    String name = 'Get',
    List<String> folderPath = const ['asset-v1', 'beanSvc'],
    String body = '{"uid":"1"}',
    List<Map<String, dynamic>>? examples,
    String? id,
  }) =>
      {
        'workspaceName': 'guoguo',
        'collectionName': 'asset',
        'name': name,
        'method': 'post',
        'url': '{{host}}:{{asset_v1_port}}/asset.BeanSvc/Get',
        'folderPath': folderPath,
        'headers': [
          {'key': 'Content-Type', 'value': 'application/json'},
        ],
        'bodyMode': 'json',
        'body': body,
        'description': 'desc',
        'id': ?id,
        'examples': examples ??
            [
              {
                'id': 'proto-example',
                'name': 'proto 示例',
                'status': 200,
                'headers': [
                  {'key': 'Content-Type', 'value': 'application/json'},
                ],
                'body': '{"count":0}',
                'createAt': base,
                'updateAt': base,
              },
            ],
      };

  Future<Request> reqRow(String id) =>
      (db.select(db.requests)..where((t) => t.id.equals(id))).getSingle();

  test('PUT 自动建工作空间/集合/目录并写入示例，tree 与 payload 可读', () async {
    final (status, created) =
        await call('PUT', '/api/manage/requests', body: putBody());
    expect(status, 200);
    expect(created['created'], isTrue);
    final id = created['id'] as String;

    final (treeStatus, tree) = await call('GET', '/api/manage/tree');
    expect(treeStatus, 200);
    expect((tree['workspaces'] as List).single['name'], 'guoguo');
    expect((tree['collections'] as List).single['name'], 'asset');
    final meta = (tree['requests'] as List).single as Map<String, dynamic>;
    expect(meta['method'], 'POST');
    expect(jsonDecode(meta['folderPath'] as String), ['asset-v1', 'beanSvc']);

    final (payloadStatus, payload) =
        await call('GET', '/api/manage/requests/$id');
    expect(payloadStatus, 200);
    final header = (payload['headers'] as List).single as Map<String, dynamic>;
    expect(header['enabled'], isTrue);
    final example =
        (payload['examples'] as List).single as Map<String, dynamic>;
    expect(example['id'], 'proto-example');
    expect(example['status'], 200);
    expect(example['createAt'], base);
    expect(example['updateAt'], base);
    expect(payload['bodyMode'], 'json');
  });

  test('tree 集合 meta 透传文件夹说明，空说明省略键', () async {
    final (status, created) =
        await call('PUT', '/api/manage/requests', body: putBody());
    expect(status, 200);
    final (_, tree) = await call('GET', '/api/manage/tree');
    final colMeta =
        (tree['collections'] as List).single as Map<String, dynamic>;
    expect(colMeta.containsKey('folderDocs'), isFalse);

    final colId = colMeta['id'] as String;
    now += 1000;
    await db.updateFolderDoc(colId, ['asset-v1'], '资产服务');
    final (_, tree2) = await call('GET', '/api/manage/tree');
    final colMeta2 =
        (tree2['collections'] as List).single as Map<String, dynamic>;
    expect(FolderDocs.decode(colMeta2['folderDocs'] as String),
        {'asset-v1': '资产服务'});
  });

  test('同内容重放幂等：不 bump updateAt 不记历史，内容变化才写入', () async {
    final (_, created) =
        await call('PUT', '/api/manage/requests', body: putBody());
    final id = created['id'] as String;
    now += 1000;
    final (status, again) =
        await call('PUT', '/api/manage/requests', body: putBody());
    expect(status, 200);
    expect(again['id'], id);
    expect(again['created'], isFalse);
    expect(again['unchanged'], isTrue);
    expect((await reqRow(id)).updateAt, base);
    expect(await db.historyPage(recordId: id), hasLength(1));

    now += 1000;
    final (_, changed) = await call('PUT', '/api/manage/requests',
        body: putBody(body: '{"uid":"2"}'));
    expect(changed['id'], id);
    expect(changed['created'], isFalse);
    expect((await reqRow(id)).updateAt, base + 2000);
    expect(await db.historyPage(recordId: id), hasLength(2));
  });

  test('同名请求不同目录互不覆盖，显式 id 可跨目录更新', () async {
    final (_, first) =
        await call('PUT', '/api/manage/requests', body: putBody());
    final (_, second) = await call('PUT', '/api/manage/requests',
        body: putBody(folderPath: ['other']));
    expect(second['created'], isTrue);
    expect(second['id'], isNot(first['id']));
    expect(await db.allRequests(), hasLength(2));

    final movedId = first['id'] as String;
    final (_, moved) = await call('PUT', '/api/manage/requests',
        body: putBody(id: movedId, folderPath: ['moved'], name: 'Get2'));
    expect(moved['id'], movedId);
    expect(moved['created'], isFalse);
    final row = await reqRow(movedId);
    expect(row.name, 'Get2');
    expect(jsonDecode(row.folderPath), ['moved']);
    expect(await db.allRequests(), hasLength(2));
  });

  test('示例缺省 id/name/时间戳自动补齐，超上限拒绝', () async {
    final (_, created) = await call('PUT', '/api/manage/requests',
        body: putBody(examples: [
          {'body': '{}'},
        ]));
    final id = created['id'] as String;
    final (_, payload) = await call('GET', '/api/manage/requests/$id');
    final example =
        (payload['examples'] as List).single as Map<String, dynamic>;
    expect(example['id'], isNotEmpty);
    expect(example['name'], 'Get');
    expect(example['createAt'], base);

    final (status, err) = await call('PUT', '/api/manage/requests',
        body: putBody(examples: [
          for (var i = 0; i < 21; i++) {'body': '{}'},
        ]));
    expect(status, 400);
    expect(err['error'], contains('20'));
  });

  test('DELETE request 删除并立墓碑，collection 级联', () async {
    final (_, created) =
        await call('PUT', '/api/manage/requests', body: putBody());
    final id = created['id'] as String;
    final (status, ok) = await call('DELETE', '/api/manage/records',
        body: {'kind': 'request', 'id': id});
    expect(status, 200);
    expect(ok['ok'], isTrue);
    expect(await db.allRequests(), isEmpty);
    final tombstones = await db.select(db.tombstones).get();
    expect(tombstones.map((t) => t.id), contains(id));

    final (_, again) =
        await call('PUT', '/api/manage/requests', body: putBody());
    final collectionId = again['collectionId'] as String;
    final (colStatus, _) = await call('DELETE', '/api/manage/records',
        body: {'kind': 'collection', 'id': collectionId});
    expect(colStatus, 200);
    expect(await db.allRequests(), isEmpty);
    expect(await db.allCollections(), isEmpty);
  });

  test('非回环 Host、非法 bodyMode、空目录段都被拒绝', () async {
    final (hostStatus, _) = await call('GET', '/api/manage/tree',
        host: 'evil.example.com');
    expect(hostStatus, 403);

    final badMode = putBody();
    badMode['bodyMode'] = 'xml';
    final (modeStatus, _) =
        await call('PUT', '/api/manage/requests', body: badMode);
    expect(modeStatus, 400);

    final badFolder = putBody();
    badFolder['folderPath'] = ['asset-v1', ''];
    final (folderStatus, _) =
        await call('PUT', '/api/manage/requests', body: badFolder);
    expect(folderStatus, 400);

    final (missingStatus, _) =
        await call('GET', '/api/manage/requests/nope');
    expect(missingStatus, 404);
  });

  test('端口设置被读取，关闭后 reload 停服', () async {
    final runningPort = server.port;
    await db.setSetting(AppDb.manageApiPortKey, '$runningPort');
    await server.reload();
    expect(server.running, isTrue);
    expect(server.port, runningPort);
    await db.setSetting(AppDb.manageApiEnabledKey, 'false');
    await server.reload();
    expect(server.running, isFalse);
  });
}