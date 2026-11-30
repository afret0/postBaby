import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  testWidgets('集合头整行可点（含计数与内边距），按钮不触发折叠', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDb(NativeDatabase.memory());
    final sync = SyncEngine(db);
    sync.autoSync = false;
    final state = AppState(db, sync);
    await state.init();
    await state.createCollection('C');
    final colId =
        state.collections.firstWhere((c) => c.name == 'C').id;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPbTheme(Brightness.dark),
      home: HomePage(state: state),
    ));
    await tester.pumpAndSettle();

    final header = find
        .ancestor(of: find.text('C'), matching: find.byType(InkWell))
        .first;
    final rect = tester.getRect(header);
    final count = find.descendant(of: header, matching: find.text('0'));

    await tester.tap(count);
    await tester.pumpAndSettle();
    expect(state.collapsedCollections, contains(colId), reason: '点计数应折叠');
    await tester.tap(count);
    await tester.pumpAndSettle();
    expect(state.collapsedCollections, isNot(contains(colId)),
        reason: '再点计数应展开');

    await tester.tapAt(rect.topLeft + const Offset(40, 2));
    await tester.pumpAndSettle();
    expect(state.collapsedCollections, contains(colId),
        reason: '点头部内边距应折叠');
    await tester.tapAt(rect.topLeft + const Offset(40, 2));
    await tester.pumpAndSettle();
    expect(state.collapsedCollections, isNot(contains(colId)));

    await tester.tap(
        find.descendant(of: header, matching: find.byTooltip('新建请求')));
    await tester.pumpAndSettle();
    expect(state.collapsedCollections, isNot(contains(colId)),
        reason: '新建按钮不应触发折叠');
    expect(state.requests.length, 1);

    expect(rect.height, lessThanOrEqualTo(40), reason: '集合头应紧凑');

    state.dispose();
    sync.dispose();
    await db.close();
  });
}