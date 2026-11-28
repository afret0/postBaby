import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nativeapi/nativeapi.dart' show DisplayManager, Rectangle;
import 'package:window_manager/window_manager.dart';

import 'data/app_db.dart';
import 'state/app_state.dart';
import 'state/bg_state.dart';
import 'synthetic_paste.dart';
import 'sync/sync_engine.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SyntheticPaste.install();
  if (isDesktopPlatform()) {
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      developer.log('fail, 取不到当前窗口跳过窗口初始化');
    } else {
      final display = DisplayManager.instance.getPrimary();
      if (display != null) {
        final workArea = display.workArea;
        final width = workArea.width < 1280 ? workArea.width * 0.9 : 1280.0;
        final height = workArea.height < 820 ? workArea.height * 0.9 : 820.0;
        window.bounds = Rectangle(
          x: workArea.x + (workArea.width - width) / 2,
          y: workArea.y + (workArea.height - height) / 2,
          width: width,
          height: height,
        );
        display.dispose();
      }
      window.title = 'postBaby';
      window.show();
      window.focus();
      window.dispose();
    }
  }
  final db = AppDb(AppDb.openExecutor());
  await db.ensureDeviceIdentity();
  final sync = SyncEngine(db);
  await sync.init();
  final state = AppState(db, sync);
  await state.init();
  final bg = BgState(db);
  await bg.init();
  developer.log('done, postBaby 启动完成');
  runApp(PbApp(state: state, bg: bg));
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
  const PbApp({super.key, required this.state, this.bg});

  final AppState state;
  final BgState? bg;

  @override
  State<PbApp> createState() => _PbAppState();
}

class _PbAppState extends State<PbApp> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onChanged);
    widget.state.sync.addListener(_onChanged);
    widget.bg?.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onChanged);
    widget.state.sync.removeListener(_onChanged);
    widget.bg?.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'postBaby',
      debugShowCheckedModeBanner: false,
      theme: buildPbTheme(Brightness.light),
      darkTheme: buildPbTheme(Brightness.dark),
      themeMode: widget.state.themeMode,
      home: HomePage(state: widget.state, bg: widget.bg),
    );
  }
}
