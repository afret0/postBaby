import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/ui/theme.dart';
import 'package:postbaby/update/update_apply.dart';
import 'package:postbaby/update/update_checker.dart';
import 'package:postbaby/update/update_download.dart';
import 'package:postbaby/update/update_flow.dart';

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
      mirrorResolve: (version, a) async => null,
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
      mirrorResolve: (version, a) async => null,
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
      mirrorResolve: (version, a) async => null,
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
      mirrorResolve: (version, a) async => null,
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
      mirrorResolve: (version, a) async => null,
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

  test('cancel 删除已下载完成的更新包', () async {
    final deleted = <String>[];
    final silent = SilentUpdateDownload(
      installSupported: true,
      existingCheck: (name, size) async => '/cached/$name',
      mirrorResolve: (version, a) async => null,
      deletePackage: (name) async => deleted.add(name),
      downloader: (url, name,
              {required onProgress, required isCancelled}) async =>
          '/tmp/$name',
    );
    silent.ensureStarted(releaseFixture());
    await silent.waitReady();
    silent.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(deleted, [
      'postbaby_9.9.9${Platform.isWindows ? '_windows.zip' : '.dmg'}'
    ]);
    expect(silent.readyPath, isNull);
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

  group('自动检查下载完成才提醒', () {
    const release = UpdateRelease(
      version: '9.9.9',
      pageUrl: 'https://example.com/release',
      assets: [
        UpdateAsset(
            name: 'postbaby_9.9.9.dmg', url: 'https://x/dmg', size: 100),
        UpdateAsset(
            name: 'postbaby_9.9.9_windows.zip',
            url: 'https://x/win.zip',
            size: 100),
      ],
    );
    late AppDb db;
    late SilentUpdateDownload oldSilent;

    setUp(() {
      db = AppDb(NativeDatabase.memory());
      oldSilent = SilentUpdateDownload.instance;
      updateCurrentVersionOverride = () async => 'v1.0.0';
    });
    tearDown(() async {
      updateCurrentVersionOverride = null;
      SilentUpdateDownload.instance = oldSilent;
      await db.close();
    });

    Future<void> pumpUntil(WidgetTester tester, bool Function() cond,
        {int max = 200}) async {
      for (var i = 0; i < max && !cond(); i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(cond(), isTrue);
    }

    Future<BuildContext> pumpHost(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        theme: buildPbTheme(Brightness.dark),
        home: Builder(builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox());
        }),
      ));
      return ctx;
    }

    Future<String> setting(WidgetTester tester, String key) async {
      var v = '';
      var done = false;
      unawaited(db.setting(key).then((x) {
        v = x;
        done = true;
      }));
      await pumpUntil(tester, () => done);
      return v;
    }

    Future<void> writeSetting(
        WidgetTester tester, String key, String value) async {
      var done = false;
      unawaited(db.setSetting(key, value).then((_) => done = true));
      await pumpUntil(tester, () => done);
    }

    Future<void> drain(WidgetTester tester, Future<void> f) async {
      var done = false;
      unawaited(f.then((_) => done = true));
      await pumpUntil(tester, () => done);
    }

    Future<void> showDialogReady(WidgetTester tester) async {
      await pumpUntil(
          tester, () => find.text('发现新版本 v9.9.9').evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> closeDialog(WidgetTester tester) async {
      await tester.tap(find.text('以后再说'));
      await tester.pumpAndSettle();
    }

    SilentUpdateDownload manager({
      Completer<String>? gate,
      bool installSupported = true,
      Future<String?> Function(String, int)? existingCheck,
      List<String>? deleted,
      List<String>? downloads,
    }) {
      final m = SilentUpdateDownload(
        installSupported: installSupported,
        existingCheck: existingCheck ?? (n, s) async => null,
        mirrorResolve: (version, a) async => null,
        deletePackage: (n) async => deleted?.add(n),
        downloader: (url, name,
            {required onProgress, required isCancelled}) {
          downloads?.add(name);
          return gate != null ? gate.future : Future.value('/tmp/$name');
        },
      );
      SilentUpdateDownload.instance = m;
      return m;
    }

    testWidgets('下载完成前不提醒, 完成后弹升级对话框并记已提醒版本', (tester) async {
      final ctx = await pumpHost(tester);
      final gate = Completer<String>();
      final downloads = <String>[];
      manager(gate: gate, downloads: downloads);
      final f = checkUpdateSilently(db, ctx, fetcher: () async => release);
      await pumpUntil(tester, () => downloads.isNotEmpty);
      expect(find.text('发现新版本 v9.9.9'), findsNothing);
      expect(await setting(tester, updatePromptedVersionKey), isEmpty);
      gate.complete('/tmp/postbaby_9.9.9.dmg');
      await showDialogReady(tester);
      expect(find.text('更新包已下载完成，点击立即更新重启进入新版本'), findsOneWidget);
      expect(await setting(tester, updatePromptedVersionKey), '9.9.9');
      await closeDialog(tester);
      await drain(tester, f);
    });

    testWidgets('下载失败不提醒也不记版本', (tester) async {
      final ctx = await pumpHost(tester);
      SilentUpdateDownload.instance = SilentUpdateDownload(
        installSupported: true,
        existingCheck: (n, s) async => null,
        deletePackage: (n) async {},
        downloader: (url, name,
                {required onProgress, required isCancelled}) =>
            Future.error(const FormatException('net down')),
      );
      await drain(
          tester, checkUpdateSilently(db, ctx, fetcher: () async => release));
      expect(find.text('发现新版本 v9.9.9'), findsNothing);
      expect(await setting(tester, updatePromptedVersionKey), isEmpty);
    });

    testWidgets('同版本只弹一次, 二轮检查不重复提醒', (tester) async {
      final ctx = await pumpHost(tester);
      manager();
      final f = checkUpdateSilently(db, ctx, fetcher: () async => release);
      await showDialogReady(tester);
      await closeDialog(tester);
      await drain(tester, f);
      await drain(
          tester, checkUpdateSilently(db, ctx, fetcher: () async => release));
      expect(find.text('发现新版本 v9.9.9'), findsNothing);
    });

    testWidgets('跳过版本不下载不提醒', (tester) async {
      final ctx = await pumpHost(tester);
      final downloads = <String>[];
      final m = manager(downloads: downloads);
      await writeSetting(tester, updateSkippedVersionKey, '9.9.9');
      await drain(
          tester, checkUpdateSilently(db, ctx, fetcher: () async => release));
      expect(downloads, isEmpty);
      expect(m.version, isNull);
      expect(find.text('发现新版本 v9.9.9'), findsNothing);
    });

    testWidgets('检查在途时重叠调用直接跳过', (tester) async {
      final ctx = await pumpHost(tester);
      final gate = Completer<String>();
      final downloads = <String>[];
      manager(gate: gate, downloads: downloads);
      var fetches = 0;
      Future<UpdateRelease?> fetcher() async {
        fetches++;
        return release;
      }

      final f1 = checkUpdateSilently(db, ctx, fetcher: fetcher);
      await pumpUntil(tester, () => downloads.isNotEmpty);
      await drain(tester, checkUpdateSilently(db, ctx, fetcher: fetcher));
      expect(fetches, 1);
      expect(downloads.length, 1);
      gate.complete('/tmp/postbaby_9.9.9.dmg');
      await showDialogReady(tester);
      await closeDialog(tester);
      await drain(tester, f1);
    });

    testWidgets('跨重启复用已完整包按就绪提醒', (tester) async {
      final ctx = await pumpHost(tester);
      final downloads = <String>[];
      manager(
          existingCheck: (n, s) async => '/tmp/cached.dmg',
          downloads: downloads);
      final f = checkUpdateSilently(db, ctx, fetcher: () async => release);
      await showDialogReady(tester);
      expect(downloads, isEmpty);
      expect(await setting(tester, updatePromptedVersionKey), '9.9.9');
      await closeDialog(tester);
      await drain(tester, f);
    });

    testWidgets('无当前平台产物回退提醒打开下载页', (tester) async {
      const noAsset = UpdateRelease(
          version: '9.9.9', pageUrl: 'https://example.com/release', assets: []);
      final ctx = await pumpHost(tester);
      manager();
      final f = checkUpdateSilently(db, ctx, fetcher: () async => noAsset);
      await showDialogReady(tester);
      expect(find.text('打开下载页'), findsOneWidget);
      expect(await setting(tester, updatePromptedVersionKey), '9.9.9');
      await closeDialog(tester);
      await drain(tester, f);
    });

    testWidgets('下载期间被跳过的版本就绪后不再提醒', (tester) async {
      final ctx = await pumpHost(tester);
      final gate = Completer<String>();
      final downloads = <String>[];
      manager(gate: gate, downloads: downloads);
      final f = checkUpdateSilently(db, ctx, fetcher: () async => release);
      await pumpUntil(tester, () => downloads.isNotEmpty);
      await writeSetting(tester, updateSkippedVersionKey, '9.9.9');
      gate.complete('/tmp/postbaby_9.9.9.dmg');
      await drain(tester, f);
      expect(find.text('发现新版本 v9.9.9'), findsNothing);
      expect(await setting(tester, updatePromptedVersionKey), isEmpty);
    });

    testWidgets('定时复查按间隔再次检查, dispose 后停止', (tester) async {
      final ctx = await pumpHost(tester);
      var fetches = 0;
      Future<UpdateRelease?> fetcher() async {
        fetches++;
        return null;
      }

      final loop = UpdateCheckLoop(
        db: db,
        contextOf: () => ctx,
        fetcher: fetcher,
        interval: const Duration(minutes: 1),
      )..start();
      await tester.pump(const Duration(minutes: 1));
      await pumpUntil(tester, () => fetches == 1);
      await tester.pump(const Duration(minutes: 1));
      await pumpUntil(tester, () => fetches == 2);
      loop.dispose();
      await tester.pump(const Duration(minutes: 1));
      expect(fetches, 2);
    });
  });
}
