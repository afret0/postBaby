import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';

Future<AppDb> _open(File file) async {
  final db = AppDb(NativeDatabase(file, setup: AppDb.nativeSetup));
  await db.customSelect('SELECT 1').get();
  return db;
}

void main() {
  test('新库启用 WAL 与 busy_timeout', () async {
    final dir = await Directory.systemTemp.createTemp('pb_wal');
    final db = await _open(File('${dir.path}/postbaby.sqlite'));
    final mode = await db.customSelect('PRAGMA journal_mode').getSingle();
    final timeout = await db.customSelect('PRAGMA busy_timeout').getSingle();
    expect(mode.data['journal_mode'], 'wal');
    expect(timeout.data['timeout'], 5000);
    await db.close();
    await dir.delete(recursive: true);
  });

  test('旧回滚日志库升级 WAL 数据不丢', () async {
    final dir = await Directory.systemTemp.createTemp('pb_wal');
    final file = File('${dir.path}/postbaby.sqlite');
    final seed = AppDb(NativeDatabase(file));
    await seed.customStatement(
        "INSERT INTO workspaces (id, name, create_at, update_at) VALUES ('w1', '空间', 1, 1)");
    await seed.close();
    final db = await _open(file);
    final mode = await db.customSelect('PRAGMA journal_mode').getSingle();
    expect(mode.data['journal_mode'], 'wal');
    final rows = await db.select(db.workspaces).get();
    expect(rows.single.id, 'w1');
    await db.close();
    await dir.delete(recursive: true);
  });
}