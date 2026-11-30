import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/markdown_field.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  Future<void> pumpField(
    WidgetTester tester, {
    required String text,
    required ValueChanged<String> onChanged,
    PbLinkLauncher? launcher,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.light),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(spaceMd),
          child: PbMarkdownField(
            text: text,
            hint: '说明 hint',
            onChanged: onChanged,
            launcher: launcher,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('缺省渲染 Markdown 而不是原文, 点击进入编辑失焦回渲染', (tester) async {
    var text = '# 标题\n\n正文 **加粗**';
    final changes = <String>[];
    await pumpField(tester, text: text, onChanged: changes.add);
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('标题'), findsOneWidget);

    await tester.tap(find.byType(MarkdownBody));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(MarkdownBody), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '# 标题\n\n正文 **加粗**');

    await tester.enterText(find.byType(TextField), '# 新标题');
    await tester.pumpAndSettle();
    expect(changes, ['# 新标题']);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(MarkdownBody), findsOneWidget);
  });

  testWidgets('空文本显示 hint, 点击进入编辑', (tester) async {
    await pumpField(tester, text: '', onChanged: (_) {});
    expect(find.byType(MarkdownBody), findsNothing);
    expect(find.text('说明 hint'), findsOneWidget);
    await tester.tap(find.text('说明 hint'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('渲染态外部更新直接刷新', (tester) async {
    await pumpField(tester, text: '# 一', onChanged: (_) {});
    expect(find.text('一'), findsOneWidget);
    await pumpField(tester, text: '# 二', onChanged: (_) {});
    expect(find.text('一'), findsNothing);
    expect(find.text('二'), findsOneWidget);
  });

  testWidgets('Cmd+点击链接走 launcher, 裸点击进编辑', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final opened = <String>[];
    await pumpField(
      tester,
      text: '[官网](https://example.com)',
      onChanged: (_) {},
      launcher: (url) async => opened.add(url),
    );

    await tester.tap(find.text('官网'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.byType(TextField), findsOneWidget, reason: '裸点击链接应进编辑');

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('官网'));
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(opened, ['https://example.com']);
    expect(find.byType(MarkdownBody), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}