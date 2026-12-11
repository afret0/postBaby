import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/app_db.dart';
import 'state/app_state.dart';
import 'state/bg_state.dart';
import 'state/window_prefs.dart';
import 'synthetic_paste.dart';
import 'sync/sync_engine.dart';
import 'ui/home_page.dart';
import 'ui/settings_dialog.dart';
import 'ui/theme.dart';
import 'update/update_checker.dart';
import 'update/update_flow.dart';

final GlobalKey<NavigatorState> pbNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SyntheticPaste.install();
  final db = AppDb(AppDb.openExecutor());
  await db.ensureDeviceIdentity();
  if (isDesktopPlatform()) {
    activeWindowSession = await WindowSession.init(db);
  }
  final sync = SyncEngine(db);
  await sync.init();
  final state = AppState(db, sync);
  await state.init();
  await state.manageApi.reload();
  activeWindowSession?.onCloseFlush = () async {
    await state.flushPendingSave();
  };
  final bg = BgState(db);
  await bg.init();
  developer.log('done, postBaby 启动完成');
  runApp(PbApp(state: state, bg: bg));
  unawaited(clearSelfQuarantine());
}

bool isDesktopPlatform() {
  switch (defaultTargetPlatform) {
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
    case TargetPlatform.linux:
      return true;
    default:
      return false;
  }
}

class PbApp extends StatefulWidget {
  const PbApp(
      {super.key,
      required this.state,
      this.bg,
      this.updateFetcher,
      this.updateCheckInterval = const Duration(minutes: 30)});

  final AppState state;
  final BgState? bg;
  final Future<UpdateRelease?> Function()? updateFetcher;
  final Duration updateCheckInterval;

  @override
  State<PbApp> createState() => _PbAppState();
}

class _PbAppState extends State<PbApp> {
  final FocusNode _shortcutFocus = FocusNode(debugLabel: 'settingsShortcut');
  late final AppLifecycleListener _lifecycle;
  UpdateCheckLoop? _updateLoop;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        developer.log('hit, 应用退出前先落盘未保存修改');
        await widget.state.flushPendingSave();
        return AppExitResponse.exit;
      },
    );
    widget.state.addListener(_onChanged);
    widget.state.sync.addListener(_onChanged);
    widget.bg?.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = pbNavigatorKey.currentContext;
      if (!mounted || ctx == null || !ctx.mounted) return;
      unawaited(checkUpdateSilently(widget.state.db, ctx,
          fetcher: widget.updateFetcher));
    });
    _updateLoop = UpdateCheckLoop(
      db: widget.state.db,
      contextOf: () => pbNavigatorKey.currentContext,
      fetcher: widget.updateFetcher,
      interval: widget.updateCheckInterval,
    )..start();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _updateLoop?.dispose();
    widget.state.removeListener(_onChanged);
    widget.state.sync.removeListener(_onChanged);
    widget.bg?.removeListener(_onChanged);
    _lifecycle.dispose();
    _shortcutFocus.dispose();
    super.dispose();
  }

  void _openSettingsShortcut() {
    developer.log('hit, Cmd/Ctrl+, 打开设置');
    final NavigatorState? nav = pbNavigatorKey.currentState;
    if (nav == null) {
      return;
    }
    ModalRoute<Object?>? top;
    nav.popUntil((Route<dynamic> route) {
      top ??= route is ModalRoute<Object?> ? route : null;
      return true;
    });
    if (top is! PageRoute<dynamic>) {
      if (top?.settings.name == 'settings') {
        developer.log('skip, 设置窗已打开');
      } else {
        developer.log('skip, 最上层已有弹窗, 不叠开设置');
      }
      return;
    }
    showSettings(
      nav.context,
      widget.state,
      bg: widget.bg,
      routeSettings: const RouteSettings(name: 'settings'),
    );
  }

  void _saveShortcut() {
    final state = widget.state;
    final request = state.openRequest;
    if (request == null && !state.docOpen) {
      developer.log('skip, Cmd/Ctrl+S 没有打开的请求或说明页');
      return;
    }
    developer.log(
        'hit, Cmd/Ctrl+S 保存, requestId: ${request?.id}, docCollectionId: ${state.docCollectionId}');
    unawaited(state.flushPendingSave());
  }

  bool get _nativeDesktop {
    if (kIsWeb) {
      return false;
    }
    return Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  }

  bool get _shortcutMeta {
    if (kIsWeb) {
      return defaultTargetPlatform == TargetPlatform.macOS;
    }
    return Platform.isMacOS;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'postBaby',
      debugShowCheckedModeBanner: false,
      navigatorKey: pbNavigatorKey,
      theme: buildPbTheme(Brightness.light),
      darkTheme: buildPbTheme(Brightness.dark),
      themeMode: widget.state.themeMode,
      builder: (BuildContext context, Widget? child) {
        if (!_nativeDesktop || child == null) {
          return child ?? const SizedBox.shrink();
        }
        final bool meta = _shortcutMeta;
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            SingleActivator(
              LogicalKeyboardKey.comma,
              meta: meta,
              control: !meta,
              includeRepeats: false,
            ): _openSettingsShortcut,
            SingleActivator(
              LogicalKeyboardKey.keyS,
              meta: meta,
              control: !meta,
              includeRepeats: false,
            ): _saveShortcut,
          },
          child: Focus(
            focusNode: _shortcutFocus,
            skipTraversal: true,
            child: child,
          ),
        );
      },
      home: HomePage(state: widget.state, bg: widget.bg),
    );
  }
}
