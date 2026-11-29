typedef ProcessStarter = Future<void> Function(
    String executable, List<String> arguments);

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