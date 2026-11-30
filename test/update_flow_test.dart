import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/update/update_apply.dart';
import 'package:postbaby/update/update_checker.dart';
import 'package:postbaby/update/update_download.dart';

UpdateRelease releaseFixture() => const UpdateRelease(
      version: '9.9.9',
      pageUrl: 'https://example.com/release',
      assets: [
        UpdateAsset(
            name: 'postbaby_9.9.9.dmg',
            url: 'https://example.com/mac.dmg',
            size: 10),
        UpdateAsset(
            name: 'postbaby_9.9.9_windows.zip',
            url: 'https://example.com/win.zip',
            size: 20),
      ],
    );

void main() {
  test('静默下载完成拿到路径，同版本不重复下载', () async {
    var calls = 0;
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) async {
        calls++;
        return '/tmp/$name';
      },
    );
    final release = releaseFixture();
    silent.ensureStarted(release);
    final path = await silent.waitReady();
    expect(path, '/tmp/postbaby_9.9.9${Platform.isWindows ? '_windows.zip' : '.dmg'}');
    expect(silent.ready, isTrue);
    silent.ensureStarted(release);
    await silent.waitReady();
    expect(calls, 1);
  });

  test('已有同尺寸包直接复用不下载', () async {
    var calls = 0;
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => '/cached/$name',
      downloader: (url, name,
          {required onProgress, required isCancelled}) async {
        calls++;
        return '/tmp/$name';
      },
    );
    silent.ensureStarted(releaseFixture());
    final path = await silent.waitReady();
    expect(path, startsWith('/cached/'));
    expect(calls, 0);
    expect(silent.received, silent.total);
  });

  test('下载失败记录错误不 ready，restart 重试成功', () async {
    var fail = true;
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) async {
        if (fail) throw const HttpException('boom');
        return '/tmp/$name';
      },
    );
    silent.ensureStarted(releaseFixture());
    await expectLater(silent.waitReady(), throwsA(isA<HttpException>()));
    expect(silent.ready, isFalse);
    expect(silent.error, isA<HttpException>());
    fail = false;
    silent.restart();
    expect(await silent.waitReady(), startsWith('/tmp/'));
    expect(silent.error, isNull);
  });

  test('进度回调更新 received/total 并通知监听', () async {
    final gate = Completer<String>();
    var notified = 0;
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) {
        onProgress(4, 10);
        return gate.future;
      },
    );
    silent.addListener(() => notified++);
    silent.ensureStarted(releaseFixture());
    await Future<void>.delayed(Duration.zero);
    expect(silent.downloading, isTrue);
    expect(silent.received, 4);
    expect(silent.total, 10);
    expect(notified, greaterThan(0));
    gate.complete('/tmp/a.dmg');
    await silent.waitReady();
    expect(silent.downloading, isFalse);
  });

  test('cancel 清空任务，进行中下载的迟到结果被丢弃', () async {
    final gate = Completer<String>();
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) =>
          gate.future,
    );
    silent.ensureStarted(releaseFixture());
    expect(silent.downloading, isTrue);
    silent.cancel();
    expect(silent.version, isNull);
    expect(silent.downloading, isFalse);
    gate.complete('/tmp/late.dmg');
    await Future<void>.delayed(Duration.zero);
    expect(silent.readyPath, isNull);
  });

  test('不支持的平台静默跳过', () async {
    final silent = SilentUpdateDownload(installSupported: false);
    silent.ensureStarted(releaseFixture());
    expect(silent.version, isNull);
    await expectLater(silent.waitReady(), throwsStateError);
  });

  test('mac 安装脚本等 pid 退出后覆盖并重启新版', () {
    final script = macInstallScript(
        pid: 4321, stagingDir: '/tmp/stage', targetApp: '/Applications/postbaby.app');
    expect(script, startsWith('#!/bin/sh\n'));
    expect(script, contains('while kill -0 4321 2>/dev/null; do sleep 0.3; done'));
    expect(script.indexOf('rm -rf "/Applications/postbaby.app"'),
        lessThan(script.indexOf('cp -R "/tmp/stage/postbaby.app"')));
    expect(script, contains('xattr -dr com.apple.quarantine "/Applications/postbaby.app"'));
    expect(script.indexOf('xattr -dr'),
        greaterThan(script.indexOf('cp -R "/tmp/stage/postbaby.app"')));
    expect(script.indexOf('xattr -dr'),
        lessThan(script.indexOf('open "/Applications/postbaby.app"')));
    expect(script.indexOf('cp -R "/tmp/stage/postbaby.app"'),
        lessThan(script.indexOf('open "/Applications/postbaby.app"')));
    expect(script, contains('rm -rf "/tmp/stage"'));
  });

  test('windows 安装脚本等进程退出后 robocopy 并重启新版', () {
    final script = windowsInstallScript();
    expect(script, contains('Wait-Process -Id \$appId'));
    expect(script, contains('robocopy \$src \$dst /E /R:3 /W:1'));
    expect(script.indexOf('robocopy'),
        lessThan(script.indexOf('Start-Process (Join-Path \$dst "postbaby.exe")')));
    expect(script, contains('Remove-Item -Recurse -Force \$root'));
  });

  test('mac 运行路径推导 .app 包位置', () {
    expect(
        macAppBundlePath(
            '/Applications/postbaby.app/Contents/MacOS/postbaby'),
        '/Applications/postbaby.app');
    expect(macAppBundlePath('/usr/local/bin/postbaby'), isNull);
  });
}
