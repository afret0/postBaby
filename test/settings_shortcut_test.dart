import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/main.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';

Future<AppDb> _pumpApp(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  final db = AppDb(NativeDatabase.memory());
  await db.setSetting(AppDb.syncAutoKey, 'false');
  final sync = SyncEngine(db);
  await sync.init();
  final state = AppState(db, sync);
  await state.init();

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
  return db;
}

Future<void> _end(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = null;
  await tester.pump(const Duration(milliseconds: 10));
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey mod, {
  int repeats = 1,
}) async {
  await tester.sendKeyDownEvent(mod);
  for (int i = 0; i < repeats; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
  }
  await tester.sendKeyUpEvent(mod);
  await tester.pumpAndSettle(const Duration(seconds: 1));
}

Finder _settingsDialog() => find.byWidgetPredicate(
    (Widget w) => w.runtimeType.toString() == '_SettingsDialog');

void main() {
  testWidgets('新启动不点击, Cmd+, 打开设置窗', (tester) async {
    await _pumpApp(tester);
    expect(_settingsDialog(), findsNothing);
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(_settingsDialog(), findsOneWidget);
    await _end(tester);
  });

  testWidgets('设置已打开再按 Cmd+, 不叠加; 长按不重复', (tester) async {
    await _pumpApp(tester);
    await _press(tester, LogicalKeyboardKey.metaLeft, repeats: 3);
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(_settingsDialog(), findsOneWidget);
    await _end(tester);
  });

  testWidgets('mac 平台 Ctrl+, 不触发', (tester) async {
    await _pumpApp(tester);
    await _press(tester, LogicalKeyboardKey.controlLeft);
    expect(_settingsDialog(), findsNothing);
    await _end(tester);
  });

  testWidgets('UI 按钮打开的设置窗, Cmd+, 不再叠一层', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_settingsDialog(), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(_settingsDialog(), findsOneWidget);
    await _end(tester);
  });

  testWidgets('关闭设置后 Cmd+, 能再次打开', (tester) async {
    await _pumpApp(tester);
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(_settingsDialog(), findsOneWidget);
    pbNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(_settingsDialog(), findsNothing);
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(_settingsDialog(), findsOneWidget);
    await _end(tester);
  });

  testWidgets('其它弹窗盖着时 Cmd+, 不打开设置', (tester) async {
    await _pumpApp(tester);
    showDialog<void>(
      context: pbNavigatorKey.currentState!.context,
      builder: (BuildContext ctx) =>
          const AlertDialog(title: Text('测试弹窗')),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await _press(tester, LogicalKeyboardKey.metaLeft);
    expect(find.text('测试弹窗'), findsOneWidget);
    expect(_settingsDialog(), findsNothing);
    await _end(tester);
  });
}