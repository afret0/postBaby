import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';

class FakeStore implements RemoteStore {
  final Map<String, Uint8List> files = {};

  String etagOf(String path) => '"${Object.hashAll(files[path]!)}"';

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

  Future<List<HistoryEntry>> entriesOf(String recordId) =>
      db.historyPage(recordId: recordId);

  Future<({String ws, String col, String req})> seedRequest() async {
    final ws = await db.createWorkspace('W');
    final col = await db.createCollection(ws, 'C');
    final req = await db.createRequest(col, name: 'R');
    return (ws: ws, col: col, req: req);
  }

  group('记录', () {
    test('五类对象创建都记 create 基线', () async {
      final ws = await db.createWorkspace('W');
      final col = await db.createCollection(ws, 'C');
      final req = await db.createRequest(col, name: 'R');
      final env = await db.createEnvironment(ws, 'E');
      await db.saveGlobalVars([KvEntry(key: 'a', value: '1')]);
      final all = await db.historyPage();
      expect(all.length, 5);
      for (final id in [ws, col, req, env, AppDb.globalsId]) {
        final entries = await entriesOf(id);
        expect(entries.length, 1, reason: id);
        expect(entries.single.op, AppDb.historyOpCreate);
      }
    });

    test('内容不变的保存不记录（updateAt 变化不算改动）', () async {
      final ws = await db.createWorkspace('W');
      final col = await db.createCollection(ws, 'C');
      final reqId = await db.createRequest(col, name: 'R');
      final env = await db.createEnvironment(ws, 'E',
          vars: [KvEntry(key: 'k', value: 'v')]);
      await db.saveGlobalVars([KvEntry(key: 'g')]);
      now += 5000;
      final req = await reqRow(reqId);
      await db.saveRequest(req.copyWith(updateAt: now));
      await db.renameWorkspace(ws, 'W');
      await db.updateCollectionMeta(col, 'C', '');
      await db.saveEnvironment(env, 'E', [KvEntry(key: 'k', value: 'v')]);
      await db.saveGlobalVars([KvEntry(key: 'g')]);
      for (final id in [ws, col, reqId, env, AppDb.globalsId]) {
        expect((await entriesOf(id)).length, 1, reason: id);
      }
      expect((await db.historyPage()).length, 5);
    });

    test('变更记 save 且内容为改动后的后像', () async {
      final s = await seedRequest();
      now += 1000;
      final req = await reqRow(s.req);
      await db.saveRequest(req.copyWith(url: 'https://a'));
      final entries = await entriesOf(s.req);
      expect(entries.length, 2);
      expect(entries.first.op, AppDb.historyOpSave);
      final content =
          jsonDecode(entries.first.json) as Map<String, dynamic>;
      expect(content['url'], 'https://a');
      expect(content.containsKey('updateAt'), false);
    });

    test('示例变更记入历史，回滚恢复旧示例', () async {
      final s = await seedRequest();
      now += 1000;
      final example = RequestExample(
          id: 'e1',
          name: '成功',
          status: 200,
          body: '{"a":1}',
          createAt: now,
          updateAt: now);
      await db.saveRequest((await reqRow(s.req)).copyWith(
          examples: RequestExample.listToJson([example])));
      final entries = await entriesOf(s.req);
      expect(entries.first.op, AppDb.historyOpSave);
      final content =
          jsonDecode(entries.first.json) as Map<String, dynamic>;
      expect(content['examples'], contains('"name":"成功"'));

      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(examples: '[]'));
      expect(RequestExample.listFromJson((await reqRow(s.req)).examples),
          isEmpty);
      now += 1000;
      await db.restoreHistory(entries.first);
      final restored = await reqRow(s.req);
      expect(RequestExample.listFromJson(restored.examples).single.name,
          '成功');
    });
  });

  group('删除与恢复', () {
    test('删除记删除前快照，恢复后实体回来且墓碑清除', () async {
      final s = await seedRequest();
      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(url: 'https://a'));
      now += 1000;
      await db.deleteRequest(s.req);
      expect(
          (await db.select(db.requests).get()).where((r) => r.id == s.req),
          isEmpty);
      final deleted = (await entriesOf(s.req)).first;
      expect(deleted.op, AppDb.historyOpDelete);
      expect(
          (jsonDecode(deleted.json) as Map<String, dynamic>)['url'],
          'https://a');
      expect((await db.listTombstones()).map((t) => t.id), contains(s.req));
      now += 1000;
      await db.restoreHistory(deleted);
      final restored = await reqRow(s.req);
      expect(restored.url, 'https://a');
      expect(restored.updateAt, now);
      expect((await db.listTombstones()).map((t) => t.id),
          isNot(contains(s.req)));
      final entries = await entriesOf(s.req);
      expect(entries.length, 4);
      expect(entries.first.op, AppDb.historyOpSave);
      expect(
          (jsonDecode(entries.first.json) as Map<String, dynamic>)['url'],
          'https://a');
    });

    test('删空间级联记快照，恢复请求时自动恢复缺失上级', () async {
      final s = await seedRequest();
      final env = await db.createEnvironment(s.ws, 'E');
      now += 1000;
      await db.deleteWorkspace(s.ws);
      expect(await db.select(db.workspaces).get(), isEmpty);
      expect(await db.allCollections(), isEmpty);
      expect(await db.allRequests(), isEmpty);
      expect(await db.allEnvironments(), isEmpty);
      final reqDelete = (await entriesOf(s.req)).first;
      expect(reqDelete.op, AppDb.historyOpDelete);
      now += 1000;
      await db.restoreHistory(reqDelete);
      expect((await db.select(db.workspaces).get()).map((w) => w.id),
          contains(s.ws));
      expect((await db.allCollections()).map((c) => c.id), contains(s.col));
      expect((await reqRow(s.req)).name, 'R');
      expect(await db.allEnvironments(), isEmpty);
      final envDelete = (await entriesOf(env)).first;
      expect(envDelete.op, AppDb.historyOpDelete);
      await db.restoreHistory(envDelete);
      expect((await db.allEnvironments()).map((e) => e.id), contains(env));
    });

    test('恢复空间 delete 条目只恢复空间本身不级联子对象', () async {
      final s = await seedRequest();
      now += 1000;
      await db.deleteWorkspace(s.ws);
      final wsDelete = (await entriesOf(s.ws)).first;
      now += 1000;
      await db.restoreHistory(wsDelete);
      expect((await db.select(db.workspaces).get()).map((w) => w.id),
          contains(s.ws));
      expect(await db.allCollections(), isEmpty);
      expect(await db.allRequests(), isEmpty);
    });
  });

  group('回滚', () {
    test('回滚写回旧内容并追加新版本，可再次回滚', () async {
      final s = await seedRequest();
      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(url: 'https://a'));
      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(url: 'https://b'));
      final page = await entriesOf(s.req);
      expect(page.length, 3);
      final entryA = page[1];
      final entryB = page[0];
      now += 1000;
      await db.restoreHistory(entryA);
      expect((await reqRow(s.req)).url, 'https://a');
      expect((await reqRow(s.req)).updateAt, now);
      final afterA = await entriesOf(s.req);
      expect(afterA.length, 4);
      expect(
          (jsonDecode(afterA.first.json) as Map<String, dynamic>)['url'],
          'https://a');
      now += 1000;
      await db.restoreHistory(entryB);
      expect((await reqRow(s.req)).url, 'https://b');
      expect((await entriesOf(s.req)).length, 5);
    });

    test('最新条目已被清理时先补记当前再回滚', () async {
      final s = await seedRequest();
      final createEntry = (await entriesOf(s.req)).single;
      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(url: 'https://a'));
      await db.delete(db.historyEntries).go();
      expect(await db.historyPage(), isEmpty);
      now += 1000;
      await db.restoreHistory(createEntry);
      expect((await reqRow(s.req)).url, '');
      final entries = await entriesOf(s.req);
      expect(entries.length, 2);
      final urls = entries
          .map((e) =>
              (jsonDecode(e.json) as Map<String, dynamic>)['url'] as String)
          .toSet();
      expect(urls, {'', 'https://a'});
      expect(entries.every((e) => e.op == AppDb.historyOpSave), true);
    });
  });

  group('清理', () {
    test('保留天数边界：恰好到期保留，超过即删', () async {
      final s = await seedRequest();
      now = base + 90 * AppDb.msPerDay;
      expect(await db.purgeHistory(), 0);
      expect((await entriesOf(s.req)).length, 1);
      now = base + 90 * AppDb.msPerDay + 1;
      expect(await db.purgeHistory(), 3);
      expect(await db.historyPage(), isEmpty);
    });

    test('自定义保留天数生效', () async {
      final s = await seedRequest();
      await db.setSetting(AppDb.historyRetentionDaysKey, '1');
      now = base + AppDb.msPerDay;
      expect(await db.purgeHistory(), 0);
      now = base + AppDb.msPerDay + 1;
      expect(await db.purgeHistory(), 3);
      expect(await entriesOf(s.req), isEmpty);
    });

    test('体积超限按最旧优先淘汰', () async {
      await db.setSetting(AppDb.historyMaxMbKey, '1');
      final s = await seedRequest();
      final req = await reqRow(s.req);
      now += 1000;
      await db.saveRequest(req.copyWith(body: 'a' * 400000));
      now += 1000;
      await db.saveRequest(req.copyWith(body: 'b' * 400000));
      expect((await entriesOf(s.req)).length, 3);
      now += 1000;
      await db.saveRequest(req.copyWith(body: 'c' * 400000));
      final entries = await entriesOf(s.req);
      expect(entries.length, 2);
      final bodies = entries
          .map((e) =>
              (jsonDecode(e.json) as Map<String, dynamic>)['body'] as String)
          .toSet();
      expect(bodies, {'b' * 400000, 'c' * 400000});
      expect(await db.historyTotalBytes(),
          lessThanOrEqualTo(1 * 1024 * 1024));
    });
  });

  group('远端同步改动', () {
    test('远端新建记 create，内容相同不记，变更记 save', () async {
      await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: 'w1', name: 'W', createAt: base, updateAt: base));
      var entries = await entriesOf('w1');
      expect(entries.length, 1);
      expect(entries.single.op, AppDb.historyOpCreate);
      now += 1000;
      await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: 'w1', name: 'W', createAt: base, updateAt: now));
      expect((await entriesOf('w1')).length, 1);
      now += 1000;
      await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: 'w1', name: 'W2', createAt: base, updateAt: now));
      entries = await entriesOf('w1');
      expect(entries.length, 2);
      expect(entries.first.op, AppDb.historyOpSave);
      expect((jsonDecode(entries.first.json) as Map<String, dynamic>)['name'],
          'W2');
    });

    test('远端请求变更记 save，内容相同不记', () async {
      final s = await seedRequest();
      now += 1000;
      final row = await reqRow(s.req);
      await db.applyRemoteRequest(row.copyWith(updateAt: now));
      expect((await entriesOf(s.req)).length, 1);
      now += 1000;
      await db
          .applyRemoteRequest(row.copyWith(url: 'https://r', updateAt: now));
      final entries = await entriesOf(s.req);
      expect(entries.length, 2);
      expect(
          (jsonDecode(entries.first.json) as Map<String, dynamic>)['url'],
          'https://r');
    });

    test('远端硬删除记删除前快照，不存在则不记', () async {
      final s = await seedRequest();
      now += 1000;
      await db.applyRemoteHardDelete(AppDb.kindRequest, s.req);
      final entries = await entriesOf(s.req);
      expect(entries.length, 2);
      expect(entries.first.op, AppDb.historyOpDelete);
      now += 1000;
      await db.applyRemoteHardDelete(AppDb.kindRequest, 'missing');
      expect((await entriesOf('missing')), isEmpty);
    });

    test('远端 globals 相同不记变更记', () async {
      final vars = KvEntry.listToJson([KvEntry(key: 'g')]);
      await db.applyRemoteGlobals(AppDb.globalsId, vars, base, base);
      expect((await entriesOf(AppDb.globalsId)).length, 1);
      now += 1000;
      await db.applyRemoteGlobals(AppDb.globalsId, vars, base, now);
      expect((await entriesOf(AppDb.globalsId)).length, 1);
      now += 1000;
      await db.applyRemoteGlobals(
          AppDb.globalsId,
          KvEntry.listToJson([KvEntry(key: 'g', value: '2')]),
          base,
          now);
      expect((await entriesOf(AppDb.globalsId)).length, 2);
    });
  });

  group('分页查询', () {
    test('游标倒序翻页不重不漏，kind 与 recordId 过滤', () async {
      final s = await seedRequest();
      final req = await reqRow(s.req);
      for (var i = 1; i <= 5; i++) {
        now += 1000;
        await db.saveRequest(req.copyWith(url: 'https://$i'));
      }
      final seen = <HistoryEntry>[];
      int? before;
      while (true) {
        final page =
            await db.historyPage(recordId: s.req, before: before, limit: 2);
        if (page.isEmpty) break;
        seen.addAll(page);
        before = page.last.createAt;
      }
      expect(seen.length, 6);
      expect(seen.map((e) => e.id).toSet().length, 6);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i - 1].createAt, greaterThan(seen[i].createAt));
      }
      expect(
          (jsonDecode(seen.first.json) as Map<String, dynamic>)['url'],
          'https://5');
      final wsOnly = await db.historyPage(kind: AppDb.kindWorkspace);
      expect(wsOnly.every((e) => e.recordId == s.ws), true);
      expect(wsOnly.length, 1);
    });
  });

  group('同步隔离', () {
    test('历史只存本机，段日志与基线不含历史', () async {
      final store = FakeStore();
      final engine = SyncEngine(db, storeOverride: store);
      await engine.init();
      final s = await seedRequest();
      now += 1000;
      await db.saveRequest((await reqRow(s.req)).copyWith(url: 'https://a'));
      expect((await db.historyPage()).length, 4);
      await engine.requestSync('manual');
      expect(store.files, isNotEmpty);
      for (final entry in store.files.entries) {
        final name = entry.key.split('/').last;
        expect(entry.key.startsWith('devices/'), true, reason: entry.key);
        expect(
            name == 'head.json' ||
                name.startsWith('seg-') ||
                name.startsWith('baseline-'),
            true,
            reason: entry.key);
        final raw = utf8.decode(entry.value);
        expect(raw.contains('history'), false, reason: entry.key);
      }
    });
  });
}