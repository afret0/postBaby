import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'update_apply.dart';

String get updatePlatform {
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  return 'unknown';
}

bool get canInstallInApp => Platform.isMacOS || Platform.isWindows;

Future<String?> existingDownloadPath(String fileName, int expectedSize) async {
  if (expectedSize <= 0) return null;
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  if (file.existsSync() && file.lengthSync() == expectedSize) return file.path;
  return null;
}

Future<String> downloadUpdate(String url, String fileName,
    {required void Function(int received, int total) onProgress,
    required bool Function() isCancelled}) async {
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  if (file.existsSync()) file.deleteSync();
  final client = http.Client();
  IOSink? sink;
  try {
    final res = await client
        .send(http.Request('GET', Uri.parse(url)))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('下载更新失败, status: ${res.statusCode}');
    }
    final total = res.contentLength ?? 0;
    var received = 0;
    sink = file.openWrite();
    await for (final chunk in res.stream) {
      if (isCancelled()) {
        throw const HttpException('下载已取消');
      }
      sink.add(chunk);
      received += chunk.length;
      onProgress(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    developer.log('done, 更新包下载完成, path: ${file.path}, bytes: $received');
    return file.path;
  } catch (err) {
    await sink?.close();
    if (file.existsSync()) file.deleteSync();
    rethrow;
  } finally {
    client.close();
  }
}

Future<PendingUpdate> prepareUpdate(String packagePath, String version) async {
  if (Platform.isMacOS) return _prepareMac(packagePath, version);
  if (Platform.isWindows) return _prepareWindows(packagePath, version);
  throw UnsupportedError('当前平台不支持应用内更新');
}

Future<PendingUpdate> _prepareMac(String dmgPath, String version) async {
  final target = macAppBundlePath(Platform.resolvedExecutable);
  if (target == null) {
    throw const FormatException('运行位置不是 .app 包, 跳过替换');
  }
  final attach = await Process.run(
      'hdiutil', ['attach', '-nobrowse', '-readonly', dmgPath]);
  if (attach.exitCode != 0) {
    throw ProcessException('hdiutil', ['attach'],
        '挂载更新镜像失败: ${attach.stderr}', attach.exitCode);
  }
  final lines = (attach.stdout as String).trim().split('\n');
  final mount = lines.last.split('\t').last.trim();
  final staging = await Directory.systemTemp.createTemp('postbaby_update_');
  try {
    final copy = await Process.run(
        'cp', ['-R', '$mount/postbaby.app', '${staging.path}/postbaby.app']);
    if (copy.exitCode != 0) {
      throw ProcessException(
          'cp', [], '拷出更新应用失败: ${copy.stderr}', copy.exitCode);
    }
    await Process.run('hdiutil', ['detach', mount]);
    await clearQuarantine('${staging.path}/postbaby.app');
    final script = File('${staging.path}/apply.sh');
    script.writeAsStringSync(macApplyScript(
        pid: pid, stagingDir: staging.path, targetApp: target));
    developer.log(
        'done, mac 更新已就绪待退出替换, version: $version, target: $target');
    return PendingUpdate(
      version: version,
      stagingDir: staging.path,
      executable: '/bin/sh',
      arguments: [script.path],
      startProcess: _startDetached,
    );
  } catch (err) {
    await Process.run('hdiutil', ['detach', mount]);
    staging.deleteSync(recursive: true);
    rethrow;
  }
}

Future<PendingUpdate> _prepareWindows(String zipPath, String version) async {
  final staging = await Directory.systemTemp.createTemp('postbaby_update_');
  final extracted = '${staging.path}\\app';
  final expand = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    'Expand-Archive -LiteralPath "$zipPath" -DestinationPath "$extracted" -Force'
  ]);
  if (expand.exitCode != 0) {
    staging.deleteSync(recursive: true);
    throw ProcessException('powershell', ['Expand-Archive'],
        '解压更新包失败: ${expand.stderr}', expand.exitCode);
  }
  if (!File('$extracted\\postbaby.exe').existsSync()) {
    staging.deleteSync(recursive: true);
    throw const FormatException('更新包里没有 postbaby.exe');
  }
  final installDir = File(Platform.resolvedExecutable).parent.path;
  final script = File('${staging.path}\\apply.ps1');
  script.writeAsStringSync(windowsApplyScript());
  developer.log(
      'done, windows 更新已就绪待退出替换, version: $version, dst: $installDir');
  return PendingUpdate(
    version: version,
    stagingDir: staging.path,
    executable: 'powershell',
    arguments: [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      script.path,
      '$pid',
      extracted,
      installDir,
      staging.path,
    ],
    startProcess: _startDetached,
  );
}

Future<void> _startDetached(String executable, List<String> arguments) async {
  await Process.start(executable, arguments, mode: ProcessStartMode.detached);
}

Future<void> clearQuarantine(String path) async {
  if (!Platform.isMacOS) return;
  if (await clearQuarantineAt(path)) {
    developer.log('done, 已清除隔离标记, path: $path');
  }
}