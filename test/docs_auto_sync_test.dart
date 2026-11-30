import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/postman/postman_codec.dart';
import 'package:postbaby/publish/docs_auto_sync.dart';

void main() {
  late AppDb db;
  late String collectionId;
  late List<http.Request> calls;
  late int Function(http.Request) responder;

  http.Client buildClient() => MockClient((request) async {
        calls.add(request);
        final status = responder(request);
        if (status == 200) {
          return http.Response(
              jsonEncode({'id': 'doc1', 'url': '/docs/doc1'}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({'error': 'boom'}), status);
      });

  setUp(() async {
    db = AppDb(NativeDatabase.memory());
    final ws = await db.createWorkspace('W');
    collectionId = await db.createCollection(ws, 'C');
    await db.createRequest(collectionId, name: 'ping');
    await db.setSetting(AppDb.docsServerUrlKey, 'http://docs.test');
    await db.setSetting(AppDb.docsServerTokenKey, 'tok');
    calls = [];
    responder = (_) => 200;
  });

  tearDown(() => db.close());

  Future<void> publishRow() => db.upsertPublish(
      collectionId: collectionId, docId: 'doc1', password: '');

  test('内容变化才发布，指纹相同跳过', () async {
    await publishRow();
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    final payload =
        jsonDecode(calls.first.body) as Map<String, dynamic>;
    expect(payload['id'], 'doc1');
    expect(payload['name'], 'C');
    expect(payload['refreshHours'], defaultDocRefreshHours);
    expect((payload['collection'] as Map)['item'], isNotEmpty);
    expect(calls.first.headers['Authorization'], 'Bearer tok');

    await auto.runNow('t2');
    expect(calls.length, 1);

    final stored = await db.requestsOf(collectionId);
    await db.saveRequest(
        stored.first.copyWith(url: 'http://x.test/ping', updateAt: 99));
    await auto.runNow('t3');
    expect(calls.length, 2);
    auto.dispose();
  });

  test('集合重命名也触发更新', () async {
    await publishRow();
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    await db.updateCollectionMeta(collectionId, 'C2', '');
    await auto.runNow('t2');
    expect(calls.length, 2);
    expect(
        (jsonDecode(calls.last.body) as Map)['name'], 'C2');
    auto.dispose();
  });

  test('未发布集合不发任何请求', () async {
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls, isEmpty);
    auto.dispose();
  });

  test('401 清除 token 并停止，后续静默跳过', () async {
    await publishRow();
    responder = (_) => 401;
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    expect(await db.setting(AppDb.docsServerTokenKey), '');
    expect(
        await db.setting(DocsAutoSync.settingsKey(collectionId)), '');
    await auto.runNow('t2');
    expect(calls.length, 1);
    auto.dispose();
  });

  test('服务端失败不存指纹，下次触发重试成功', () async {
    await publishRow();
    responder = (_) => 500;
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    expect(
        await db.setting(DocsAutoSync.settingsKey(collectionId)), '');
    responder = (_) => 200;
    await auto.runNow('t2');
    expect(calls.length, 2);
    expect(
        await db.setting(DocsAutoSync.settingsKey(collectionId)), isNotEmpty);
    auto.dispose();
  });

  test('手动发布种下指纹后自动同步跳过', () async {
    await publishRow();
    final collection = (await db.collectionById(collectionId))!;
    final requests = await db.requestsOf(collectionId);
    final json = const JsonEncoder.withIndent('  ')
        .convert(PostmanCodec.exportCollection(collection, requests));
    await db.setSetting(
        DocsAutoSync.settingsKey(collectionId),
        DocsAutoSync.fingerprintOf(
            json, collection.name, '', defaultDocRefreshHours));
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls, isEmpty);
    auto.dispose();
  });

  test('防抖合并多次触发，immediate 不等待', () async {
    await publishRow();
    final auto = DocsAutoSync(db,
        httpClient: buildClient(),
        debounce: const Duration(milliseconds: 40));
    auto.schedule('e1');
    auto.schedule('e2');
    auto.schedule('e3');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(calls.length, 1);
    final stored = await db.requestsOf(collectionId);
    await db.saveRequest(stored.first.copyWith(url: 'http://y.test'));
    auto.schedule('syncSettled', immediate: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls.length, 2);
    auto.dispose();
  });

  test('集合已删除时清理孤儿发布记录', () async {
    await publishRow();
    await db.deleteCollection(collectionId);
    await db.upsertPublish(
        collectionId: collectionId, docId: 'doc1', password: '');
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls, isEmpty);
    expect(await db.publishFor(collectionId), isNull);
    auto.dispose();
  });

  test('deleteCollection 一并清理指纹键', () async {
    await publishRow();
    await db.setSetting(
        DocsAutoSync.settingsKey(collectionId), 'fingerprint');
    await db.deleteCollection(collectionId);
    expect(
        await db.setting(DocsAutoSync.settingsKey(collectionId)), '');
  });

  test('刷新档位变化触发重发布并携带档位', () async {
    await publishRow();
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    await db.upsertPublish(
        collectionId: collectionId,
        docId: 'doc1',
        password: '',
        refreshHours: 6);
    await auto.runNow('t2');
    expect(calls.length, 2);
    expect((jsonDecode(calls.last.body) as Map)['refreshHours'], 6);
    expect((await db.publishFor(collectionId))!.refreshHours, 6);
    auto.dispose();
  });

  test('关闭档位 0 原样携带不被吞', () async {
    await db.upsertPublish(
        collectionId: collectionId, docId: 'doc1', password: '',
        refreshHours: 0);
    final auto = DocsAutoSync(db, httpClient: buildClient());
    await auto.runNow('t1');
    expect(calls.length, 1);
    expect((jsonDecode(calls.first.body) as Map)['refreshHours'], 0);
    auto.dispose();
  });
}