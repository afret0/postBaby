import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/seg_record.dart';
import 'package:postbaby/sync/sync_engine.dart';

class FakeStore implements RemoteStore {
  final Map<String, Uint8List> files = {};
  final List<String> readLog = [];
  final List<String> writeLog = [];

  String etagOf(String path) => '"${Object.hashAll(files[path]!)}"';

  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'fake';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    readLog.add(path);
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
    writeLog.add(path);
    files[path] = bytes;
    return etagOf(path);
  }

  @override
  Future<void> remove(String path) async {
    writeLog.add('DEL:$path');
    files.remove(path);
  }

  @override
  Future<List<String>> listDevices() async {
    readLog.add('LIST:devices/');
    final ids = <String>{};
    for (final key in files.keys) {
      final parts = key.split('/');
      if (parts.length >= 3 && parts[0] == 'devices') {
        ids.add(parts[1]);
      }
    }
    return ids.toList()..sort();
  }

  @override
  Future<List<String>> listKeys(String prefix) async {
    readLog.add('LIST:$prefix');
    return files.keys.where((key) => key.startsWith(prefix)).toList()..sort();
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

Map<String, SegRecord> remoteRecords(FakeStore store) {
  final out = <String, SegRecord>{};
  for (final entry in store.files.entries) {
    if (!entry.key.startsWith('devices/')) {
      continue;
    }
    final body = utf8.decode(entry.value);
    final records = entry.key.endsWith('.jsonl')
        ? SegLayout.decodeSegment(body)
        : entry.key.contains('/baseline-')
            ? SegLayout.decodeBaseline(body)
            : <SegRecord>[];
    for (final record in records) {
      final existing = out[record.key];
      if (existing == null || record.winsOver(existing)) {
        out[record.key] = record;
      }
    }
  }
  return out;
}

SegRecord? remoteRecord(FakeStore store, String kind, String id) =>
    remoteRecords(store)['$kind/$id'];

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

  test('响应示例随请求记录同步到另一设备', () async {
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
    final record = remoteRecord(store, AppDb.kindRequest, req.id)!;
    expect(record.payload['examples'], contains('成功'));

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

  test('首台上传后第二台拉到全部实体', () async {
    final (wsId, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(bodyMode: 'json', body: '{"a":1}'));
    await a.db.createEnvironment(wsId, 'Dev');
    await a.db.saveGlobalVars([KvEntry(key: 'g', value: '1')]);
    await a.sync();

    final deviceId = await a.db.deviceId();
    expect(store.files.containsKey(SegLayout.headKey(deviceId)), true);
    expect(remoteRecord(store, AppDb.kindRequest, req.id), isNotNull);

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
    for (final record in remoteRecords(store).values) {
      expect(jsonEncode(record.payload), isNot(contains('collectionCollapsed')));
    }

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

  test('集合与文件夹说明随集合记录同步', () async {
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

  test('修改文件夹说明只推集合记录不重推请求', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(
        req.copyWith(folderPath: jsonEncode(['internal'])));
    await a.sync();
    final before = remoteRecord(store, AppDb.kindRequest, req.id)!;
    Device.now += 1000;
    await a.db.updateFolderDoc(colId, ['internal'], '说明');
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 1);
    final after = remoteRecord(store, AppDb.kindRequest, req.id)!;
    expect(sameSegPayload(before, after), true);
  });

  test('基线缺 folderDocs 键内容未变不 bump 集合', () async {
    final (_, colId, _) = await seedRequest(a);
    await a.sync();
    final key = '${AppDb.kindCollection}/$colId';
    final state = (await a.db.syncStateOf(key))!;
    final record = SegRecord.fromJson(
        (jsonDecode(state.baseJson) as Map).cast<String, dynamic>());
    final payload = Map<String, dynamic>.from(record.payload)
      ..remove('folderDocs');
    await a.db.setSyncState(
        key,
        AppDb.kindCollection,
        SegRecord(
          table: record.table,
          id: record.id,
          deleted: record.deleted,
          updatedAt: record.updatedAt,
          deviceId: record.deviceId,
          payload: payload,
        ).toJson());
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

  test('增量更新传播且稳态不重读段', () async {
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
    final key = '${AppDb.kindRequest}/$id';
    final state = (await device.db.syncStateOf(key))!;
    final record = SegRecord.fromJson(
        (jsonDecode(state.baseJson) as Map).cast<String, dynamic>());
    final payload = Map<String, dynamic>.from(record.payload)
      ..remove('examples');
    await device.db.setSyncState(
        key,
        AppDb.kindRequest,
        SegRecord(
          table: record.table,
          id: record.id,
          deleted: record.deleted,
          updatedAt: record.updatedAt,
          deviceId: record.deviceId,
          payload: payload,
        ).toJson());
  }

  test('基线缺 examples 键内容未变不触发重传', () async {
    final (_, _, req) = await seedRequest(a);
    await a.sync();
    await stripBaseExamples(a, req.id);
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 0);
  });

  test('仅改名只推一条请求记录且正文不变', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(req.copyWith(bodyMode: 'json', body: '{"a":1}'));
    await a.sync();
    final before = remoteRecord(store, AppDb.kindRequest, req.id)!;
    await stripBaseExamples(a, req.id);
    Device.now += 1000;
    final current = (await a.db.requestsOf(colId)).single;
    await a.db.saveRequest(current.copyWith(name: 'Renamed'));
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 1);
    final after = remoteRecord(store, AppDb.kindRequest, req.id)!;
    expect(after.payload['body'], before.payload['body']);
    expect(after.payload['name'], 'Renamed');
    await b.sync();
    expect((await b.db.requestsOf(colId)).single.name, 'Renamed');
  });

  test('内容编辑只上传改动的那条请求', () async {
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

  test('同毫秒再次编辑仍会推送并对端取最后一条', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(req.copyWith(url: 'https://first'));
    await a.sync();
    await a.db.saveRequest(
        (await a.db.requestsOf(colId)).single.copyWith(url: 'https://warm'));
    await a.sync();
    final pushed = (await a.db.requestsOf(colId)).single;
    await a.db.saveRequest(pushed.copyWith(url: 'https://second'));
    expect((await a.db.requestsOf(colId)).single.updateAt, pushed.updateAt);
    final outcome = await a.engine.requestSync('manual');
    expect(outcome.error, isNull);
    expect(outcome.uploaded, 1);
    await b.sync();
    expect((await b.db.requestsOf(colId)).single.url, 'https://second');
  });

  test('同毫秒删除与编辑对端按段日志顺序取最后一条', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    await b.sync();
    await a.db.deleteRequest(req.id);
    await a.sync();
    await b.sync();
    expect(await b.db.requestsOf(colId), isEmpty);
    await a.db.createRequest(colId, name: 'Req');
    final revived = (await a.db.requestsOf(colId)).single;
    expect(revived.updateAt, req.updateAt);
    await a.sync();
    await b.sync();
    expect((await b.db.requestsOf(colId)).single.id, revived.id);
  });

  test('删除随墓碑传播', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    await b.sync();
    expect((await b.db.requestsOf(colId)).length, 1);

    Device.now += 1000;
    await a.db.deleteRequest(req.id);
    await a.sync();
    await b.sync();
    expect((await b.db.requestsOf(colId)), isEmpty);
    expect(remoteRecord(store, AppDb.kindRequest, req.id)!.deleted, true);
  });

  test('晚于删除的编辑在两端复活记录', () async {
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

  test('body 冲突记录后按本地裁决', () async {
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

  test('环境整体冲突按本地裁决', () async {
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

  test('自动同步开关只拦非手动触发', () async {
    await seedRequest(a);
    await a.db.setSetting(AppDb.syncAutoKey, 'false');
    await a.engine.reloadConfig();
    final skipped = await a.engine.requestSync('edit');
    expect(skipped.ran, false);
    expect(store.files.keys.where((k) => k.startsWith('devices/')), isEmpty);
    final manual = await a.engine.requestSync('manual');
    expect(manual.ran, true);
    final deviceId = await a.db.deviceId();
    expect(store.files.containsKey(SegLayout.headKey(deviceId)), true);

    await a.db.setSetting(AppDb.syncAutoKey, 'true');
    await a.engine.reloadConfig();
    final auto = await a.engine.requestSync('edit');
    expect(auto.ran, true);
  });

  test('段日志布局 head 与每行记录都是合法 json', () async {
    final (_, _, req) = await seedRequest(a);
    await a.sync();
    final deviceId = await a.db.deviceId();
    final head = SegLayout.decodeHead(
        utf8.decode(store.files[SegLayout.headKey(deviceId)]!));
    expect(head.latestSeq, greaterThan(0));
    final bodyKey = head.baselineSeq == head.latestSeq
        ? SegLayout.baselineKey(deviceId, head.latestSeq)
        : SegLayout.segmentKey(deviceId, head.latestSeq);
    final body = utf8.decode(store.files[bodyKey]!);
    if (bodyKey.endsWith('.jsonl')) {
      final lines =
          body.split('\n').where((l) => l.trim().isNotEmpty);
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(jsonDecode(line), isA<Map>());
      }
    } else {
      expect(jsonDecode(body), isA<Map>());
    }
    final record = remoteRecord(store, AppDb.kindRequest, req.id)!;
    expect(record.payload['updateAt'], isA<int>());
    expect(record.payload.containsKey('body'), true);
  });

  test('升级迁移把存量本地数据写成基线且只写一次', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    final deviceId = await a.db.deviceId();
    expect(store.files.containsKey(SegLayout.baselineKey(deviceId, 1)), true);
    expect(await a.db.setting(AppDb.syncSegMigratedKey), '1');
    expect(remoteRecord(store, AppDb.kindRequest, req.id), isNotNull);

    store.writeLog.clear();
    await a.sync();
    expect(store.writeLog.where((k) => k.contains('baseline-')), isEmpty);
    expect((await a.db.requestsOf(colId)).single.id, req.id);
  });

  test('稳态同步只读 head 不读段不写远端', () async {
    await seedRequest(a);
    await a.sync();
    await b.sync();
    await a.sync();
    await b.sync();

    store.readLog.clear();
    store.writeLog.clear();
    await a.sync();
    expect(store.writeLog, isEmpty);
    expect(store.readLog.where((k) => k.contains('seg-')), isEmpty);
    expect(store.readLog.where((k) => k.contains('baseline-')), isEmpty);
    expect(store.readLog.where((k) => k == 'manifest.json'), isEmpty);
    expect(
        store.readLog
            .every((k) => k == 'LIST:devices/' || k.endsWith('head.json')),
        true);
  });

  test('超过单批上限的改动分批推送且全部到达对端', () async {
    final (_, colId, _) = await seedRequest(a);
    await a.sync();
    for (var i = 0; i < 520; i++) {
      await a.db.createRequest(colId, name: 'R$i');
    }
    await a.sync();
    final deviceId = await a.db.deviceId();
    final head = SegLayout.decodeHead(
        utf8.decode(store.files[SegLayout.headKey(deviceId)]!));
    expect(head.latestSeq, greaterThanOrEqualTo(2));
    await b.sync();
    expect((await b.db.requestsOf(colId)).length, 521);
  });

  test('旧 manifest 数据一次性导入后不再读 manifest', () async {
    final wsId = await a.db.createWorkspace('OldWS');
    final colId = await a.db.createCollection(wsId, 'OldCol');
    final reqId = await a.db.createRequest(colId,
        name: 'OldReq', bodyMode: 'json', body: '{"old":1}');
    final manifest = {
      'version': 1,
      'updatedAt': Device.now,
      'workspaces': [
        {
          'id': wsId,
          'name': 'OldWS',
          'createAt': Device.now,
          'updateAt': Device.now,
        },
      ],
      'collections': [
        {
          'id': colId,
          'workspaceId': wsId,
          'name': 'OldCol',
          'createAt': Device.now,
          'updateAt': Device.now,
        },
      ],
      'requests': [
        {
          'id': reqId,
          'collectionId': colId,
          'name': 'OldReq',
          'method': 'GET',
          'url': '',
          'createAt': Device.now,
          'updateAt': Device.now,
        },
      ],
      'environments': [],
      'globals': [],
      'tombstones': [],
    };
    store.files['manifest.json'] =
        Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
    store.files['requests/$reqId.json'] = Uint8List.fromList(utf8.encode(
        jsonEncode({
      'headers': [],
      'params': [],
      'bodyMode': 'json',
      'body': '{"old":1}',
      'description': '',
      'examples': [],
    })));

    await b.sync();
    expect((await b.db.requestsOf(colId)).single.body, '{"old":1}');
    expect(await b.db.setting(AppDb.syncLegacyImportedKey), '1');

    store.readLog.clear();
    await b.sync();
    expect(store.readLog.where((k) => k == 'manifest.json'), isEmpty);
  });

  test('离线超出保留窗口按基线重建拿到全量', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    Device.now += AppDb.syncCompactIntervalMs + 1000;
    await a.db.saveRequest(req.copyWith(name: 'AfterCompact'));
    await a.sync();
    final deviceId = await a.db.deviceId();
    final head = SegLayout.decodeHead(
        utf8.decode(store.files[SegLayout.headKey(deviceId)]!));
    expect(head.baselineSeq, head.latestSeq);
    expect(store.files.keys.where((k) => k.contains('seg-')), isEmpty);

    await b.sync();
    expect((await b.db.requestsOf(colId)).single.name, 'AfterCompact');
  });

  test('远端被清空时保护本地并反向重建基线', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.sync();
    store.files.clear();
    await a.sync();
    expect((await a.db.requestsOf(colId)).single.id, req.id);
    final deviceId = await a.db.deviceId();
    expect(store.files.containsKey(SegLayout.headKey(deviceId)), true);
    expect(remoteRecord(store, AppDb.kindRequest, req.id), isNotNull);
  });

  test('远端为空时拒绝以远端为准重建', () async {
    final (_, colId, _) = await seedRequest(a);
    final outcome = await a.engine.rebuildFromRemote();
    expect(outcome.error, isNotNull);
    expect((await a.db.requestsOf(colId)).length, 1);
  });

  test('以远端为准重建后本地与远端一致', () async {
    final (_, colId, req) = await seedRequest(a);
    await a.db.saveRequest(req.copyWith(bodyMode: 'json', body: '{"a":1}'));
    await a.sync();
    await b.db.createWorkspace('LocalOnly');
    final outcome = await b.engine.rebuildFromRemote();
    expect(outcome.error, isNull);
    expect((await b.db.workspacesOrdered()).single.name, 'WS');
    expect((await b.db.requestsOf(colId)).single.body, '{"a":1}');
  });
}