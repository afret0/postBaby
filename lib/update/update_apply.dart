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
  required String stagingDir,
  required String targetApp,
}) =>
    '#!/bin/sh\n'
    'while kill -0 $pid 2>/dev/null; do sleep 0.3; done\n'
    'rm -rf "$targetApp"\n'
    'cp -R "$stagingDir/postbaby.app" "$targetApp"\n'
    'xattr -dr com.apple.quarantine "$targetApp" 2>/dev/null || :\n'
    'open "$targetApp"\n'
    'rm -rf "$stagingDir"\n';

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
