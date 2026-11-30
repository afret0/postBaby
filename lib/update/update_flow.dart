import 'dart:developer' as developer;
import 'dart:io';

import 'app_version.dart';
import 'update_apply.dart';
import 'update_checker.dart';
import 'update_download.dart';
import 'update_installer.dart';

PendingUpdate? pendingUpdate;

Future<void> checkUpdateSilently() async {
  if (!canInstallInApp) {
    developer.log('skip, 当前平台不支持应用内更新');
    return;
  }
  final current = await loadAppVersion();
  final release = await fetchLatestRelease();
  if (release == null) return;
  if (!shouldUpdate(current, release.version)) {
    developer.log(
        'skip, 启动检查无需更新, current: $current, latest: ${release.version}');
    return;
  }
  developer.log('hit, 启动检查发现新版本, latest: ${release.version}');
  final silent = SilentUpdateDownload.instance;
  silent.ensureStarted(release);
  try {
    final path = await silent.waitReady();
    pendingUpdate = await prepareUpdate(path, release.version);
    developer.log('done, 新版本已就绪退出后自动替换, version: ${release.version}');
  } catch (err) {
    developer.log('fail, 更新包准备失败, version: ${release.version}, err: $err');
  }
}

Future<void> clearSelfQuarantine() async {
  if (!Platform.isMacOS) return;
  final app = macAppBundlePath(Platform.resolvedExecutable);
  if (app == null) return;
  if (await clearQuarantineAt(app)) {
    developer.log('done, 已清除自身隔离标记, path: $app');
  }
}

Future<void> applyPendingUpdateOnExit() async {
  final p = pendingUpdate;
  if (p == null) return;
  pendingUpdate = null;
  try {
    await p.apply();
    developer.log('done, 退出后替换脚本已派出, version: ${p.version}');
  } catch (err) {
    developer.log('fail, 替换脚本派出失败, version: ${p.version}, err: $err');
  }
}