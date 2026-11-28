import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  Future<AppState> boot() async {
    final db = AppDb(NativeDatabase.memory());
    final sync = SyncEngine(db);
    final state = AppState(db, sync);
    await state.init();
    return state;
  }

  Future<void> pumpHome(WidgetTester tester, AppState state, double width) async {
    tester.view.physicalSize = Size(width, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPbTheme(Brightness.dark),
      home: HomePage(state: state),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('宽屏顶栏右侧图标贴右边缘', (tester) async {
    final state = await boot();
    await pumpHome(tester, state, 1280);
    final rect = tester.getRect(find.byTooltip('设置'));
    expect(rect.right, moreOrLessEquals(1280 - spaceMd, epsilon: 1));
    state.sync.dispose();
    state.dispose();
    await state.db.close();
  });

  testWidgets('窄屏顶栏搜索框收缩且仍贴右', (tester) async {
    final state = await boot();
    await pumpHome(tester, state, 750);
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.byTooltip('设置'));
    expect(rect.right, moreOrLessEquals(750 - spaceMd, epsilon: 1));
    state.sync.dispose();
    state.dispose();
    await state.db.close();
  });
}