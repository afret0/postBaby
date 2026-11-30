import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/data/bg_theme.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/state/bg_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/home_page.dart';
import 'package:postbaby/ui/request_editor.dart';
import 'package:postbaby/ui/shell_background.dart';
import 'package:postbaby/ui/theme.dart';

Finder paintedBackground() => find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is ShellBgPainter);

Finder paperFill() => find.byWidgetPredicate(
    (w) => w is ColoredBox && w.color == PbTokens.light.paper);

void main() {
  late AppDb db;
  late AppState state;
  late BgState bg;

  setUp(() async {
    db = AppDb(NativeDatabase.memory());
    state = AppState(db, SyncEngine(db));
    await state.init();
    bg = BgState(db);
    await bg.init();
  });

  tearDown(() async {
    bg.dispose();
    state.dispose();
    await db.close();
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.light),
      home: AnimatedBuilder(
        animation: Listenable.merge([state, bg]),
        builder: (context, _) => HomePage(state: state, bg: bg),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
  }

  testWidgets('缺省渲染背景且点击穿透，全部区域无实色纸底', (tester) async {
    await pumpHome(tester);
    expect(paintedBackground(), findsOneWidget);
    expect(
        find.ancestor(
            of: paintedBackground(),
            matching: find.byWidgetPredicate(
                (w) => w is IgnorePointer && w.ignoring)),
        findsOneWidget);
    expect(paperFill(), findsNothing);

    final collection = state.collections.first;
    final row = find.byKey(ValueKey('c:${collection.id}'));
    await tester.tap(
        find.descendant(of: row, matching: find.byIcon(Icons.chevron_right)));
    await tester.pumpAndSettle();
    expect(state.collapsedCollections.contains(collection.id), isFalse,
        reason: '缺省折叠，点一下展开');
    await tester.tap(
        find.descendant(of: row, matching: find.byIcon(Icons.expand_more)));
    await tester.pumpAndSettle();
    expect(state.collapsedCollections.contains(collection.id), isTrue,
        reason: '再点一下折叠');
  });

  testWidgets('三档范围控制实色纸底包裹与空态卡片透出', (tester) async {
    await pumpHome(tester);
    expect(paperFill(), findsNothing);

    await bg.setScope(BgState.bgScopePane);
    await tester.pumpAndSettle();
    expect(paperFill(), findsNWidgets(2));

    await bg.setScope(BgState.bgScopeEmpty);
    await tester.pumpAndSettle();
    expect(paperFill(), findsNWidgets(3));

    Color? editorCardColor() {
      final container = tester.widget<Container>(find
          .ancestor(
              of: find.byType(RequestEditor),
              matching: find.byType(Container))
          .first);
      return (container.decoration as BoxDecoration?)?.color;
    }

    expect(editorCardColor(), Colors.transparent);
    await state.createRequest(state.collections.first.id);
    await tester.pumpAndSettle();
    expect(editorCardColor(), PbTokens.light.surface);
  });

  testWidgets('不使用主题时不画图案且全部实色', (tester) async {
    await pumpHome(tester);
    expect(paintedBackground(), findsOneWidget);

    await bg.setTheme(shellBgNone);
    await tester.pumpAndSettle();
    expect(paintedBackground(), findsNothing);
    expect(paperFill(), findsNWidgets(3));
  });

  testWidgets('设置页选主题落库并更新行值', (tester) async {
    await pumpHome(tester);
    await openSettings(tester);
    expect(find.text('随机图案'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, '选择…').at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('黛蓝'));
    await tester.pumpAndSettle();

    expect(bg.themeId, shellBgIndigo);
    expect(await db.setting(bgThemeSettingKey), shellBgIndigo);
    expect(find.text('黛蓝'), findsOneWidget);
  });

  testWidgets('设置页随机生成可连刷预览且落库更新行值', (tester) async {
    await pumpHome(tester);
    await openSettings(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, '选择…').at(0));
    await tester.pumpAndSettle();
    expect(find.text('随机生成'), findsOneWidget);

    await tester.tap(find.text('随机生成'));
    await tester.pumpAndSettle();
    expect(bg.themeId, shellBgRandom);
    final firstSeed = bg.theme!.seed;
    expect(find.text('随机生成'), findsOneWidget);

    await tester.tap(find.text('随机生成'));
    await tester.pumpAndSettle();
    expect(bg.theme!.seed, isNot(firstSeed));
    expect(await db.setting(bgThemeSettingKey), shellBgRandom);

    final painter = tester
        .widget<CustomPaint>(paintedBackground().first)
        .painter as ShellBgPainter;
    expect(painter.theme.id, shellBgRandom);
    expect(painter.theme.seed, bg.theme!.seed);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('随机生成'), findsNothing);
    expect(find.text('随机图案'), findsOneWidget);
  });

  testWidgets('设置页选范围落库并改变透出', (tester) async {
    await pumpHome(tester);
    await openSettings(tester);
    expect(find.text('全部区域'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, '选择…').at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('集合栏'));
    await tester.pumpAndSettle();

    expect(bg.scope, BgState.bgScopePane);
    expect(await db.setting(bgScopeSettingKey), BgState.bgScopePane);
    expect(find.text('集合栏'), findsOneWidget);
    expect(paperFill(), findsNWidgets(2));
  });

  testWidgets('设置页形状勾选落库且全不选为素纸底', (tester) async {
    await pumpHome(tester);
    await openSettings(tester);
    expect(find.text('全部'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, '选择…').at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('大圆'));
    await tester.pumpAndSettle();

    expect(bg.shapes.contains('blob'), isFalse);
    expect(await db.setting(bgShapesSettingKey),
        shellBgAllShapeIds.where((id) => id != 'blob').join(','));
    expect(find.text('11 种'), findsOneWidget);

    for (final kind
        in shellBgShapeKinds.where((k) => k.id != 'blob')) {
      await tester.tap(find.text(kind.name));
      await tester.pumpAndSettle();
    }
    expect(bg.shapes, isEmpty);
    expect(await db.setting(bgShapesSettingKey), '');
    expect(find.text('不使用'), findsWidgets);
  });
}