import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/db_path_io.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pb_db_migrate_');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test('沙盒旧库存在且新位置无库时整组拷贝', () async {
    final legacy = '${tmp.path}/legacy/postbaby.sqlite';
    File(legacy).createSync(recursive: true);
    File(legacy).writeAsStringSync('user-data');
    File('$legacy-wal').writeAsStringSync('wal');
    File('$legacy-shm').writeAsStringSync('shm');
    final fresh = '${tmp.path}/new/postbaby.sqlite';
    Directory('${tmp.path}/new').createSync();
    final moved =
        await migrateLegacySandboxDb(legacyPath: legacy, newPath: fresh);
    expect(moved, isTrue);
    expect(File(fresh).readAsStringSync(), 'user-data');
    expect(File('$fresh-wal').readAsStringSync(), 'wal');
    expect(File('$fresh-shm').readAsStringSync(), 'shm');
    expect(File(legacy).existsSync(), isTrue);
  });

  test('新位置已有库时不覆盖', () async {
    final legacy = '${tmp.path}/postbaby.sqlite';
    File(legacy).writeAsStringSync('old');
    final fresh = '${tmp.path}/new.sqlite';
    File(fresh).writeAsStringSync('current');
    final moved =
        await migrateLegacySandboxDb(legacyPath: legacy, newPath: fresh);
    expect(moved, isFalse);
    expect(File(fresh).readAsStringSync(), 'current');
  });

  test('无旧库时不动作', () async {
    final moved = await migrateLegacySandboxDb(
        legacyPath: '${tmp.path}/none.sqlite',
        newPath: '${tmp.path}/new.sqlite');
    expect(moved, isFalse);
    expect(File('${tmp.path}/new.sqlite').existsSync(), isFalse);
  });
}