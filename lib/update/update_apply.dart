import 'dart:io';

typedef QuarantineRunner = Future<ProcessResult> Function(
    String executable, List<String> arguments);

bool hasQuarantineMark(String xattrOutput) => xattrOutput
    .split('\n')
    .any((l) => l.trim().endsWith('com.apple.quarantine'));

Future<bool> clearQuarantineAt(String path, {QuarantineRunner? runner}) async {
  final run = runner ?? Process.run;
  final probe = await run('xattr', ['-r', path]);
  if (probe.exitCode != 0 || !hasQuarantineMark(probe.stdout as String)) {
    return false;
  }
  final res = await run('xattr', ['-dr', 'com.apple.quarantine', path]);
  return res.exitCode == 0;
}

String macInstallScript({
  required int pid,
  required String stagingPath,
  required String target,
}) =>
    '#!/bin/sh\n'
    'while kill -0 $pid 2>/dev/null; do sleep 0.3; done\n'
    'open "$target"\n'
    'rm -rf "$stagingPath"\n';

String windowsInstallScript() => 'param(\$appId, \$src, \$dst, \$root)\n'
    'Wait-Process -Id \$appId -ErrorAction SilentlyContinue\n'
    'robocopy \$src \$dst /E /R:3 /W:1 | Out-Null\n'
    'Start-Process (Join-Path \$dst "postbaby.exe")\n'
    'Remove-Item -Recurse -Force \$root\n';

String? macAppBundlePath(String executablePath) {
  final idx = executablePath.indexOf('.app/');
  if (idx < 0) return null;
  return executablePath.substring(0, idx + 4);
}

class UpdateReplaceException implements Exception {
  const UpdateReplaceException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MacInstallSwap {
  const MacInstallSwap(
      {required this.target, required this.retired, required this.stagedApp});

  final String target;
  final String retired;
  final String stagedApp;

  String get incoming => '$target.new';

  List<List<String>> get commands => [
        ['cp', '-R', stagedApp, incoming],
        ['mv', target, retired],
        ['mv', incoming, target],
      ];
}

MacInstallSwap macInstallSwapPaths(
        {required String target,
        required String stagingPath,
        required String suffix}) =>
    MacInstallSwap(
      target: target,
      retired: '$stagingPath/old-$suffix.app',
      stagedApp: '$stagingPath/postbaby.app',
    );
