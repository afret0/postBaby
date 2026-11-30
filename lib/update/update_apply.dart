import 'dart:io';

typedef ProcessStarter = Future<void> Function(
    String executable, List<String> arguments);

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

class PendingUpdate {
  PendingUpdate({
    required this.version,
    required this.stagingDir,
    required this.executable,
    required this.arguments,
    required this.startProcess,
  });

  final String version;
  final String stagingDir;
  final String executable;
  final List<String> arguments;
  final ProcessStarter startProcess;

  Future<void> apply() => startProcess(executable, arguments);
}

String macApplyScript({
  required int pid,
  required String stagingDir,
  required String targetApp,
}) =>
    '#!/bin/sh\n'
    'while kill -0 $pid 2>/dev/null; do sleep 0.3; done\n'
    'rm -rf "$targetApp"\n'
    'cp -R "$stagingDir/postbaby.app" "$targetApp"\n'
    'xattr -dr com.apple.quarantine "$targetApp" 2>/dev/null || :\n'
    'rm -rf "$stagingDir"\n';

String windowsApplyScript() => 'param(\$appId, \$src, \$dst, \$root)\n'
    'Wait-Process -Id \$appId -ErrorAction SilentlyContinue\n'
    'robocopy \$src \$dst /E /R:3 /W:1 | Out-Null\n'
    'Remove-Item -Recurse -Force \$root\n';

String? macAppBundlePath(String executablePath) {
  final idx = executablePath.indexOf('.app/');
  if (idx < 0) return null;
  return executablePath.substring(0, idx + 4);
}