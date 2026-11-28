import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:nativeapi/nativeapi.dart' show DisplayManager, Rectangle;
import 'package:window_manager/window_manager.dart';

import '../data/app_db.dart';

WindowSession? activeWindowSession;

class WindowPrefs {
  static const defaultWidth = 1280.0;
  static const defaultHeight = 820.0;

  static Rectangle defaultBounds(Rectangle workArea) {
    final width =
        workArea.width < defaultWidth ? workArea.width * 0.9 : defaultWidth;
    final height =
        workArea.height < defaultHeight ? workArea.height * 0.9 : defaultHeight;
    return Rectangle(
      x: workArea.x + (workArea.width - width) / 2,
      y: workArea.y + (workArea.height - height) / 2,
      width: width,
      height: height,
    );
  }

  static double? _finiteNum(Object? value) =>
      value is num ? value.toDouble() : null;

  static Rectangle? decodeBounds(String raw) {
    if (raw.isEmpty) return null;
    Object? parsed;
    try {
      parsed = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (parsed is! Map<String, dynamic>) return null;
    final x = _finiteNum(parsed['x']);
    final y = _finiteNum(parsed['y']);
    final width = _finiteNum(parsed['width']);
    final height = _finiteNum(parsed['height']);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        !x.isFinite ||
        !y.isFinite ||
        !width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0) {
      return null;
    }
    return Rectangle(x: x, y: y, width: width, height: height);
  }

  static String encodeBounds(Rectangle bounds) => jsonEncode({
        'x': bounds.x,
        'y': bounds.y,
        'width': bounds.width,
        'height': bounds.height,
      });

  static bool overlapsWorkArea(Rectangle bounds, List<Rectangle> workAreas) {
    for (final area in workAreas) {
      if (bounds.x < area.x + area.width &&
          bounds.x + bounds.width > area.x &&
          bounds.y < area.y + area.height &&
          bounds.y + bounds.height > area.y) {
        return true;
      }
    }
    return false;
  }

  static Rectangle restoreBounds(
    Rectangle? saved,
    List<Rectangle> workAreas,
    Rectangle primaryWorkArea,
  ) {
    if (saved == null || !overlapsWorkArea(saved, workAreas)) {
      return defaultBounds(primaryWorkArea);
    }
    return saved;
  }
}

class WindowSession {
  WindowSession._(this._db, this._window)
      : _windowId = _window.id,
        _maximized = _window.isMaximized,
        _fullScreen = _window.isFullScreen,
        _minimized = _window.isMinimized;

  final AppDb _db;
  final Window _window;
  final int _windowId;
  bool _maximized;
  bool _fullScreen;
  bool _minimized;
  Timer? _saveTimer;
  ListenerId? _listenerId;
  String? _lastSavedBounds;
  bool? _lastSavedMaximized;
  Future<void> Function()? onCloseFlush;
  bool _closing = false;

  static Future<WindowSession?> init(AppDb db) async {
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      developer.log('fail, 取不到当前窗口跳过窗口初始化');
      return null;
    }
    final displays = DisplayManager.instance.getAll();
    final workAreas = [for (final display in displays) display.workArea];
    for (final display in displays) {
      display.dispose();
    }
    final primary = DisplayManager.instance.getPrimary();
    if (primary == null) {
      developer.log('skip, 取不到主屏工作区, 沿用系统默认窗口位置');
    } else {
      final primaryWorkArea = primary.workArea;
      primary.dispose();
      final savedRaw = await db.setting(AppDb.windowBoundsKey);
      final saved = WindowPrefs.decodeBounds(savedRaw);
      final restored =
          WindowPrefs.restoreBounds(saved, workAreas, primaryWorkArea);
      window.bounds = restored;
      developer.log(saved != null && restored == saved
          ? 'done, 窗口恢复已存尺寸位置, bounds: $restored'
          : 'skip, 无有效已存窗口或完全离屏, 回默认居中, 已存: $savedRaw, bounds: $restored');
      if (await db.setting(AppDb.windowMaximizedKey) == 'true') {
        window.maximize();
        developer.log('done, 窗口按已存状态最大化');
      }
    }
    window.title = 'postBaby';
    window.show();
    window.focus();
    final session = WindowSession._(db, window);
    session._listenerId = WindowManager.instance.addListener(session._onEvent);
    return session;
  }

  void _onEvent(WindowEvent event) {
    if (event.windowId != _windowId) return;
    switch (event) {
      case WindowCloseRequestedEvent(:final request):
        final flush = onCloseFlush;
        if (!_closing && flush != null) {
          final decision = request.defer();
          if (decision == null) {
            developer.log('skip, 关闭请求无法延迟, 尽力落盘不等待');
            unawaited(flush());
          } else {
            _closing = true;
            developer.log('hit, 窗口关闭前先落盘未保存修改');
            unawaited(flush().whenComplete(() {
              decision.accept();
              decision.dispose();
            }));
          }
        }
      case WindowMaximizedEvent():
        _maximized = true;
      case WindowRestoredEvent():
        _maximized = false;
        _minimized = false;
      case WindowMinimizedEvent():
        _minimized = true;
      case WindowEnteredFullScreenEvent():
        _fullScreen = true;
      case WindowExitedFullScreenEvent():
        _fullScreen = false;
      default:
        break;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _save);
  }

  Future<void> _save() async {
    if (_lastSavedMaximized != _maximized) {
      await _db.setSetting(
          AppDb.windowMaximizedKey, _maximized ? 'true' : 'false');
      _lastSavedMaximized = _maximized;
      developer.log('done, 窗口最大化状态已持久化, maximized: $_maximized');
    }
    if (_maximized || _fullScreen || _minimized) return;
    final bounds = _window.bounds;
    if (bounds.width <= 0 || bounds.height <= 0) return;
    final encoded = WindowPrefs.encodeBounds(bounds);
    if (encoded == _lastSavedBounds) return;
    await _db.setSetting(AppDb.windowBoundsKey, encoded);
    _lastSavedBounds = encoded;
    developer.log('done, 窗口尺寸位置已持久化, bounds: $bounds');
  }

  void dispose() {
    _saveTimer?.cancel();
    final listenerId = _listenerId;
    if (listenerId != null) {
      WindowManager.instance.removeListener(listenerId);
    }
    _window.dispose();
  }
}