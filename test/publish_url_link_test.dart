import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/publish_dialog.dart';

const _url = 'https://api-doc.example.com/docs/abc123';

void main() {
  Future<List<String>> pumpLink(
      WidgetTester tester, TargetPlatform platform) async {
    debugDefaultTargetPlatformOverride = platform;
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: PublishedUrlLink(
            url: _url,
            style: const TextStyle(fontSize: 12),
            launcher: (url) async => opened.add(url),
          ),
        ),
      ),
    ));
    return opened;
  }

  MouseCursor outerCursor(WidgetTester tester) {
    return tester
        .widget<MouseRegion>(find
            .descendant(
                of: find.byType(PublishedUrlLink),
                matching: find.byType(MouseRegion))
            .first)
        .cursor;
  }

  group('macOS', () {
    testWidgets('Cmd 按住悬停变小手, 松开还原 I-beam', (tester) async {
      const platform = TargetPlatform.macOS;
      await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
          location: tester.getCenter(find.byType(PublishedUrlLink)));
      await tester.pump();
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.text);
      expect(outerCursor(tester), MouseCursor.defer);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click);
      expect(outerCursor(tester), SystemMouseCursors.click);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.text);
      expect(outerCursor(tester), MouseCursor.defer);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Cmd+左键打开发布地址', (tester) async {
      const platform = TargetPlatform.macOS;
      final opened = await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      expect(opened, [_url]);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('无 Cmd 左键不打开, 保留文本选择', (tester) async {
      const platform = TargetPlatform.macOS;
      final opened = await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      expect(opened, isEmpty);
      expect(find.byType(SelectionArea), findsOneWidget);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('mac 上 Ctrl+左键不打开', (tester) async {
      const platform = TargetPlatform.macOS;
      final opened = await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
          location: tester.getCenter(find.byType(PublishedUrlLink)));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.text);
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      expect(opened, isEmpty);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('触摸带 Cmd 不打开', (tester) async {
      const platform = TargetPlatform.macOS;
      final opened = await pumpLink(tester, platform);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      final touch = await tester.createGesture(kind: PointerDeviceKind.touch);
      await touch.down(center);
      await touch.up();
      await tester.pump();
      expect(opened, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('windows', () {
    testWidgets('Ctrl+左键打开且悬停变小手', (tester) async {
      const platform = TargetPlatform.windows;
      final opened = await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
          location: tester.getCenter(find.byType(PublishedUrlLink)));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click);
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      expect(opened, [_url]);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('win 上 Cmd+左键不打开', (tester) async {
      const platform = TargetPlatform.windows;
      final opened = await pumpLink(tester, platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final center = tester.getCenter(find.byType(PublishedUrlLink));
      await mouse.down(center);
      await mouse.up();
      await tester.pump();
      expect(opened, isEmpty);
      await mouse.removePointer();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}