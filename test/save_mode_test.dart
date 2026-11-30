import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/main.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';

void main() {
  group('保存模式状态机', () {
    var now = 1700000000000;
    late AppDb db;
    late SyncEngine sync;
    late AppState state;

    setUp(() async {
      now = 1700000000000;
      db = AppDb(NativeDatabase.memory(), clock: () => now);
      await db.setSetting(AppDb.syncAutoKey, 'false');
      sync = SyncEngine(db);
      await sync.init();
      state = AppState(db, sync);
      state.docsAutoSync.dispose();
      await state.init();
      await state.createRequest(state.collections.first.id);
    });

    tearDown(() async {
      state.dispose();
      sync.dispose();
      await db.close();
    });

    Future<Request> reqRow(String id) =>
        (db.select(db.requests)..where((t) => t.id.equals(id))).getSingle();

    test('默认自动保存, 编辑防抖后落库', () async {
      expect(state.autoSave, isTrue);
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://auto.test'));
      expect(state.requestDirty, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final row = await reqRow(state.requestId!);
      expect(row.url, 'https://auto.test');
    });

    test('关闭自动保存后编辑不落库并标记未保存, 手动保存才落库', () async {
      await state.setAutoSave(false);
      expect(await db.setting(AppDb.autoSaveKey), 'false');
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://manual.test'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect((await reqRow(id)).url, isNot('https://manual.test'));
      expect(state.requestDirty, isTrue);

      now += 1000;
      await state.saveOpenRequestNow();
      expect((await reqRow(id)).url, 'https://manual.test');
      expect(state.requestDirty, isFalse);
    });

    test('切换请求时未保存修改自动落盘', () async {
      await state.setAutoSave(false);
      final firstId = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://keep.test'));
      expect(state.requestDirty, isTrue);

      await state.createRequest(state.collections.first.id, name: 'second');
      expect(state.requestId, isNot(firstId));
      expect((await reqRow(firstId)).url, 'https://keep.test');
      expect(state.requestDirty, isFalse);
    });

    test('手动保存模式发送不落盘, 自动保存模式发送先落盘', () async {
      await state.setAutoSave(false);
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'http://127.0.0.1:9/'));
      await state.send();
      expect((await reqRow(id)).url, isNot('http://127.0.0.1:9/'));
      expect(state.requestDirty, isTrue);

      await state.setAutoSave(true);
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'http://127.0.0.1:9/'));
      await state.send();
      expect((await reqRow(id)).url, 'http://127.0.0.1:9/');
      expect(state.requestDirty, isFalse);
    });

    test('重新开启自动保存立即落盘未保存修改', () async {
      await state.setAutoSave(false);
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://reenable.test'));
      await state.setAutoSave(true);
      expect((await reqRow(id)).url, 'https://reenable.test');
      expect(state.requestDirty, isFalse);
    });

    test('关闭自动保存时未落盘的防抖修改转为未保存', () async {
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://pending.test'));
      await state.setAutoSave(false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect((await reqRow(id)).url, isNot('https://pending.test'));
      expect(state.requestDirty, isTrue);
    });

    test('自动保存防抖期间同步刷新不覆盖内存编辑, 防抖到期落库新值', () async {
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://pending-sync.test'));
      expect(state.requestDirty, isFalse);
      now += 1000;
      await db.saveRequest(state.openRequest!
          .copyWith(url: 'https://remote.test', updateAt: now));
      await state.refreshAfterSync();
      expect(state.openRequest!.url, 'https://pending-sync.test',
          reason: '防抖中的编辑视同未保存修改, 不得被 db 旧行/远端覆盖');
      expect(state.requests.firstWhere((r) => r.id == id).url,
          'https://pending-sync.test');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect((await reqRow(id)).url, 'https://pending-sync.test',
          reason: '防抖定时器必须落库内存新值而不是被覆盖后的旧值');
    });

    test('有未保存修改时同步刷新不覆盖本地编辑', () async {
      await state.setAutoSave(false);
      final dirty =
          state.openRequest!.copyWith(url: 'https://local-dirty.test');
      state.updateOpenRequest(dirty);
      now += 1000;
      await db.saveRequest(state.openRequest!.copyWith(
          url: 'https://remote.test', updateAt: now));
      await state.refreshAfterSync();
      expect(state.openRequest!.url, 'https://local-dirty.test');
      expect(state.requestDirty, isTrue);
    });

    test('删除打开中的请求清除未保存标记', () async {
      await state.setAutoSave(false);
      final id = state.requestId!;
      state.updateOpenRequest(state.openRequest!.copyWith(url: 'https://x'));
      await state.deleteRequest(id);
      expect(state.openRequest, isNull);
      expect(state.requestDirty, isFalse);
    });
  });

  group('保存 UI 与快捷键', () {
    late AppDb db;
    late SyncEngine sync;
    late AppState state;

    Future<void> pumpApp(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      db = AppDb(NativeDatabase.memory());
      await db.setSetting(AppDb.syncAutoKey, 'false');
      sync = SyncEngine(db);
      await sync.init();
      state = AppState(db, sync);
      state.docsAutoSync.dispose();
      await state.init();
      await state.createRequest(state.collections.first.id);

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(PbApp(state: state, bg: null));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      addTearDown(() async {
        sync.dispose();
        state.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 10));
        await db.close();
      });
    }

    Future<void> pressMeta(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    Finder settingsDialog() => find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_SettingsDialog');

    Finder autoSaveSwitch() => find.descendant(
        of: find.widgetWithText(Row, '自动保存'), matching: find.byType(Switch));

    Finder settingsClose() => find.descendant(
        of: settingsDialog(), matching: find.byIcon(Icons.close));

    Finder saveIcon() => find.byIcon(Icons.save_outlined);

    IconButton saveButton(WidgetTester tester) => tester.widget<IconButton>(
        find.ancestor(of: saveIcon(), matching: find.byType(IconButton)));

    Future<void> end(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = null;
      await tester.pump(const Duration(milliseconds: 10));
    }

    testWidgets('设置页自动保存开关默认开, 关闭后持久化并出现保存按钮', (tester) async {
      await pumpApp(tester);
      expect(find.byIcon(Icons.save_outlined), findsNothing);

      await pressMeta(tester, LogicalKeyboardKey.comma);
      expect(tester.widget<Switch>(autoSaveSwitch()).value, isTrue);
      await tester.tap(autoSaveSwitch());
      await tester.pumpAndSettle();
      expect(state.autoSave, isFalse);
      expect(await db.setting(AppDb.autoSaveKey), 'false');

      await tester.tap(settingsClose());
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.save_outlined), findsOneWidget);
      expect(saveButton(tester).onPressed, isNull);

      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://dirty.test'));
      await tester.pump();
      expect(saveButton(tester).onPressed, isNotNull);

      final id = state.requestId!;
      await tester.tap(saveIcon());
      await tester.pumpAndSettle();
      final row = await (db.select(db.requests)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(row.url, 'https://dirty.test');
      expect(state.requestDirty, isFalse);
      expect(saveButton(tester).onPressed, isNull);

      await pressMeta(tester, LogicalKeyboardKey.comma);
      await tester.tap(autoSaveSwitch());
      await tester.pumpAndSettle();
      expect(await db.setting(AppDb.autoSaveKey), 'true');
      await tester.tap(settingsClose());
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.save_outlined), findsNothing);
      await end(tester);
    });

    testWidgets('Cmd+S 落盘未保存修改', (tester) async {
      await pumpApp(tester);
      await state.setAutoSave(false);
      await tester.pump();
      final id = state.requestId!;
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://cmd-s.test'));
      await tester.pump();
      expect(state.requestDirty, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      final row = await (db.select(db.requests)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(row.url, 'https://cmd-s.test');
      expect(state.requestDirty, isFalse);
      await end(tester);
    });
  });
}