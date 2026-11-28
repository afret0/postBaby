import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/request_editor.dart';
import 'package:postbaby/ui/response_viewer.dart';
import 'package:postbaby/ui/theme.dart';

Future<AppState> _readyState(AppDb db) async {
  final sync = SyncEngine(db);
  final state = AppState(db, sync);
  await state.init();
  await sync.requestSync('manual');
  return state;
}

Future<AppState> _pumpHome(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildPbTheme(Brightness.light),
    home: HomePage(key: UniqueKey(), state: state),
  ));
  await tester.pumpAndSettle();
  return state;
}

Finder _editorCard() => find.ancestor(
    of: find.byType(RequestEditor), matching: find.byType(SizedBox));

double _editorHeight(WidgetTester tester) =>
    tester.getSize(_editorCard()).height;

double _available(WidgetTester tester) =>
    tester.getSize(_editorCard()).height +
    tester.getSize(find.byType(ResponseViewer)).height;

Future<void> _dragSplitBy(WidgetTester tester, double dy) async {
  final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('editorSplitHandle'))));
  await gesture.moveBy(const Offset(0, 20));
  await gesture.moveBy(Offset(0, dy));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('编辑器/响应分割可拖高并持久化，下次启动沿用', (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    await state.createRequest(state.collections.first.id);
    await state.flushPendingSave();
    await state.sync.requestSync('manual');
    await _pumpHome(tester, state);
    final before = _editorHeight(tester);
    expect(await db.setting(AppDb.paneRatioEditorKey), '');

    await _dragSplitBy(tester, 80);
    final grew = _editorHeight(tester);
    expect(grew, greaterThan(before));
    final saved =
        double.parse(await db.setting(AppDb.paneRatioEditorKey));
    expect(saved, closeTo(grew / _available(tester), 0.005));

    await _dragSplitBy(tester, -40);
    final shrunk = _editorHeight(tester);
    expect(shrunk, lessThan(grew));

    final reborn = await _readyState(db);
    await _pumpHome(tester, reborn);
    expect(_editorHeight(tester), closeTo(shrunk, 0.5));
    reborn.dispose();
    reborn.sync.dispose();
    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  testWidgets('未拖动走默认比例，脏值回退默认，越界值 clamp 到 0.25~0.8',
      (tester) async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    await state.createRequest(state.collections.first.id);
    await state.flushPendingSave();
    await state.sync.requestSync('manual');
    await _pumpHome(tester, state);
    final defaultHeight = _editorHeight(tester);
    expect(defaultHeight, closeTo(_available(tester) * 0.52, 2));

    await db.setSetting(AppDb.paneRatioEditorKey, 'abc');
    final dirty = await _readyState(db);
    await _pumpHome(tester, dirty);
    expect(_editorHeight(tester), closeTo(defaultHeight, 0.01));
    dirty.dispose();
    dirty.sync.dispose();

    await db.setSetting(AppDb.paneRatioEditorKey, '0.95');
    final high = await _readyState(db);
    await _pumpHome(tester, high);
    expect(_editorHeight(tester), closeTo(_available(tester) * 0.8, 2));
    high.dispose();
    high.sync.dispose();

    await db.setSetting(AppDb.paneRatioEditorKey, '0.1');
    final low = await _readyState(db);
    await _pumpHome(tester, low);
    expect(_editorHeight(tester), closeTo(_available(tester) * 0.25, 2));
    low.dispose();
    low.sync.dispose();

    state.dispose();
    state.sync.dispose();
    await db.close();
  });
}