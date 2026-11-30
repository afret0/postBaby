import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/main.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/code_snippet.dart';
import 'package:postbaby/ui/collection_docs.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  group('说明页状态机', () {
    var now = 1700000000000;
    late AppDb db;
    late SyncEngine sync;
    late AppState state;
    late String colId;
    late String reqId;

    setUp(() async {
      now = 1700000000000;
      db = AppDb(NativeDatabase.memory(), clock: () => now);
      await db.setSetting(AppDb.syncAutoKey, 'false');
      sync = SyncEngine(db);
      await sync.init();
      state = AppState(db, sync);
      state.docsAutoSync.dispose();
      await state.init();
      colId = state.collections.first.id;
      reqId = await db.createRequest(colId, name: 'req');
      await db.saveRequest((await db.requestsOf(colId))
          .first
          .copyWith(folderPath: jsonEncode(['internal', 'sub'])));
      await state.refreshAfterSync();
    });

    tearDown(() async {
      state.dispose();
      sync.dispose();
      await db.close();
    });

    Future<Collection> colRow() => db.collectionById(colId).then((c) => c!);

    test('集合根说明编辑防抖落库, 内容未变不 bump', () async {
      await state.openDoc(colId);
      expect(state.docOpen, isTrue);
      expect(state.docIsFolder, isFalse);
      expect(state.requestId, isNull);
      expect(state.openRequest, isNull);

      now += 1000;
      state.updateDoc(description: '集合说明');
      expect(state.docDirty, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect((await colRow()).description, '集合说明');
      final updated = (await colRow()).updateAt;

      await state.saveDocNow();
      expect((await colRow()).updateAt, updated);
    });

    test('文件夹说明编辑落 folderDocs, 清空删键', () async {
      await state.openDoc(colId, ['internal']);
      expect(state.docIsFolder, isTrue);
      expect(state.docName, 'internal');

      now += 1000;
      state.updateDoc(description: '文件夹说明');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(FolderDocs.decode((await colRow()).folderDocs),
          {'internal': '文件夹说明'});

      now += 1000;
      state.updateDoc(description: '');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect((await colRow()).folderDocs, '{}');
    });

    test('关闭自动保存标记 dirty, 手动保存落库', () async {
      await state.setAutoSave(false);
      await state.openDoc(colId);
      state.updateDoc(description: '手动保存');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(state.docDirty, isTrue);
      expect((await colRow()).description, isNot('手动保存'));

      now += 1000;
      await state.saveDocNow();
      expect(state.docDirty, isFalse);
      expect((await colRow()).description, '手动保存');
    });

    test('切请求时未保存说明自动落盘并关闭说明页', () async {
      await state.setAutoSave(false);
      await state.openDoc(colId);
      state.updateDoc(description: '切请求前');
      expect(state.docDirty, isTrue);

      state.selectRequest(reqId);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await colRow()).description, '切请求前');
      expect(state.docOpen, isFalse);
      expect(state.requestId, reqId);
    });

    test('打开说明页时未保存请求修改自动落盘', () async {
      await state.setAutoSave(false);
      state.selectRequest(reqId);
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://keep.test'));
      await state.openDoc(colId);
      expect(
          (await db.requestsOf(colId))
              .firstWhere((r) => r.id == reqId)
              .url,
          'https://keep.test');
      expect(state.docOpen, isTrue);
    });

    test('关闭自动保存时说明防抖修改转为 dirty 而不是丢弃', () async {
      await state.openDoc(colId);
      state.updateDoc(description: '防抖中');
      await state.setAutoSave(false);
      expect(state.docDirty, isTrue);
      expect((await colRow()).description, isNot('防抖中'));
      await state.setAutoSave(true);
      expect((await colRow()).description, '防抖中');
      expect(state.docDirty, isFalse);
    });

    test('文件夹改名重写子树请求并迁移说明与折叠状态', () async {
      await db.setSetting(
          '${AppDb.collapsedFolderKeyPrefix}$colId/internal/sub', 'true');
      await db.updateFolderDoc(colId, ['internal'], '父说明');
      await db.updateFolderDoc(colId, ['internal', 'sub'], '子说明');
      await state.openDoc(colId, ['internal']);
      state.updateDoc(name: 'outer');
      now += 1000;
      await state.saveDocNow();

      expect(state.docFolderPath, ['outer']);
      expect(state.docName, 'outer');
      final req = (await db.requestsOf(colId)).firstWhere((r) => r.id == reqId);
      expect(jsonDecode(req.folderPath), ['outer', 'sub']);
      final docs = FolderDocs.decode((await colRow()).folderDocs);
      expect(docs, {'outer': '父说明', 'outer/sub': '子说明'});
      expect(
          await db.setting(
              '${AppDb.collapsedFolderKeyPrefix}$colId/internal/sub'),
          '');
      expect(
          await db
              .setting('${AppDb.collapsedFolderKeyPrefix}$colId/outer/sub'),
          'true');
    });

    test('文件夹改名冲突拒绝并回退名称, 说明仍落旧路径', () async {
      await db.createRequest(colId, name: 'other');
      final other = (await db.requestsOf(colId))
          .firstWhere((r) => r.name == 'other');
      await db.saveRequest(
          other.copyWith(folderPath: jsonEncode(['taken'])));
      await state.refreshAfterSync();
      await state.openDoc(colId, ['internal']);
      state.updateDoc(name: 'taken', description: '冲突时说明');
      now += 1000;
      await state.saveDocNow();

      expect(state.docFolderPath, ['internal']);
      expect(state.docName, 'internal');
      expect(state.toast, isNotNull);
      expect(FolderDocs.decode((await colRow()).folderDocs)['internal'],
          '冲突时说明');
      expect(
          jsonDecode((await db.requestsOf(colId))
              .firstWhere((r) => r.id == reqId)
              .folderPath),
          ['internal', 'sub']);
    });

    test('改名撞既有父文件夹或非法字符时拒绝', () async {
      final otherId = await db.createRequest(colId, name: 'other');
      final other = (await db.requestsOf(colId))
          .firstWhere((r) => r.id == otherId);
      await db.saveRequest(
          other.copyWith(folderPath: jsonEncode(['taken', 'deep'])));
      expect(await db.renameFolder(colId, ['internal'], 'taken'), isFalse);
      expect(await db.renameFolder(colId, ['internal'], 'a/b'), isFalse);
      expect(await db.renameFolder(colId, ['internal'], '  '), isFalse);
    });

    test('删除文件夹内最后一个请求关闭文件夹说明页', () async {
      await state.openDoc(colId, ['internal', 'sub']);
      expect(state.docOpen, isTrue);
      await state.deleteRequest(reqId);
      expect(state.docOpen, isFalse);
    });

    test('删除集合关闭说明页', () async {
      await state.openDoc(colId);
      await state.deleteCollection(colId);
      expect(state.docOpen, isFalse);
    });

    test('同步收尾不把说明页顶回记忆请求, 远端说明更新重载草稿', () async {
      state.selectRequest(reqId);
      await state.openDoc(colId);
      await db.setSetting(
          '${AppDb.lastRequestKeyPrefix}${state.workspaceId}', reqId);
      await state.refreshAfterSync();
      expect(state.docOpen, isTrue);
      expect(state.requestId, isNull);
      expect(state.openRequest, isNull);

      now += 1000;
      await db.applyRemoteCollection(
          colId,
          state.workspaceId!,
          (await colRow()).name,
          '远端说明',
          null,
          (await colRow()).createAt,
          now,
          folderDocs: FolderDocs.encode({'internal': '远端文件夹说明'}));
      await state.refreshAfterSync();
      expect(state.docOpen, isTrue);
      expect(state.docDescription, '远端说明');

      await state.openDoc(colId, ['internal']);
      await state.refreshAfterSync();
      expect(state.docDescription, '远端文件夹说明');
    });

    test('dirty 说明不被同步重载覆盖', () async {
      await state.setAutoSave(false);
      await state.openDoc(colId);
      state.updateDoc(description: '本地未保存');
      now += 1000;
      await db.updateCollectionMeta(colId, (await colRow()).name, '远端版本');
      await state.refreshAfterSync();
      expect(state.docDescription, '本地未保存');
      expect(state.docDirty, isTrue);
    });
  });

  group('说明页交互', () {
    var now = 1700000000000;
    late AppDb db;
    late SyncEngine sync;
    late AppState state;
    late String colId;

    setUp(() async {
      now = 1700000000000;
      db = AppDb(NativeDatabase.memory(), clock: () => now);
      await db.setSetting(AppDb.syncAutoKey, 'false');
      sync = SyncEngine(db);
      await sync.init();
      state = AppState(db, sync);
      state.docsAutoSync.dispose();
      await state.init();
      await state.createCollection('Docs');
      colId = state.collections.firstWhere((c) => c.name == 'Docs').id;
      await db.createRequest(colId, name: 'req');
      await db.saveRequest((await db.requestsOf(colId))
          .first
          .copyWith(folderPath: jsonEncode(['internal'])));
      await state.refreshAfterSync();
    });

    tearDown(() async {
      state.dispose();
      sync.dispose();
      await db.close();
    });

    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(PbApp(state: state));
      await tester.pumpAndSettle();
    }

    testWidgets('点集合名打开说明页并展开, 点名不折叠', (tester) async {
      await pumpApp(tester);
      await tester.runAsync(() => state.toggleCollectionCollapsed(colId));
      await tester.pumpAndSettle();
      expect(state.collapsedCollections, contains(colId));

      await tester.tap(find.text('Docs'));
      await tester.pumpAndSettle();
      expect(state.docOpen, isTrue);
      expect(state.docIsFolder, isFalse);
      expect(state.collapsedCollections, isNot(contains(colId)),
          reason: '点名应展开而不是折上');
      expect(find.byType(CollectionDocs), findsOneWidget);
      expect(find.byType(CodeSnippetPane), findsNothing);

      await tester.tap(find.text('Docs').first);
      await tester.pumpAndSettle();
      expect(state.docOpen, isTrue, reason: '再点集合名不应折叠');
      expect(state.collapsedCollections, isNot(contains(colId)));
    });

    testWidgets('点文件夹名打开文件夹说明页, 行其余区域仍折叠', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('internal'));
      await tester.pumpAndSettle();
      expect(state.docOpen, isTrue);
      expect(state.docFolderPath, ['internal']);
      expect(find.byType(CollectionDocs), findsOneWidget);

      final row = find
          .ancestor(of: find.text('internal').first,
              matching: find.byType(InkWell))
          .last;
      final rect = tester.getRect(row);
      await tester.tapAt(rect.topLeft + const Offset(20, 5));
      await tester.pumpAndSettle();
      expect(state.collapsedFolders, {'$colId/internal'},
          reason: '点箭头区域应折叠且不关说明页');
      expect(state.docOpen, isTrue);
    });

    testWidgets('选中说明目标行高亮, 切请求关闭说明页恢复编辑器', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('internal'));
      await tester.pumpAndSettle();
      final tokens = pbOf(tester.element(find.byType(CollectionDocs)));
      final highlighted = tester.widgetList<Material>(find.byWidgetPredicate(
          (w) => w is Material && w.color == tokens.accentSoft));
      expect(highlighted, isNotEmpty);

      await tester.runAsync(() async {
        state.selectRequest(state.requests.first.id);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(state.docOpen, isFalse);
      expect(find.byType(CollectionDocs), findsNothing);
    });

    testWidgets('说明区平时渲染 Markdown, 点击编辑失焦回渲染并落库', (tester) async {
      await tester.runAsync(() async {
        await db.updateCollectionMeta(colId, 'Docs', '# 技能说明\n\n正文');
        await state.refreshAfterSync();
      });
      await pumpApp(tester);
      await tester.tap(find.text('Docs').first);
      await tester.pumpAndSettle();
      expect(state.docOpen, isTrue);
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('技能说明'), findsOneWidget);
      final descField = find.descendant(
          of: find.byType(CollectionDocs), matching: find.byType(TextField));
      expect(descField, findsNothing);

      await tester.tap(find.text('技能说明'));
      await tester.pumpAndSettle();
      expect(descField, findsOneWidget);
      await tester.enterText(descField, '# 新技能说明');
      await tester.pumpAndSettle();

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('新技能说明'), findsOneWidget);

      await tester.runAsync(() async {
        await state.flushPendingSave();
        expect((await db.collectionById(colId))!.description, '# 新技能说明');
      });
    });
  });
}