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
  });

  test('下载失败记录错误不 ready', () async {
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => null,
      downloader: (url, name,
          {required onProgress, required isCancelled}) async {
        throw const HttpException('boom');
      },
    );
    silent.ensureStarted(releaseFixture());
    await expectLater(silent.waitReady(), throwsA(isA<HttpException>()));
    expect(silent.ready, isFalse);
    expect(silent.error, isA<HttpException>());
  });

  test('不支持的平台静默跳过', () async {
    final silent = SilentUpdateDownload(installSupported: false);
    silent.ensureStarted(releaseFixture());
    expect(silent.version, isNull);
    await expectLater(silent.waitReady(), throwsStateError);
  });

  test('mac 替换脚本等 pid 退出后再覆盖且不自动重启', () {
    final script = macApplyScript(
        pid: 4321, stagingDir: '/tmp/stage', targetApp: '/Applications/postbaby.app');
    expect(script, startsWith('#!/bin/sh\n'));
    expect(script, contains('while kill -0 4321 2>/dev/null; do sleep 0.3; done'));
    expect(script.indexOf('rm -rf "/Applications/postbaby.app"'),
        lessThan(script.indexOf('cp -R "/tmp/stage/postbaby.app"')));
    expect(script, contains('xattr -dr com.apple.quarantine "/Applications/postbaby.app"'));
    expect(script.indexOf('xattr -dr'),
        greaterThan(script.indexOf('cp -R "/tmp/stage/postbaby.app"')));
    expect(script, contains('rm -rf "/tmp/stage"'));
    expect(script.contains('open '), isFalse);
  });

  test('windows 替换脚本等进程退出后 robocopy 且不自动重启', () {
    final script = windowsApplyScript();
    expect(script, contains('Wait-Process -Id \$appId'));
    expect(script, contains('robocopy \$src \$dst /E /R:3 /W:1'));
    expect(script, contains('Remove-Item -Recurse -Force \$root'));
    expect(script.contains('Start-Process'), isFalse);
  });

  test('mac 运行路径推导 .app 包位置', () {
    expect(
        macAppBundlePath(
            '/Applications/postbaby.app/Contents/MacOS/postbaby'),
        '/Applications/postbaby.app');
    expect(macAppBundlePath('/usr/local/bin/postbaby'), isNull);
  });

  test('PendingUpdate.apply 走注入的 starter', () async {
    String? gotExe;
    List<String>? gotArgs;
    final pending = PendingUpdate(
      version: '9.9.9',
      stagingDir: '/tmp/stage',
      executable: '/bin/sh',
      arguments: ['/tmp/stage/apply.sh'],
      startProcess: (exe, args) async {
        gotExe = exe;
        gotArgs = args;
      },
    );
    await pending.apply();
    expect(gotExe, '/bin/sh');
    expect(gotArgs, ['/tmp/stage/apply.sh']);
  });
}