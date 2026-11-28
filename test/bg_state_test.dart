import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/data/bg_theme.dart';
import 'package:postbaby/state/bg_state.dart';

void main() {
  late AppDb db;
  late BgState bg;

  setUp(() {
    db = AppDb(NativeDatabase.memory());
    bg = BgState(db);
  });

  tearDown(() async {
    bg.dispose();
    await db.close();
  });

  Future<BgState> fresh() async {
    final next = BgState(db);
    addTearDown(next.dispose);
    await next.init();
    return next;
  }

  test('缺省随机且落库并全部区域全部形状', () async {
    await bg.init();
    expect(bg.themeId, shellBgRandom);
    expect(bg.theme, isNotNull);
    expect(bg.scope, BgState.bgScopeFull);
    expect(bg.shapes, shellBgAllShapeIds.toSet());
    expect(bg.active, isTrue);
    expect(await db.setting(bgThemeSettingKey), shellBgRandom);
    expect(await db.setting(bgRandomSettingKey), encodeShellBgTheme(bg.theme!));
  });

  test('缺省随机每次启动重随', () async {
    await bg.init();
    final first = encodeShellBgTheme(bg.theme!);
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(encodeShellBgTheme(next.theme!), isNot(first));
    expect(await db.setting(bgRandomSettingKey), encodeShellBgTheme(next.theme!));
  });

  test('切换主题落库且重启保留并通知', () async {
    await bg.init();
    var notified = 0;
    bg.addListener(() => notified++);
    await bg.setTheme(shellBgIndigo);
    expect(bg.themeId, shellBgIndigo);
    expect(notified, 1);
    expect(await db.setting(bgThemeSettingKey), shellBgIndigo);
    expect((await fresh()).themeId, shellBgIndigo);
  });

  test('不使用是合法值且重启保留并停用透出', () async {
    await bg.init();
    await bg.setTheme(shellBgNone);
    expect(bg.active, isFalse);
    expect(bg.listOpaque, isTrue);
    expect(bg.detailOpaque, isTrue);
    expect(bg.cardOpaque(false), isTrue);
    final next = await fresh();
    expect(next.themeId, shellBgNone);
    expect(next.active, isFalse);
  });

  test('固定主题与不使用重启保留且不重随', () async {
    await bg.init();
    await bg.setTheme(shellBgIndigo);
    final fixed = await fresh();
    expect(fixed.themeId, shellBgIndigo);
    expect(fixed.randomTheme, isNull);
    expect(await db.setting(bgThemeSettingKey), shellBgIndigo);
    await fixed.setTheme(shellBgNone);
    final none = await fresh();
    expect(none.themeId, shellBgNone);
    expect(none.randomTheme, isNull);
    expect(await db.setting(bgThemeSettingKey), shellBgNone);
  });

  test('未知主题不写入且非法存量回退默认随机', () async {
    await bg.init();
    await bg.setTheme('bogus');
    expect(bg.themeId, shellBgRandom);
    expect(await db.setting(bgThemeSettingKey), shellBgRandom);
    await db.setSetting(bgThemeSettingKey, 'bogus');
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(next.theme, isNotNull);
    expect(await db.setting(bgThemeSettingKey), shellBgRandom);
  });

  test('随机生成落库且重启重随并通知', () async {
    await bg.init();
    var notified = 0;
    bg.addListener(() => notified++);
    await bg.randomize(rng: Random(7));
    expect(bg.themeId, shellBgRandom);
    expect(bg.active, isTrue);
    expect(bg.theme, isNotNull);
    expect(notified, 1);
    expect(await db.setting(bgRandomSettingKey), encodeShellBgTheme(bg.theme!));
    expect(await db.setting(bgThemeSettingKey), shellBgRandom);
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(encodeShellBgTheme(next.theme!),
        isNot(encodeShellBgTheme(bg.theme!)));
    expect(await db.setting(bgRandomSettingKey), encodeShellBgTheme(next.theme!));
  });

  test('随机连刷替换旧结果且切走固定主题后可切回', () async {
    await bg.init();
    await bg.randomize(rng: Random(7));
    final first = encodeShellBgTheme(bg.theme!);
    await bg.randomize(rng: Random(8));
    final second = encodeShellBgTheme(bg.theme!);
    expect(second, isNot(first));
    expect(await db.setting(bgRandomSettingKey), second);
    await bg.setTheme(shellBgIndigo);
    expect(bg.theme!.id, shellBgIndigo);
    await bg.setTheme(shellBgRandom);
    expect(encodeShellBgTheme(bg.theme!), second);
  });

  test('随机存量非法被忽略且启动重随覆写', () async {
    await bg.init();
    await db.setSetting(bgThemeSettingKey, shellBgRandom);
    await db.setSetting(bgRandomSettingKey, 'bogus');
    final next = await fresh();
    expect(next.themeId, shellBgRandom);
    expect(next.randomTheme, isNotNull);
    expect(await db.setting(bgRandomSettingKey),
        encodeShellBgTheme(next.theme!));
  });

  test('范围切换落库且非法存量回退默认', () async {
    await bg.init();
    var notified = 0;
    bg.addListener(() => notified++);
    await bg.setScope(BgState.bgScopePane);
    expect(notified, 1);
    expect(await db.setting(bgScopeSettingKey), BgState.bgScopePane);
    expect((await fresh()).scope, BgState.bgScopePane);
    await bg.setScope('bogus');
    expect(bg.scope, BgState.bgScopePane);
    await db.setSetting(bgScopeSettingKey, 'bogus');
    expect((await fresh()).scope, BgState.bgScopeFull);
  });

  test('形状勾选落库全不选为素纸底且重启保留', () async {
    await bg.init();
    await bg.setShapes({'blob', 'tri'});
    expect(await db.setting(bgShapesSettingKey), 'blob,tri');
    expect((await fresh()).shapes, {'blob', 'tri'});
    await bg.setShapes(<String>{});
    expect(await db.setting(bgShapesSettingKey), '');
    final next = await fresh();
    expect(next.shapes, isEmpty);
    expect(next.active, isTrue);
  });

  test('非法形状存量回退全部且未知标识被过滤', () async {
    await bg.init();
    await db.setSetting(bgShapesSettingKey, 'bogus,tri');
    expect((await fresh()).shapes, shellBgAllShapeIds.toSet());
    await bg.setShapes({'blob', 'bogus'});
    expect(bg.shapes, {'blob'});
    expect(await db.setting(bgShapesSettingKey), 'blob');
  });

  test('透出判定随范围变化', () async {
    await bg.init();
    expect(bg.listOpaque, isFalse);
    expect(bg.detailOpaque, isFalse);
    expect(bg.cardOpaque(true), isFalse);
    expect(bg.cardOpaque(false), isFalse);

    await bg.setScope(BgState.bgScopePane);
    expect(bg.listOpaque, isFalse);
    expect(bg.detailOpaque, isTrue);
    expect(bg.cardOpaque(true), isTrue);
    expect(bg.cardOpaque(false), isTrue);

    await bg.setScope(BgState.bgScopeEmpty);
    expect(bg.listOpaque, isTrue);
    expect(bg.detailOpaque, isTrue);
    expect(bg.cardOpaque(true), isTrue);
    expect(bg.cardOpaque(false), isFalse);
  });
}