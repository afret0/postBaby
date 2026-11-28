import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  testWidgets('文件夹与请求缩进比集合头深一级，子层逐级再深', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final sync = SyncEngine(db);
    sync.autoSync = false;
    final state = AppState(db, sync);
    await state.init();
    await state.createCollection('C');
    final colId = state.collections.firstWhere((c) => c.name == 'C').id;
    final rF = await db.createRequest(colId, name: 'rF');
    await (db.update(db.requests)..where((t) => t.id.equals(rF)))
        .write(const RequestsCompanion(folderPath: Value('["F"]')));
    final rS = await db.createRequest(colId, name: 'rS');
    await (db.update(db.requests)..where((t) => t.id.equals(rS)))
        .write(const RequestsCompanion(folderPath: Value('["F","S"]')));
    final rRoot = await db.createRequest(colId, name: 'rRoot');
    state.requests = await db.requestsOf(colId);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPbTheme(Brightness.dark),
      home: HomePage(state: state),
    ));
    await tester.pumpAndSettle();

    Set<double> rowIndents(String rowKey) => find
        .descendant(
            of: find.byKey(ValueKey(rowKey)), matching: find.byType(Padding))
        .evaluate()
        .map((e) =>
            (e.widget as Padding).padding.resolve(TextDirection.ltr).left)
        .toSet();

    expect(rowIndents('c:$colId'), contains(spaceSm), reason: '集合头基准');
    expect(rowIndents('f:$colId/F'), contains(spaceSm + 2 + 14),
        reason: '顶层文件夹应比集合头深一级');
    expect(rowIndents('r:$rRoot'), contains(spaceSm + 2 + 14),
        reason: '集合根请求与顶层文件夹同级');
    expect(rowIndents('r:$rF'), contains(spaceSm + 2 + 28),
        reason: '文件夹内请求比文件夹头再深一级');
    expect(rowIndents('f:$colId/F/S'), contains(spaceSm + 2 + 28),
        reason: '子文件夹与父文件夹内请求同级');
    expect(rowIndents('r:$rS'), contains(spaceSm + 2 + 42));

    state.dispose();
    sync.dispose();
    await db.close();
  });
}