import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import '../ui/update_dialog.dart';
import 'app_version.dart';
import 'update_apply.dart';
import 'update_checker.dart';
import 'update_download.dart';
import 'update_installer.dart';

Future<void> checkUpdateSilently(AppDb db) async {
  if (!canInstallInApp) {
    developer.log('skip, 当前平台不支持应用内更新');
    return;
  }
  final current = await loadAppVersion();
  final release = await fetchLatestRelease();
  if (release == null) return;
  final skipped = await db.setting(updateSkippedVersionKey);
  if (!shouldUpdate(current, release.version, skipped)) {
    developer.log(
        'skip, 启动检查无需更新, current: $current, latest: ${release.version}, skipped: $skipped');
    return;
  }
  developer.log('hit, 启动检查发现新版本开始静默下载, latest: ${release.version}');
  SilentUpdateDownload.instance.ensureStarted(release);
}

Future<void> clearSelfQuarantine() async {
  if (!Platform.isMacOS) return;
  final app = macAppBundlePath(Platform.resolvedExecutable);
  if (app == null) return;
  if (await clearQuarantineAt(app)) {
    developer.log('done, 已清除自身隔离标记, path: $app');
  }
}

Future<void> checkUpdateManually(BuildContext context, AppState state) async {
  state.showToast('正在检查更新…');
  final current = await loadAppVersion();
  final release = await fetchLatestRelease();
  if (release == null) {
    state.showToast('检查更新失败，请稍后重试');
    return;
  }
  if (!shouldUpdate(current, release.version, null)) {
    developer.log('done, 手动检查已是最新, current: $current');
    state.showToast('已是最新版本 $current');
    return;
  }
  if (!canInstallInApp) {
    developer.log(
        'hit, 手动检查发现新版本但当前平台不支持应用内更新, latest: ${release.version}, platform: $updatePlatform');
    state.showToast('发现新版本 v${release.version}，已在浏览器打开下载页');
    await openExternalUrl(release.pageUrl);
    return;
  }
  developer.log('hit, 手动检查发现新版本, latest: ${release.version}');
  SilentUpdateDownload.instance.ensureStarted(release);
  if (!context.mounted) return;
  await showUpdateDialog(context, db: state.db, release: release);
}
