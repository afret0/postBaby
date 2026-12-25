import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

Future<File> _seedDb(Directory dir, int userVersion,
    {bool dropFolder = false,
    bool dropExamples = false,
    bool dropRefresh = false,
    bool dropFolderDocs = false}) async {
  final file = File('${dir.path}/postbaby.sqlite');
  final seed = AppDb(NativeDatabase(file));
  final m = Migrator(seed);
  for (final t in seed.allTables) {
    await m.createTable(t);
  }
  await seed.close();
  final raw = sqlite.sqlite3.open(file.path);
  if (dropFolder) {
    raw.execute('ALTER TABLE requests DROP COLUMN folder_path');
  }
  if (dropExamples) {
    raw.execute('ALTER TABLE requests DROP COLUMN examples');
  }
  if (dropRefresh) {
    raw.execute('ALTER TABLE publishes DROP COLUMN refresh_hours');
  }
  if (dropFolderDocs) {
    raw.execute('ALTER TABLE collections DROP COLUMN folder_docs');
  }
  raw.execute('PRAGMA user_version = $userVersion');
  raw.close();
  return file;
}

void main() {
  test('旧版号但结构超前的库打开不重复加列', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 3);
    final db = AppDb(NativeDatabase(file));
    await db.customSelect('SELECT examples FROM requests LIMIT 1').get();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('v4 老库升级补建热点索引', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 4);
    final db = AppDb(NativeDatabase(file));
    final rows = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'")
        .get();
    expect(
        rows.map((r) => r.data['name']).toSet(),
        containsAll([
          'idx_collections_workspace',
          'idx_requests_collection',
          'idx_environments_workspace',
          'idx_history_record',
          'idx_history_create',
        ]));
    await db.close();
    await dir.delete(recursive: true);
  });

  test('全新库建出热点索引', () async {
    final db = AppDb(NativeDatabase.memory());
    final rows = await db
        .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'")
        .get();
    expect(
        rows.map((r) => r.data['name']).toSet(),
        containsAll([
          'idx_collections_workspace',
          'idx_requests_collection',
          'idx_environments_workspace',
          'idx_history_record',
          'idx_history_create',
        ]));
    await db.close();
  });

  test('v5 老库升级补发布刷新档位列且存量行默认 3', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 5, dropRefresh: true);
    final raw = sqlite.sqlite3.open(file.path);
    raw.execute(
        "INSERT INTO publishes (collection_id, doc_id, password, update_at) VALUES ('c1','d1','',1)");
    raw.close();
    final db = AppDb(NativeDatabase(file));
    final row = await db.publishFor('c1');
    expect(row == null, false);
    expect(row!.refreshHours, 3);
    await db.close();
    await dir.delete(recursive: true);
  });

  test('v6 老库升级补文件夹说明列且存量行默认空对象', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 6, dropFolderDocs: true);
    final raw = sqlite.sqlite3.open(file.path);
    raw.execute(
        "INSERT INTO collections (id, workspace_id, name, create_at, update_at) VALUES ('c1','w1','C',1,1)");
    raw.close();
    final db = AppDb(NativeDatabase(file));
    final row = await db.collectionById('c1');
    expect(row == null, false);
    expect(row!.folderDocs, '{}');
    await db.close();
    await dir.delete(recursive: true);
  });

  test('v7 老库升级补同步游标列并按更新时间与墓碑回填', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 7);
    final raw = sqlite.sqlite3.open(file.path);
    for (final table in [
      'workspaces',
      'collections',
      'requests',
      'environments',
      'globals',
    ]) {
      raw.execute('ALTER TABLE $table DROP COLUMN sync_modified_at');
    }
    raw.execute(
        "INSERT INTO workspaces (id, name, create_at, update_at) VALUES ('w1','W',1,100)");
    raw.execute(
        "INSERT INTO collections (id, workspace_id, name, create_at, update_at) VALUES ('c1','w1','C',1,200)");
    raw.execute(
        "INSERT INTO requests (id, collection_id, name, create_at, update_at) VALUES ('r1','c1','R',1,300)");
    raw.execute(
        "INSERT INTO environments (id, workspace_id, name, create_at, update_at) VALUES ('e1','w1','E',1,400)");
    raw.execute(
        "INSERT INTO globals (id, create_at, update_at) VALUES ('globals',1,500)");
    raw.execute(
        "INSERT INTO tombstones (id, kind, deleted_at) VALUES ('r2','request',900)");
    raw.close();
    final db = AppDb(NativeDatabase(file));
    final ws = await (db.select(db.workspaces)
          ..where((t) => t.id.equals('w1')))
        .getSingle();
    final req = await (db.select(db.requests)..where((t) => t.id.equals('r1')))
        .getSingle();
    expect(ws.syncModifiedAt, 100);
    expect((await db.collectionById('c1'))!.syncModifiedAt, 200);
    expect(req.syncModifiedAt, 300);
    expect(await db.maxSyncModifiedAt(), 900);
    await db.close();
    await dir.delete(recursive: true);
  });

  test('v1 老库顺序升级补齐表与列', () async {
    final dir = await Directory.systemTemp.createTemp('pb_migration');
    final file = await _seedDb(dir, 1, dropFolder: true, dropExamples: true);
    final db = AppDb(NativeDatabase(file));
    await db
        .customSelect('SELECT examples, folder_path FROM requests LIMIT 1')
        .get();
    await db.customSelect('SELECT id FROM history_entries LIMIT 1').get();
    await db.close();
    await dir.delete(recursive: true);
  });
}