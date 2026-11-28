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