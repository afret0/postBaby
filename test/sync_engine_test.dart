import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';

class FakeStore implements RemoteStore {
  final Map<String, Uint8List> files = {};

  String etagOf(String path) =>
      '"${Object.hashAll(files[path]!)}"';

  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'fake';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    final bytes = files[path];
    if (bytes == null) return RemoteReadResult.missing();
    final etag = etagOf(path);
    if (ifNoneMatch != null && ifNoneMatch == etag) {
      return const RemoteReadResult.notModified();
    }
    return RemoteReadResult.found(RemoteObject(bytes, etag));
  }

  @override
  Future<String?> write(String path, Uint8List bytes) async {
    files[path] = bytes;
    return etagOf(path);
  }

  @override
  Future<void> remove(String path) async {
    files.remove(path);
  }
}

class Device {
  Device(this.store) : db = AppDb(NativeDatabase.memory(), clock: () => now) {
    engine = SyncEngine(db, storeOverride: store);
  }

  static int now = 1700000000000;

  final AppDb db;
  final RemoteStore store;
  late final SyncEngine engine;

  Future<void> start() => engine.init();

  Future<void> sync() async {
    final outcome = await engine.requestSync('manual');
    expect(outcome.ran, true, reason: outcome.error ?? 'sync did not run');
    expect(outcome.error, isNull);
  }

  Future<void> dispose() async {
    engine.dispose();
    await db.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late FakeStore store;
  late Device a;
  late Device b;

  setUp(() async {
    Device.now = 1700000000000;
    store = FakeStore();
    a = Device(store);
    b = Device(store);
    await a.start();
    await b.start();
  });

  tearDown(() async {
    await a.dispose();
    await b.dispose();
  });

  Future<(String, String, Request)> seedRequest(Device device) async {
    final wsId = await device.db.createWorkspace('WS');
    final colId = await device.db.createCollection(wsId, 'Col');
    await device.db.createRequest(colId, name: 'Req');
    final req = (await device.db.requestsOf(colId)).single;
    return (wsId, colId, req);
  }

  test('响应示例随请求文件同步到另一设备', () async {
    final (_, colId, req) = await seedRequest(a);
    final example = RequestExample(
        id: 'e1',
        name: '成功',
        status: 200,
        statusText: 'OK',
        headers: [
          {'key': 'Content-Type', 'value': 'application/json'},
        ],
        body: '{"code":1}',
        createAt: Device.now,
        updateAt: Device.now);
    await a.db.saveRequest(req.copyWith(
        examples: RequestExample.listToJson([example])));
    await a.sync();
    final payload = utf8.decode(store.files['requests/${req.id}.json']!);
    expect(payload, contains('"examples"'));

    await b.sync();
    final pulled = (await b.db.requestsOf(colId)).single;
    final list = RequestExample.listFromJson(pulled.examples);
    expect(list.single.name, '成功');
    expect(list.single.status, 200);
    expect(list.single.statusText, 'OK');
    expect(list.single.body, '{"code":1}');
  });

  test('示例编辑作为请求更新传播回首发设备', () async {
    final (_, colId, req) = await seedRequest(a);
    final example = RequestExample(
        id: 'e1',
        name: '成功',
        status: 200,
        body: '{"code":1}',
        createAt: Device.now,
        updateAt: Device.now);
    await a.db.saveRequest(req.copyWith(
        examples: RequestExample.listToJson([example])));
    await a.sync();
    await b.sync();

    Device.now += 1000;
    final bReq = (await b.db.requestsOf(colId)).single;
    final list = RequestExample.listFromJson(bReq.examples);
    list[0] = list[0].copyWith(name: '改名', updateAt: Device.now);
    await b.db.saveRequest(
        bReq.copyWith(examples: RequestExample.listToJson(list)));
    await b.sync();
    Device.now += 1000;
    await a.sync();
    final aReq = (await a.db.requestsOf(colId)).single;
    expect(RequestExample.listFromJson(aReq.examples).single.name, '改名');
  });

  test('双端并发改示例按更新时间整体二选一', () async {
    final (_, colId, req) = await seedRequest(a);
    RequestExample ex(String id, String name) => RequestExample(
        id: id,
        name: name,
        status: 200,
        body: '{"v":1}',
        createAt: Device.now,
        updateAt: Device.now);
    await a.db.saveRequest(
        req.copyWith(examples: RequestExample.listToJson([ex('e1', '基线')])));
    await a.sync();
    await b.sync();

    Device.now += 1000;
    final aReq = (await a.db.requestsOf(colId)).single;
    await a.db.saveRequest(aReq.copyWith(
        examples: RequestExample.listToJson([ex('e1', '本地版')])));
    Device.now += 1000;
    final bReq = (await b.db.requestsOf(colId)).single;
    await b.db.saveRequest(bReq.copyWith(
        examples: RequestExample.listToJson([ex('e2', '远端版')])));
    await b.sync();
    await a.sync();
    final merged = (await a.db.requestsOf(colId)).single;
    final list = RequestExample.listFromJson(merged.examples);
    expect(list.single.id, 'e2');
    expect(list.single.name, '远端版');
    expect(await a.db.conflictIds(), isEmpty);
  });

  test('first upload then second device pulls everything', () async {
    final (wsId, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(bodyMode: 'json', body: '{"a":1}'));
    await a.db.createEnvironment(wsId, 'Dev');
    await a.db.saveGlobalVars([KvEntry(key: 'g', value: '1')]);
    await a.sync();

    expect(store.files.containsKey('manifest.json'), true);
    expect(store.files.containsKey('requests/${req.id}.json'), true);

    await b.sync();
    final wsList = await b.db.workspacesOrdered();
    expect(wsList.single.id, wsId);
    final cols = await b.db.collectionsOf(wsId);
    expect(cols.single.id, colId);
    final reqs = await b.db.requestsOf(colId);
    expect(reqs.single.name, 'Req');
    expect(reqs.single.body, '{"a":1}');
    expect((await b.db.environmentsOf(wsId)).single.name, 'Dev');
    expect((await b.db.globalVars()).single.value, '1');
  });

  test('集合折叠状态仅本机记录不随同步传播', () async {
    final (_, colId, _) = await seedRequest(a);
    final key = '${AppDb.collapsedCollectionKeyPrefix}$colId';
    await a.db.setSetting(key, 'true');
    await a.sync();
    expect(utf8.decode(store.files['manifest.json']!),
        isNot(contains('collectionCollapsed')));

    await b.sync();
    expect((await b.db.collectionsOf((await b.db.workspacesOrdered()).single.id))
        .single
        .id, colId);
    expect(await b.db.setting(key), '');

    await b.db.setSetting(key, 'false');
    await b.sync();
    await a.sync();
    expect(await a.db.setting(key), 'true');
    expect(await b.db.setting(key), 'false');
  });

  test('集合与文件夹说明随集合 meta 同步', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(folderPath: jsonEncode(['internal', 'sub'])));
    Device.now += 1000;
    await a.db.updateCollectionMeta(colId, 'Col', '集合说明');
    await a.db.updateFolderDoc(colId, ['internal'], '文件夹说明');
    await a.sync();
    await b.sync();
    final col = (await b.db.collectionById(colId))!;
    expect(col.description, '集合说明');
    expect(FolderDocs.decode(col.folderDocs)['internal'], '文件夹说明');

    Device.now += 1000;
    await b.db.updateFolderDoc(colId, ['internal'], 'B 端修改');
    await b.sync();
    await a.sync();
    expect(
        FolderDocs.decode((await a.db.collectionById(colId))!.folderDocs)[
            'internal'],
        'B 端修改');
  });

  test('修改文件夹说明只动 manifest 不重传请求文件', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(folderPath: jsonEncode(['internal'])));
    await a.sync();
    final fileEtag = store.etagOf('requests/${req.id}.json');
    Device.now += 1000;
    await a.db.updateFolderDoc(colId, ['internal'], '说明');
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 0);
    expect(store.etagOf('requests/${req.id}.json'), fileEtag);
  });

  test('旧版 base 缺 folderDocs 键内容未变不 bump 集合', () async {
    final (_, colId, _) = await seedRequest(a);
    await a.sync();
    final states = await a.db.syncStateMap();
    final base = jsonDecode(states[colId]!.baseJson) as Map<String, dynamic>;
    base.remove('folderDocs');
    await a.db.setSyncState(colId, AppDb.kindCollection, base);
    final before = (await a.db.collectionById(colId))!.updateAt;
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect((await a.db.collectionById(colId))!.updateAt, before);
  });

  test('文件夹改名重写子树并随同步传播', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(folderPath: jsonEncode(['internal', 'sub'])));
    await a.db.updateFolderDoc(colId, ['internal'], '父说明');
    await a.db.updateFolderDoc(colId, ['internal', 'sub'], '子说明');
    await a.sync();
    await b.sync();
    Device.now += 1000;
    expect(await a.db.renameFolder(colId, ['internal'], 'outer'), true);
    await a.sync();
    await b.sync();
    final bReq = (await b.db.requestsOf(colId)).single;
    expect(jsonDecode(bReq.folderPath), ['outer', 'sub']);
    final docs =
        FolderDocs.decode((await b.db.collectionById(colId))!.folderDocs);
    expect(docs['outer'], '父说明');
    expect(docs['outer/sub'], '子说明');
    expect(docs.containsKey('internal'), false);
  });

  test('incremental update propagates and etag short-circuits', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    await b.sync();
    await b.sync();

    Device.now += 1000;
    await a.db.saveRequest(req.copyWith(name: 'Renamed'));
    await a.sync();
    await b.sync();
    final reqs = await b.db.requestsOf(colId);
    expect(reqs.single.name, 'Renamed');
  });

  Future<void> stripBaseExamples(Device device, String id) async {
    final states = await device.db.syncStateMap();
    final base = jsonDecode(states[id]!.baseJson) as Map<String, dynamic>;
    base.remove('examples');
    await device.db.setSyncState(id, AppDb.kindRequest, base);
  }

  test('旧版 base 缺 examples 键内容未变不触发重传', () async {
    final (_, _, req) = await seedRequest(a);
    await a.sync();
    await stripBaseExamples(a, req.id);
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 0);
  });

  test('旧版 base 仅改名只更新 manifest 不重传文件', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    final fileEtag = store.etagOf('requests/${req.id}.json');
    await stripBaseExamples(a, req.id);
    Device.now += 1000;
    await a.db.saveRequest(req.copyWith(name: 'Renamed'));
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 0);
    expect(store.etagOf('requests/${req.id}.json'), fileEtag);
    await b.sync();
    expect((await b.db.requestsOf(colId)).single.name, 'Renamed');
  });

  test('旧版 base 内容编辑只上传改动的那条请求', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.createRequest(colId, name: 'Req2');
    final reqs = await a.db.requestsOf(colId);
    await a.sync();
    for (final r in reqs) {
      await stripBaseExamples(a, r.id);
    }
    Device.now += 1000;
    await a.db.saveRequest(req.copyWith(bodyMode: 'json', body: '{"x":1}'));
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 1);
  });

  test('deletion propagates via tombstone', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    await b.sync();
    expect((await b.db.requestsOf(colId)).length, 1);

    Device.now += 1000;
    await a.db.deleteRequest(req.id);
    await a.sync();
    await b.sync();
    expect((await b.db.requestsOf(colId)), isEmpty);
    expect((await b.db.requestsOf(colId)), isEmpty);
  });

  test('edit newer than deletion revives record on both devices', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    await b.sync();

    Device.now += 1000;
    await a.db.deleteRequest(req.id);
    await a.sync();

    Device.now += 1000;
    await b.db.saveRequest(req.copyWith(name: 'Newer edit'));
    await b.sync();

    expect((await b.db.requestsOf(colId)).single.name, 'Newer edit');
    await a.sync();
    expect((await a.db.requestsOf(colId)).single.name, 'Newer edit');
  });

  test('body conflict recorded then resolved with pick local', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(req.copyWith(bodyMode: 'json', body: 'base'));
    await a.sync();
    await b.sync();
    final bReq = (await b.db.requestsOf(colId)).single;

    Device.now += 1000;
    await a.db.saveRequest(req.copyWith(bodyMode: 'json', body: 'local-a'));
    await a.sync();

    Device.now += 1000;
    await b.db.saveRequest(bReq.copyWith(bodyMode: 'json', body: 'local-b'));
    await b.sync();

    expect(b.engine.conflictIds.contains(req.id), true);
    await b.engine.resolveConflict(req.id, pickLocal: true);
    expect(b.engine.conflictIds.contains(req.id), false);
    expect((await b.db.requestsOf(colId)).single.body, 'local-b');

    await b.sync();
    await a.sync();
    expect((await a.db.requestsOf(colId)).single.body, 'local-b');
  });

  test('environment wholesale conflict resolved pick local', () async {
    final (wsId, _, _) = await seedRequest(a);
    final envId = await a.db.createEnvironment(wsId, 'Dev');
    await a.db.saveEnvironment(
        envId, 'Dev', [KvEntry(key: 'k', value: 'a')]);
    await a.sync();
    await b.sync();
    final bEnv = (await b.db.environmentsOf(wsId)).single;

    Device.now += 1000;
    await a.db.saveEnvironment(envId, 'Dev', [KvEntry(key: 'k', value: 'from-a')]);
    await a.sync();

    Device.now += 1000;
    await b.db.saveEnvironment(bEnv.id, 'Dev', [KvEntry(key: 'k', value: 'from-b')]);
    await b.sync();

    expect(b.engine.conflictIds.contains(envId), true);
    await b.engine.resolveConflict(envId, pickLocal: true);
    await b.sync();
    await a.sync();
    final vars =
        KvEntry.listFromJson((await a.db.environmentsOf(wsId)).single.vars);
    expect(vars.single.value, 'from-b');
  });

  test('auto sync switch gates non-manual runs only', () async {
    await seedRequest(a);
    await a.db.setSetting(AppDb.syncAutoKey, 'false');
    await a.engine.reloadConfig();
    final skipped = await a.engine.requestSync('edit');
    expect(skipped.ran, false);
    expect(store.files.containsKey('manifest.json'), false);
    final manual = await a.engine.requestSync('manual');
    expect(manual.ran, true);
    expect(store.files.containsKey('manifest.json'), true);

    await a.db.setSetting(AppDb.syncAutoKey, 'true');
    await a.engine.reloadConfig();
    final auto = await a.engine.requestSync('edit');
    expect(auto.ran, true);
  });

  test('manifest stays valid json with expected shape', () async {
    final (_, _, req) = await seedRequest(a);
    await a.sync();
    final manifest =
        jsonDecode(utf8.decode(store.files['manifest.json']!)) as Map;
    expect(manifest['workspaces'], isA<List>());
    expect(manifest['requests'], isA<List>());
    final meta = (manifest['requests'] as List)
        .cast<Map>()
        .firstWhere((r) => r['id'] == req.id);
    expect(meta['updateAt'], isA<int>());
    expect(meta.containsKey('body'), false);
  });
}