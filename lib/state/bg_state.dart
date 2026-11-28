import 'dart:developer' as developer;
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/app_db.dart';
import '../data/bg_theme.dart';

class BgState extends ChangeNotifier {
  BgState(this.db);

  final AppDb db;

  static const bgThemeDefault = shellBgAmber;
  static const bgScopePane = 'pane';
  static const bgScopeFull = 'full';
  static const bgScopeEmpty = 'empty';
  static const bgScopeDefault = bgScopeFull;

  String themeId = bgThemeDefault;
  String scope = bgScopeDefault;
  Set<String> shapes = shellBgAllShapeIds.toSet();
  ShellBgTheme? randomTheme;

  Future<void> init() async {
    final settings = await db.settingsMap();
    final savedRandom = settings[bgRandomSettingKey];
    if (savedRandom != null) {
      final decoded = decodeShellBgTheme(savedRandom);
      if (decoded == null) {
        developer.log('skip, 随机背景参数非法忽略, raw: $savedRandom');
      } else {
        randomTheme = decoded;
      }
    }
    final savedTheme = settings[bgThemeSettingKey];
    if (savedTheme != null &&
        (isKnownShellBgTheme(savedTheme) ||
            (savedTheme == shellBgRandom && randomTheme != null))) {
      themeId = savedTheme;
    } else if (savedTheme != null) {
      developer.log(
          'skip, 背景主题设置非法回退默认, raw: $savedTheme, fallback: $themeId');
    }
    final savedScope = settings[bgScopeSettingKey];
    if (savedScope == bgScopePane ||
        savedScope == bgScopeFull ||
        savedScope == bgScopeEmpty) {
      scope = savedScope!;
    } else if (savedScope != null) {
      developer.log(
          'skip, 背景范围设置非法回退默认, raw: $savedScope, fallback: $scope');
    }
    final savedShapes = settings[bgShapesSettingKey];
    if (savedShapes != null) {
      final sanitized = sanitizeShellBgShapes(savedShapes);
      if (sanitized == null) {
        developer.log('skip, 背景形状设置非法回退全部, raw: $savedShapes');
      } else {
        shapes = sanitized.isEmpty ? <String>{} : sanitized.split(',').toSet();
      }
    }
    developer.log(
        'done, 背景主题已加载, theme: $themeId, scope: $scope, shapeCount: ${shapes.length}');
  }

  ShellBgTheme? get theme =>
      themeId == shellBgRandom ? randomTheme : shellBgThemeOf(themeId);

  bool get active => theme != null;

  bool get listOpaque => !active || scope == bgScopeEmpty;

  bool get detailOpaque => !active || scope != bgScopeFull;

  bool cardOpaque(bool requestOpen) =>
      !active ||
      (scope != bgScopeFull && !(scope == bgScopeEmpty && !requestOpen));

  Future<void> randomize({Random? rng}) async {
    final next = randomShellBgTheme(rng ?? Random());
    developer.log(
        'done, 随机背景已生成, hue: ${next.hue}, sat: ${next.sat}, light: ${next.light}, seed: ${next.seed}');
    randomTheme = next;
    themeId = shellBgRandom;
    await db.setSetting(bgRandomSettingKey, encodeShellBgTheme(next));
    await db.setSetting(bgThemeSettingKey, shellBgRandom);
    notifyListeners();
  }

  Future<void> setTheme(String value) async {
    if (!isKnownShellBgTheme(value) &&
        !(value == shellBgRandom && randomTheme != null)) {
      developer.log('skip, 未知背景主题标识不写入, bgTheme: $value');
      return;
    }
    if (value == themeId) {
      return;
    }
    developer.log('done, 背景主题已切换, $themeId -> $value');
    themeId = value;
    await db.setSetting(bgThemeSettingKey, value);
    notifyListeners();
  }

  Future<void> setScope(String value) async {
    if (value != bgScopePane &&
        value != bgScopeFull &&
        value != bgScopeEmpty) {
      developer.log('skip, 未知背景范围标识不写入, bgScope: $value');
      return;
    }
    if (value == scope) {
      return;
    }
    developer.log('done, 背景范围已切换, $scope -> $value');
    scope = value;
    await db.setSetting(bgScopeSettingKey, value);
    notifyListeners();
  }

  Future<void> setShapes(Set<String> next) async {
    final cleaned = shellBgShapeKinds
        .where((k) => next.contains(k.id))
        .map((k) => k.id)
        .toSet();
    if (cleaned.length != next.length) {
      developer.log(
          'skip, 背景形状含未知标识已过滤, in: ${next.length}, kept: ${cleaned.length}');
    }
    if (cleaned.length == shapes.length && cleaned.containsAll(shapes)) {
      return;
    }
    developer.log(
        'done, 背景形状已更新, ${shapes.length} -> ${cleaned.length}');
    shapes = cleaned;
    await db.setSetting(bgShapesSettingKey,
        shellBgShapeKinds.where((k) => cleaned.contains(k.id)).map((k) => k.id).join(','));
    notifyListeners();
  }
}