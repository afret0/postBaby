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
    final moved = await migrateLegacyDb(legacyPath: legacy, newPath: fresh);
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
    final moved = await migrateLegacyDb(legacyPath: legacy, newPath: fresh);
    expect(moved, isFalse);
    expect(File(fresh).readAsStringSync(), 'current');
  });

  test('无旧库时不动作', () async {
    final moved = await migrateLegacyDb(
        legacyPath: '${tmp.path}/none.sqlite',
        newPath: '${tmp.path}/new.sqlite');
    expect(moved, isFalse);
    expect(File('${tmp.path}/new.sqlite').existsSync(), isFalse);
  });

  test('Documents 旧库优先于沙盒容器旧库', () async {
    final home = tmp.path;
    File('$home/Documents/postbaby.sqlite').createSync(recursive: true);
    File('$home/Documents/postbaby.sqlite').writeAsStringSync('docs-data');
    final container =
        '$home/Library/Containers/com.afret0.postbaby/Data/Documents/postbaby.sqlite';
    File(container).createSync(recursive: true);
    File(container).writeAsStringSync('container-data');
    final support = '$home/Library/Application Support/com.afret0.postbaby';
    Directory(support).createSync(recursive: true);
    final resolved = await resolveMacDbPath(
        name: 'postbaby', supportDir: support, home: home);
    expect(resolved, '$support/postbaby.sqlite');
    expect(File(resolved).readAsStringSync(), 'docs-data');
    expect(File(container).existsSync(), isTrue);
  });

  test('只有沙盒容器旧库时回退迁移容器库', () async {
    final home = tmp.path;
    final container =
        '$home/Library/Containers/com.afret0.postbaby/Data/Documents/postbaby.sqlite';
    File(container).createSync(recursive: true);
    File(container).writeAsStringSync('container-data');
    File('$container-journal').writeAsStringSync('journal');
    final support = '$home/support';
    Directory(support).createSync(recursive: true);
    final resolved = await resolveMacDbPath(
        name: 'postbaby', supportDir: support, home: home);
    expect(File(resolved).readAsStringSync(), 'container-data');
    expect(File('$resolved-journal').readAsStringSync(), 'journal');
  });

  test('新位置已有库时两处旧库都不覆盖', () async {
    final home = tmp.path;
    File('$home/Documents/postbaby.sqlite').createSync(recursive: true);
    File('$home/Documents/postbaby.sqlite').writeAsStringSync('docs-data');
    final support = '$home/support';
    Directory(support).createSync(recursive: true);
    File('$support/postbaby.sqlite').writeAsStringSync('current');
    final resolved = await resolveMacDbPath(
        name: 'postbaby', supportDir: support, home: home);
    expect(File(resolved).readAsStringSync(), 'current');
    expect(File('$home/Documents/postbaby.sqlite').readAsStringSync(),
        'docs-data');
  });
}