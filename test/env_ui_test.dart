import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    sync.autoSync = false;
    final state = AppState(db, sync);
    await state.init();
    await state.createEnvironment('A');
    await state.createEnvironment('B');
    return state;
  }

  Future<void> pumpHome(WidgetTester tester, AppState state) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPbTheme(Brightness.dark),
      home: AnimatedBuilder(
        animation: state,
        builder: (_, _) => HomePage(state: state),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> shutdown(AppState state) async {
    state.sync.dispose();
    state.dispose();
    await state.db.close();
  }

  final envSwitcher = find.ancestor(
      of: find.text('{}'), matching: find.byType(PopupMenuButton<String>));

  Finder keyCellOf(String text) => find.byWidgetPredicate((w) =>
      w is TextField &&
      w.decoration?.hintText == 'Key' &&
      w.controller?.text == text);

  testWidgets('顶栏环境下拉只切换激活，编辑走独立按钮', (tester) async {
    final state = await boot();
    await pumpHome(tester, state);

    expect(
        find.descendant(
            of: envSwitcher,
            matching: find.byWidgetPredicate((w) =>
                w is MouseRegion && w.cursor == SystemMouseCursors.click)),
        findsWidgets,
        reason: '下拉 child 走 InkWell，必须显式小手');

    await tester.tap(envSwitcher);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsWidgets);
    expect(find.text('B'), findsWidgets);
    expect(find.text('无环境'), findsWidgets);
    expect(find.text('新建环境'), findsNothing, reason: '下拉不应打开编辑弹窗');

    final bId = state.environments.firstWhere((e) => e.name == 'B').id;
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    expect(state.activeEnvId, bId);
    expect(
        find.descendant(of: envSwitcher, matching: find.text('B')),
        findsOneWidget,
        reason: '顶栏应显示新激活环境名');

    await tester.tap(envSwitcher);
    await tester.pumpAndSettle();
    await tester.tap(find.text('无环境').last);
    await tester.pumpAndSettle();
    expect(state.activeEnvId, isNull);

    final editButton = find.byTooltip('编辑环境变量');
    expect(
        tester.getRect(envSwitcher).right,
        lessThanOrEqualTo(tester.getRect(editButton).left),
        reason: '切换左、编辑右');
    final pill = find
        .ancestor(of: editButton, matching: find.byType(Container))
        .first;
    expect(
        find.descendant(of: pill, matching: envSwitcher), findsOneWidget,
        reason: '编辑与切换必须同一边框容器');

    await tester.tap(editButton);
    await tester.pumpAndSettle();
    expect(find.text('新建环境'), findsOneWidget, reason: '编辑按钮应打开环境弹窗');

    await shutdown(state);
  });

  testWidgets('变量搜索按 KEY+VALUE 过滤，清除恢复，切环境重置', (tester) async {
    final state = await boot();
    final aId = state.environments.firstWhere((e) => e.name == 'A').id;
    await state.saveEnvironmentVars(aId, 'A', [
      KvEntry(key: 'host', value: 'example.com'),
      KvEntry(key: 'user_port', value: '10001'),
    ]);
    await pumpHome(tester, state);
    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();

    final searchField = find.descendant(
        of: find.byWidgetPredicate((w) => w is SizedBox && w.width == 240),
        matching: find.byType(TextField));
    expect(find.widgetWithText(TextField, 'user_port'), findsOneWidget);

    await tester.enterText(searchField, 'HOST');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'host'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'user_port'), findsNothing);
    expect(find.text('匹配 1 条'), findsOneWidget);

    await tester.enterText(searchField, '10001');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'user_port'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'host'), findsNothing);

    await tester.enterText(searchField, 'game-port');
    await tester.pumpAndSettle();
    expect(find.text('无匹配变量'), findsOneWidget);
    expect(find.text('匹配 0 条'), findsOneWidget);

    await tester.tap(find.text('添加「game-port」'));
    await tester.pumpAndSettle();
    expect(keyCellOf('game-port'), findsOneWidget,
        reason: '新行 key 预填查询词且命中过滤');
    expect(find.text('匹配 1 条'), findsOneWidget);
    expect(find.text('无匹配变量'), findsNothing);

    final rowFields = find.descendant(
        of: find
            .ancestor(of: keyCellOf('game-port'), matching: find.byType(Row))
            .first,
        matching: find.byType(TextField));
    expect(rowFields, findsNWidgets(3));
    await tester.enterText(rowFields.at(1), '10099');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    final saved = KvEntry.listFromJson(
        state.environments.firstWhere((e) => e.id == aId).vars);
    expect(
        saved.any((e) => e.key == 'game-port' && e.value == '10099'), isTrue,
        reason: '搜索中添加的变量应随关闭落库');

    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();
    await tester.enterText(searchField, 'host');
    await tester.pumpAndSettle();
    expect(keyCellOf('user_port'), findsNothing);

    final searchBox = find
        .ancestor(of: searchField, matching: find.byType(Container))
        .first;
    await tester.tap(
        find.descendant(of: searchBox, matching: find.byIcon(Icons.close)));
    await tester.pumpAndSettle();
    expect(keyCellOf('user_port'), findsOneWidget);
    expect(keyCellOf('host'), findsOneWidget);
    expect(find.text('匹配 1 条'), findsNothing);

    await tester.enterText(searchField, 'host');
    await tester.pumpAndSettle();
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(searchField).controller!.text, isEmpty,
        reason: '切环境应清空搜索');

    await shutdown(state);
  });

  testWidgets('环境名编辑防抖自动保存，无需回车，搜索重建不丢改名', (tester) async {
    final state = await boot();
    await pumpHome(tester, state);
    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();

    final nameField = find.descendant(
        of: find.byWidgetPredicate((w) => w is SizedBox && w.width == 260),
        matching: find.byType(TextField));
    final aId = state.environments.firstWhere((e) => e.name == 'A').id;

    await tester.enterText(nameField, 'A-renamed');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(state.environments.firstWhere((e) => e.id == aId).name,
        'A-renamed',
        reason: '防抖到期应自动落库，无需回车');

    await tester.enterText(nameField, 'A2');
    final searchField = find.descendant(
        of: find.byWidgetPredicate((w) => w is SizedBox && w.width == 240),
        matching: find.byType(TextField));
    await tester.enterText(searchField, 'host');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(state.environments.firstWhere((e) => e.id == aId).name, 'A2');
    expect(tester.widget<TextField>(nameField).controller!.text, 'A2',
        reason: '搜索触发的重建不得重置名称输入');

    await shutdown(state);
  });

  testWidgets('点遮罩关闭弹窗变量草稿也落库', (tester) async {
    final state = await boot();
    final aId = state.environments.firstWhere((e) => e.name == 'A').id;
    await state.saveEnvironmentVars(
        aId, 'A', [KvEntry(key: 'host', value: 'old-host')]);
    await pumpHome(tester, state);
    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextField, 'old-host'), 'new-host');
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing, reason: '遮罩点击应关闭弹窗');
    final saved = KvEntry.listFromJson(
        state.environments.firstWhere((e) => e.id == aId).vars);
    expect(saved.firstWhere((e) => e.key == 'host').value, 'new-host',
        reason: '遮罩关闭不得丢变量草稿');

    await shutdown(state);
  });

  testWidgets('Esc 关闭弹窗变量草稿也落库', (tester) async {
    final state = await boot();
    final aId = state.environments.firstWhere((e) => e.name == 'A').id;
    await state.saveEnvironmentVars(
        aId, 'A', [KvEntry(key: 'host', value: 'old-host')]);
    await pumpHome(tester, state);
    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextField, 'old-host'), 'esc-host');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing, reason: 'Esc 应关闭弹窗');
    final saved = KvEntry.listFromJson(
        state.environments.firstWhere((e) => e.id == aId).vars);
    expect(saved.firstWhere((e) => e.key == 'host').value, 'esc-host',
        reason: 'Esc 关闭不得丢变量草稿');

    await shutdown(state);
  });

  testWidgets('环境弹窗激活是名称旁文字按钮，远离删除且可切换', (tester) async {
    final state = await boot();
    await pumpHome(tester, state);
    await tester.tap(find.byTooltip('编辑环境变量'));
    await tester.pumpAndSettle();

    final activate = find.widgetWithText(OutlinedButton, '激活');
    expect(activate, findsOneWidget);
    final nameField = find
        .descendant(of: find.byType(Dialog), matching: find.byType(TextField))
        .first;
    final activateRect = tester.getRect(activate);
    final nameRect = tester.getRect(nameField);
    expect(activateRect.left - nameRect.right,
        moreOrLessEquals(spaceSm, epsilon: 1),
        reason: '激活按钮应紧邻名称');
    expect(activateRect.width, greaterThanOrEqualTo(88));
    final deleteRect = tester.getRect(find.byTooltip('删除环境'));
    expect(deleteRect.left - activateRect.right,
        greaterThanOrEqualTo(spaceLg),
        reason: '激活与删除必须拉开距离');

    final aId = state.environments.firstWhere((e) => e.name == 'A').id;
    await tester.tap(activate);
    await tester.pumpAndSettle();
    expect(state.activeEnvId, aId);
    expect(find.widgetWithText(FilledButton, '已激活'), findsOneWidget);
    expect(find.byTooltip('点击取消激活'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '已激活'));
    await tester.pumpAndSettle();
    expect(state.activeEnvId, isNull);
    expect(find.widgetWithText(OutlinedButton, '激活'), findsOneWidget);

    await shutdown(state);
  });
}