import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/update/update_apply.dart';
import 'package:postbaby/update/update_installer_io.dart';

void main() {
  test('macInstallSwapPaths 先拷新包到旁路再两步 mv 换包', () {
    final swap = macInstallSwapPaths(
        target: '/Applications/postbaby.app',
        stagingPath: '/tmp/stage',
        suffix: 't1');
    expect(swap.commands, [
      ['cp', '-R', '/tmp/stage/postbaby.app', '/Applications/postbaby.app.new'],
      ['mv', '/Applications/postbaby.app', '/tmp/stage/old-t1.app'],
      ['mv', '/Applications/postbaby.app.new', '/Applications/postbaby.app'],
    ]);
  });

  group('runMacInstallSwap', () {
    late Directory tempDir;
    late MacInstallSwap swap;
    late List<List<String>> calls;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('postbaby_swap_test_');
      swap = macInstallSwapPaths(
          target: '${tempDir.path}/postbaby.app',
          stagingPath: '${tempDir.path}/stage',
          suffix: 't1');
      calls = [];
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('成功按序执行三步返回 null', () async {
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, isNull);
      expect(calls, swap.commands);
    });

    test('拷新包被拒不动旧包', () async {
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(1, 1, '', 'Operation not permitted');
      });
      expect(fail, contains('cp'));
      expect(fail, contains('Operation not permitted'));
      expect(calls, [swap.commands.first]);
    });

    test('移走旧包被拒时旧包仍在, 只清理半成品新包', () async {
      Directory(swap.target).createSync(recursive: true);
      Directory(swap.incoming).createSync(recursive: true);
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        if (exe == 'mv' && args.first == swap.target) {
          return ProcessResult(1, 1, '', 'Operation not permitted');
        }
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, contains('mv'));
      expect(calls, [
        swap.commands[0],
        swap.commands[1],
        ['rm', '-rf', swap.incoming],
      ]);
    });

    test('新包就位被拒时回滚旧包并清理半成品', () async {
      Directory(swap.retired).createSync(recursive: true);
      Directory(swap.incoming).createSync(recursive: true);
      final fail = await runMacInstallSwap(swap, run: (exe, args) async {
        calls.add([exe, ...args]);
        if (exe == 'mv' && args.first == swap.incoming) {
          return ProcessResult(1, 1, '', 'Operation not permitted');
        }
        return ProcessResult(1, 0, '', '');
      });
      expect(fail, contains('mv'));
      expect(calls, [
        swap.commands[0],
        swap.commands[1],
        swap.commands[2],
        ['mv', swap.retired, swap.target],
        ['rm', '-rf', swap.incoming],
      ]);
    });
  });
}