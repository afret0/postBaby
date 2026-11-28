import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/main.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/code_snippet.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/theme.dart';

Request _request({
  String url = 'https://api.example.com/x',
  String bodyMode = 'none',
  String body = '',
}) =>
    Request(
      id: 'r1',
      collectionId: 'c1',
      name: 'brush',
      method: 'GET',
      url: url,
      headers: '[]',
      params: '[]',
      bodyMode: bodyMode,
      body: body,
      description: '',
      examples: '[]',
      folderPath: '[]',
      createAt: 0,
      updateAt: 0,
    );

Future<AppState> _readyState(AppDb db) async {
  final sync = SyncEngine(db);
  final state = AppState(db, sync);
  await state.init();
  await sync.requestSync('manual');
  return state;
}

Future<AppState> _pumpHome(
    WidgetTester tester, AppState state, double width) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildPbTheme(Brightness.light),
    home: HomePage(state: state),
  ));
  await tester.pumpAndSettle();
  return state;
}

Finder _snippetCard() => find.ancestor(
    of: find.byType(CodeSnippetPane), matching: find.byType(SizedBox));

Future<void> _dragHandleBy(WidgetTester tester, double dx) async {
  final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('snippetWidthHandle'))));
  await gesture.moveBy(const Offset(-20, 0));
  await gesture.moveBy(Offset(dx, 0));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('长行软换行不再横向裁切，行号与逻辑行同行', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final longUrl =
        'https://api.example.com/gift/brush?roomId=3293869&giftId={{gift_id}}&tos=34567890&extra=abcdefghijklmnopqrstuvwxyz';
    state.updateOpenRequest(_request(url: longUrl));
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
              width: 260, height: 600, child: CodeSnippetPane(state: state)),
        ),
      ),
    ));
    await tester.pump();
    expect(
        find.byWidgetPredicate((w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal),
        findsNothing);
    final wrapped = tester.widget<Text>(find.byWidgetPredicate((w) =>
        w is Text &&
        w.textSpan != null &&
        w.textSpan!.toPlainText().contains(longUrl)));
    expect(wrapped.softWrap, isNot(false));
    expect(tester.getSize(find.byWidget(wrapped)).height,
        greaterThan(textMono * monoLineHeight * 1.5));
    final numberOne = find.descendant(
        of: find.byType(SelectionContainer), matching: find.text('1'));
    expect(numberOne, findsWidgets);
    final numberY = tester.getTopLeft(numberOne.first).dy;
    final codeY = tester.getTopLeft(find.byWidget(wrapped)).dy;
    expect((numberY - codeY).abs(), lessThan(1.0));
    await state.flushPendingSave();
    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  testWidgets('代码示例栏可拖宽并持久化，下次启动沿用', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final collectionId = state.collections.first.id;
    await state.createRequest(collectionId);
    await state.flushPendingSave();
    await state.sync.requestSync('manual');
    await _pumpHome(tester, state, 1200);
    expect(tester.getSize(_snippetCard()).width, 340);
    await _dragHandleBy(tester, -60);
    expect(tester.getSize(_snippetCard()).width, 400);
    expect(await db.setting(AppDb.snippetWidthKey), '400');
    final reborn = await _readyState(db);
    await _pumpHome(tester, reborn, 1200);
    expect(tester.getSize(_snippetCard()).width, 400);
    reborn.dispose();
    reborn.sync.dispose();
    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  testWidgets('拖宽 clamp 到 240~560 且未拖动时按窗宽默认', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final collectionId = state.collections.first.id;
    await state.createRequest(collectionId);
    await state.flushPendingSave();
    await state.sync.requestSync('manual');
    await _pumpHome(tester, state, 1200);
    await _dragHandleBy(tester, -400);
    expect(tester.getSize(_snippetCard()).width, 560);
    await _dragHandleBy(tester, 500);
    expect(tester.getSize(_snippetCard()).width, 240);
    expect(await db.setting(AppDb.snippetWidthKey), '240');
    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  testWidgets('代码示例栏折叠成右缘窄条，点击展开恢复原宽并持久化', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final collectionId = state.collections.first.id;
    await state.createRequest(collectionId);
    await state.flushPendingSave();
    await state.sync.requestSync('manual');
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PbApp(state: state));
    await tester.pumpAndSettle();
    await _dragHandleBy(tester, -60);
    expect(tester.getSize(_snippetCard()).width, 400);

    await tester.tap(find.descendant(
        of: find.byType(CodeSnippetPane),
        matching: find.byIcon(Icons.chevron_right)));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.byType(CodeSnippetPane), findsNothing);
    expect(find.text('代码示例'), findsOneWidget);
    expect(await db.setting(AppDb.snippetCollapsedKey), 'true');

    await tester.tap(find.text('代码示例'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.getSize(_snippetCard()).width, 400);
    expect(await db.setting(AppDb.snippetCollapsedKey), 'false');

    await state.setSnippetCollapsed(true);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final reborn = await _readyState(db);
    await tester.pumpWidget(PbApp(state: reborn));
    await tester.pumpAndSettle();
    expect(find.byType(CodeSnippetPane), findsNothing);
    expect(find.text('代码示例'), findsOneWidget);
    reborn.dispose();
    reborn.sync.dispose();
    state.dispose();
    state.sync.dispose();
    await db.close();
  });
}