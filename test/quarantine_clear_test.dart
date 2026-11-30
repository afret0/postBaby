import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/update/update_apply.dart';

void main() {
  test('hasQuarantineMark 识别带路径前缀与裸名两种输出', () {
    expect(hasQuarantineMark('com.apple.provenance\ncom.apple.quarantine\n'),
        isTrue);
    expect(hasQuarantineMark('/tmp/a.txt: com.apple.quarantine'), isTrue);
    expect(hasQuarantineMark('com.apple.provenance'), isFalse);
    expect(hasQuarantineMark('/tmp/a.txt: com.apple.quarantine.other'), isFalse);
    expect(hasQuarantineMark(''), isFalse);
  });

  test('clearQuarantineAt 有标记才清、无标记跳过、清除失败返回 false', () async {
    final calls = <List<String>>[];
    QuarantineRunner runner(int probeCode, String probeOut, int clearCode) =>
        (exe, args) async {
          calls.add(args);
          if (args.first == '-r') return ProcessResult(1, probeCode, probeOut, '');
          return ProcessResult(1, clearCode, '', '');
        };
    expect(
        await clearQuarantineAt('/a',
            runner: runner(0, 'com.apple.quarantine\n', 0)),
        isTrue);
    expect(calls.last, ['-dr', 'com.apple.quarantine', '/a']);
    calls.clear();
    expect(
        await clearQuarantineAt('/a', runner: runner(0, 'com.apple.provenance', 0)),
        isFalse);
    expect(calls.single, ['-r', '/a']);
    calls.clear();
    expect(
        await clearQuarantineAt('/a',
            runner: runner(0, 'com.apple.quarantine', 1)),
        isFalse);
    expect(
        await clearQuarantineAt('/a', runner: runner(1, '', 0)), isFalse);
  });

  test('clearQuarantineAt 真清除目录隔离标记', () async {
    final dir = await Directory.systemTemp.createTemp('postbaby_quarantine_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.txt')..writeAsStringSync('x');
    final set = await Process.run(
        'xattr', ['-w', 'com.apple.quarantine', '0081;00000000;test;', file.path]);
    expect(set.exitCode, 0);
    expect(await clearQuarantineAt(dir.path), isTrue);
    final after = await Process.run('xattr', ['-r', dir.path]);
    expect(after.stdout.toString(), isNot(contains('com.apple.quarantine')));
    expect(await clearQuarantineAt(dir.path), isFalse);
  }, skip: !Platform.isMacOS);
}
