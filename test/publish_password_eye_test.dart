import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/publish_dialog.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  testWidgets('访问密码小眼睛切换明文/密文, 重开弹窗恢复密文', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDb(NativeDatabase.memory());
    await db.setSetting(AppDb.syncAutoKey, 'false');
    final sync = SyncEngine(db);
    final state = AppState(db, sync);
    await state.init();
    final collection = state.collections.first;
    await db.upsertPublish(
        collectionId: collection.id, docId: 'd1', password: 'secret123');

    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showPublishDialog(context, state, collection),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final passwordField = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.labelText == '访问密码（留空公开）');
    expect(passwordField, findsOneWidget);
    expect(tester.widget<TextField>(passwordField).controller?.text,
        'secret123');
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue,
        reason: '默认密文');
    expect(find.byIcon(Icons.visibility), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
        location: tester.getCenter(find.byIcon(Icons.visibility)));
    await tester.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
        reason: '小眼睛悬停必须是小手');

    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pump();
    expect(tester.widget<TextField>(passwordField).obscureText, isFalse,
        reason: '点一下显示明文');
    expect(find.byIcon(Icons.visibility_off), findsOneWidget);

    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pump();
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue,
        reason: '再点一下恢复密文');
    expect(find.byIcon(Icons.visibility), findsOneWidget);

    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pump();
    expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
    await mouse.removePointer();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue,
        reason: '重开弹窗恢复默认密文');

    sync.dispose();
    state.dispose();
    await db.close();
  });
}