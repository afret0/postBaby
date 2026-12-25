import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/settings_dialog.dart';
import 'package:postbaby/ui/theme.dart';

class GatedStore implements RemoteStore {
  final gate = Completer<void>();
  final Map<String, Uint8List> files = {};

  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'gated';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    await gate.future;
    final bytes = files[path];
    if (bytes == null) return RemoteReadResult.missing();
    return RemoteReadResult.found(RemoteObject(bytes, '"e"'));
  }

  @override
  Future<String?> write(String path, Uint8List bytes) async {
    files[path] = bytes;
    return '"e"';
  }

  @override
  Future<void> remove(String path) async {
    files.remove(path);
  }

  @override
  Future<List<String>> listDevices() async {
    final ids = <String>{};
    for (final key in files.keys) {
      final parts = key.split('/');
      if (parts.length >= 3 && parts[0] == 'devices') {
        ids.add(parts[1]);
      }
    }
    return ids.toList()..sort();
  }

  @override
  Future<List<String>> listKeys(String prefix) async =>
      files.keys.where((key) => key.startsWith(prefix)).toList()..sort();
}

void main() {
  testWidgets('设置窗同步按钮随引擎状态实时刷新', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    await db.setSetting(AppDb.syncAutoKey, 'false');
    final store = GatedStore();
    final sync = SyncEngine(db, storeOverride: store);
    await sync.init();
    final state = AppState(db, sync);
    await state.init();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSettings(context, state),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('立即同步'), findsOneWidget);

    final pending = sync.requestSync('manual');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('同步中…'), findsOneWidget);

    store.gate.complete();
    await pending;
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('立即同步'), findsOneWidget);

    sync.dispose();
    state.dispose();
    await db.close();
  });

  testWidgets('立即同步完成后弹出结果弹窗', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    await db.setSetting(AppDb.syncAutoKey, 'false');
    final store = GatedStore();
    store.gate.complete();
    final sync = SyncEngine(db, storeOverride: store);
    await sync.init();
    final state = AppState(db, sync);
    await state.init();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSettings(context, state),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.ensureVisible(find.text('立即同步'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('同步完成'), findsOneWidget);
    expect(find.text('上传请求文件'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('同步完成'), findsNothing);

    sync.dispose();
    state.dispose();
    await db.close();
  });

  testWidgets('服务端地址记录原文，打开设置去掉可推断的 scheme', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    await db.setSetting(AppDb.syncAutoKey, 'false');
    await db.setSetting(
        AppDb.syncProtocolKey, AppDb.syncProtocolServer);
    await db.setSetting(
        AppDb.syncServerUrlKey, 'https://api-doc.example.com');
    await db.setSetting(
        AppDb.docsServerUrlKey, 'http://192.168.1.5:8090');
    final store = GatedStore();
    store.gate.complete();
    final sync = SyncEngine(db, storeOverride: store);
    await sync.init();
    final state = AppState(db, sync);
    await state.init();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSettings(context, state),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('api-doc.example.com'), findsOneWidget);
    expect(await db.setting(AppDb.syncServerUrlKey),
        'api-doc.example.com');
    expect(await db.setting(AppDb.docsServerUrlKey),
        '192.168.1.5:8090');

    final docsField =
        find.widgetWithText(TextField, '192.168.1.5:8090');
    await tester.scrollUntilVisible(docsField, 150,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.enterText(docsField, ' 10.0.0.1:9090 ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(await db.setting(AppDb.docsServerUrlKey), '10.0.0.1:9090');

    sync.dispose();
    state.dispose();
    await db.close();
  });
}