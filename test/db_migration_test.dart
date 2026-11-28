import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

Future<File> _seedDb(Directory dir, int userVersion,
    {bool dropFolder = false, bool dropExamples = false}) async {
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