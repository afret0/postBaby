import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';

class FakeStore implements RemoteStore {
  final Map<String, Uint8List> files = {};

  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'fake';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    final bytes = files[path];
    return bytes == null
        ? RemoteReadResult.missing()
        : RemoteReadResult.found(RemoteObject(bytes, '"etag"'));
  }

  @override
  Future<String?> write(String path, Uint8List bytes) async {
    files[path] = bytes;
    return '"etag"';
  }

  @override
  Future<void> remove(String path) async {
    files.remove(path);
  }

  @override
  Future<List<String>> listDevices() async {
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
  Future<List<String>> listKeys(String prefix) async =>
      files.keys.where((key) => key.startsWith(prefix)).toList()..sort();
}

void main() {
  const base = 1700000000000;
  var now = base;
  late AppDb db;

  setUp(() {
    now = base;
    db = AppDb(NativeDatabase.memory(), clock: () => now);
  });

  tearDown(() => db.close());

  Future<Request> reqRow(String id) =>
      (db.select(db.requests)..where((t) => t.id.equals(id))).getSingle();

  Future<Collection> colRow(String id) =>
      (db.select(db.collections)..where((t) => t.id.equals(id))).getSingle();

  Future<List<String>> seedRequests() async {
    final ws = await db.createWorkspace('W');
    final col = await db.createCollection(ws, 'C');
    final ids = <String>[];
    for (final name in ['A', 'B', 'C']) {
      now += 1000;
      ids.add(await db.createRequest(col, name: name));
    }
    return ids;
  }

  group('请求排序', () {
    test('下移相邻交换并归一化全部 sortKey，历史记 save', () async {
      final ids = await seedRequests();
      final col = (await reqRow(ids[0])).collectionId;
      now += 1000;
      expect(await db.reorderRequest(ids[0], 1), isTrue);
      final ordered = await db.requestsOf(col);
      expect(ordered.map((r) => r.id).toList(), [ids[1], ids[0], ids[2]]);
      for (var i = 0; i < ordered.length; i++) {
        expect(ordered[i].sortKey, i);
      }
      for (final id in ids) {
        final entries = await db.historyPage(recordId: id);
        expect(entries.length, 2, reason: id);
        expect(entries.first.op, AppDb.historyOpSave);
      }
    });

    test('边界移动返回 false 且不写库不记历史', () async {
      final ids = await seedRequests();
      final before = [for (final id in ids) await reqRow(id)];
      now += 1000;
      expect(await db.reorderRequest(ids[0], -1), isFalse);
      expect(await db.reorderRequest(ids[2], 3), isFalse);
      expect(await db.reorderRequest('missing', 0), isFalse);
      for (var i = 0; i < ids.length; i++) {
        final row = await reqRow(ids[i]);
        expect(row.updateAt, before[i].updateAt);
        expect(row.sortKey, isNull);
        expect((await db.historyPage(recordId: ids[i])).length, 1);
      }
    });

    test('归一化后再移动只写被交换的两行', () async {
      final ids = await seedRequests();
      now += 1000;
      await db.reorderRequest(ids[0], 1);
      final untouched = await reqRow(ids[1]);
      now += 1000;
      expect(await db.reorderRequest(ids[0], 2), isTrue);
      final col = (await reqRow(ids[0])).collectionId;
      final ordered = await db.requestsOf(col);
      expect(ordered.map((r) => r.id).toList(), [ids[1], ids[2], ids[0]]);
      expect((await reqRow(ids[1])).updateAt, untouched.updateAt);
      expect((await db.historyPage(recordId: ids[1])).length, 2);
      expect((await reqRow(ids[0])).updateAt, now);
      expect((await reqRow(ids[2])).updateAt, now);
    });
  });

  group('集合排序', () {
    test('下移相邻交换且不影响其它工作空间', () async {
      final ws1 = await db.createWorkspace('W1');
      final ws2 = await db.createWorkspace('W2');
      final cols = <String>[];
      for (final name in ['A', 'B', 'C']) {
        now += 1000;
        cols.add(await db.createCollection(ws1, name));
      }
      now += 1000;
      final other = await db.createCollection(ws2, 'X');
      now += 1000;
      expect(await db.reorderCollection(cols[2], 1), isTrue);
      final ordered = await db.collectionsOf(ws1);
      expect(ordered.map((c) => c.id).toList(), [cols[0], cols[2], cols[1]]);
      for (var i = 0; i < ordered.length; i++) {
        expect(ordered[i].sortKey, i);
      }
      expect((await colRow(other)).sortKey, isNull);
      expect(await db.reorderCollection(cols[0], -1), isFalse);
      expect(await db.reorderCollection('missing', 0), isFalse);
    });
  });

  group('折叠状态', () {
    late SyncEngine sync;
    late AppState state;

    setUp(() {
      sync = SyncEngine(db, storeOverride: FakeStore());
      sync.autoSync = false;
      state = AppState(db, sync);
    });

    tearDown(() {
      state.dispose();
      sync.dispose();
    });

    test('折叠持久化到 settings 并在切换工作空间后恢复', () async {
      await state.init();
      final ws1 = state.workspaceId!;
      final first = state.collections.first.id;
      expect(state.collapsedCollections, {first}, reason: '无记录默认折叠');
      now += 1000;
      await state.createCollection('Second');
      final second =
          state.collections.firstWhere((c) => c.name == 'Second').id;
      expect(state.collapsedCollections, isNot(contains(second)),
          reason: '手动新建默认展开');
      expect(
          await db.setting('${AppDb.collapsedCollectionKeyPrefix}$second'),
          'false');
      await state.toggleCollectionCollapsed(first);
      expect(state.collapsedCollections, isEmpty);
      expect(
          await db.setting('${AppDb.collapsedCollectionKeyPrefix}$first'),
          'false');
      await state.toggleCollectionCollapsed(first);
      expect(state.collapsedCollections, {first});
      expect(
          await db.setting('${AppDb.collapsedCollectionKeyPrefix}$first'),
          'true');
      await state.createWorkspace('Other');
      expect(state.collapsedCollections, isEmpty,
          reason: '新工作空间自带集合默认展开');
      await state.selectWorkspace(ws1);
      expect(state.collapsedCollections, {first});
    });

    test('折叠所有集合全部持久化，重复调用幂等', () async {
      await state.init();
      final first = state.collections.first.id;
      now += 1000;
      await state.createCollection('Second');
      await state.createCollection('Third');
      await state.toggleCollectionCollapsed(first);
      final ids = state.collections.map((c) => c.id).toSet();
      now += 1000;
      await state.collapseAllCollections();
      expect(state.collapsedCollections, ids);
      for (final id in ids) {
        expect(
            await db.setting('${AppDb.collapsedCollectionKeyPrefix}$id'),
            'true',
            reason: id);
      }
      await state.collapseAllCollections();
      expect(state.collapsedCollections, ids);
    });

    test('折叠所有集合只作用于当前工作空间', () async {
      await state.init();
      final ws1 = state.workspaceId!;
      await state.collapseAllCollections();
      final ws1Ids = state.collections.map((c) => c.id).toSet();
      await state.createWorkspace('Other');
      expect(state.collapsedCollections, isEmpty);
      await state.selectWorkspace(ws1);
      expect(state.collapsedCollections, ws1Ids);
    });

    test('删除集合清理折叠设置', () async {
      await state.init();
      final first = state.collections.first.id;
      await state.toggleCollectionCollapsed(first);
      await state.deleteCollection(first);
      expect(
          await db.setting('${AppDb.collapsedCollectionKeyPrefix}$first'), '');
    });

    test('文件夹无记录默认折叠，展开记录重启后保留', () async {
      await db.setSetting(AppDb.syncAutoKey, 'false');
      await state.init();
      final col = state.collections.first.id;
      now += 1000;
      final reqId = await db.createRequest(col, name: 'R');
      await (db.update(db.requests)..where((t) => t.id.equals(reqId)))
          .write(const RequestsCompanion(folderPath: Value('["F","S"]')));
      await state.refreshAfterSync();
      expect(state.collapsedCollections, {col});
      expect(state.collapsedFolders, {'$col/F', '$col/F/S'});
      await state.toggleFolderCollapsed('$col/F');
      expect(await db.setting('${AppDb.collapsedFolderKeyPrefix}$col/F'),
          'false');
      state.dispose();
      sync.dispose();
      sync = SyncEngine(db, storeOverride: FakeStore());
      sync.autoSync = false;
      state = AppState(db, sync);
      await state.init();
      expect(state.collapsedCollections, {col}, reason: '重启不改折叠状态');
      expect(state.collapsedFolders, {'$col/F/S'},
          reason: '已展开的文件夹保持展开');
    });

    test('折叠集合上新建接口自动展开并持久化', () async {
      await db.setSetting(AppDb.syncAutoKey, 'false');
      await state.init();
      final col = state.collections.first.id;
      expect(state.collapsedCollections, {col});
      now += 1000;
      await state.createRequest(col);
      expect(state.collapsedCollections, isEmpty);
      expect(
          await db.setting('${AppDb.collapsedCollectionKeyPrefix}$col'),
          'false');
    });
  });

  group('排序与打开中的请求', () {
    late SyncEngine sync;
    late AppState state;

    setUp(() {
      sync = SyncEngine(db, storeOverride: FakeStore());
      sync.autoSync = false;
      state = AppState(db, sync);
    });

    tearDown(() {
      state.dispose();
      sync.dispose();
    });

    test('移动打开中的请求先落盘防抖编辑并刷新 openRequest，后续保存不回滚 sortKey',
        () async {
      await state.init();
      final col = state.collections.first.id;
      now += 1000;
      await state.createRequest(col, name: 'A');
      final a = state.requestId!;
      now += 1000;
      await state.createRequest(col, name: 'B');
      final b = state.requestId!;
      state.selectRequest(a);
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://edited'));
      now += 1000;
      await state.moveRequest(a, up: false);
      expect(state.requests.map((r) => r.id).toList(), [b, a]);
      expect(state.openRequest!.id, a);
      expect(state.openRequest!.sortKey, 1);
      expect(state.openRequest!.url, 'https://edited');
      expect((await reqRow(a)).url, 'https://edited');
      state.updateOpenRequest(state.openRequest!.copyWith(name: 'A2'));
      await state.saveOpenRequestNow();
      final stored = await reqRow(a);
      expect(stored.sortKey, 1);
      expect(stored.name, 'A2');
      expect(stored.url, 'https://edited');
    });
  });
}