import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/ui/theme.dart';
import 'package:postbaby/ui/variables_editor.dart';
import 'package:postbaby/ui/widgets.dart';

void main() {
  Future<TestGesture> hoverAt(WidgetTester tester, Offset target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(target);
    await tester.pump();
    return mouse;
  }

  Future<void> pumpField(
    WidgetTester tester,
    String text,
    Map<String, String> vars,
  ) async {
    final controller = PbVarEditingController(text: text);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 600,
            child: PbVarHover(
              controller: controller,
              varsOf: () => vars,
              child: TextField(
                controller: controller,
                style: const TextStyle(
                    fontFamily: monoFamily, fontSize: textBody, height: 1.4),
                decoration: const InputDecoration(
                  isDense: true,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 14),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  Offset charCenter(WidgetTester tester, int offset, {int index = 0}) {
    final editable = tester
        .renderObjectList<RenderEditable>(
          find.byElementPredicate((e) => e.renderObject is RenderEditable),
        )
        .elementAt(index);
    final rect = editable.getLocalRectForCaret(TextPosition(offset: offset));
    return editable.localToGlobal(rect.center);
  }

  testWidgets('悬停变量显示解析后的值', (tester) async {
    await pumpField(tester, '{{host}}/x', {'host': 'example.com'});
    await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('example.com'), findsOneWidget);
  });

  testWidgets('嵌套变量按发送语义递归解析', (tester) async {
    await pumpField(tester, '{{a}}', {'a': '{{b}}', 'b': 'final'});
    await hoverAt(tester, charCenter(tester, 2));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('final'), findsOneWidget);
  });

  testWidgets('未定义变量提示未定义', (tester) async {
    await pumpField(tester, '{{nope}}', {});
    await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('「nope」未定义'), findsOneWidget);
  });

  testWidgets('悬停非变量区域不显示提示', (tester) async {
    await pumpField(tester, '{{host}}/plain', {'host': 'example.com'});
    await hoverAt(tester, charCenter(tester, 10));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('example.com'), findsNothing);
  });

  testWidgets('移开变量后提示消失', (tester) async {
    await pumpField(tester, '{{host}}/plain', {'host': 'example.com'});
    final mouse = await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('example.com'), findsOneWidget);
    await mouse.moveTo(charCenter(tester, 10));
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
  });

  testWidgets('文本被编辑后提示消失', (tester) async {
    final controller = PbVarEditingController(text: '{{host}}');
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: PbVarHover(
          controller: controller,
          varsOf: () => {'host': 'example.com'},
          child: TextField(controller: controller),
        ),
      ),
    ));
    await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('example.com'), findsOneWidget);
    controller.text = '{{host}}/edited';
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
  });

  testWidgets('KvEditor key 列悬停变量显示解析后的值', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 900,
            child: KvEditor(
              entries: [
                KvEntry(key: '{{token_1}}', value: '{{token_1_value}}'),
              ],
              onChanged: (_) {},
              varsOf: () => {
                'token_1': 'authorization',
                'token_1_value': 'Bearer abc',
              },
            ),
          ),
        ),
      ),
    ));
    await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('authorization'), findsOneWidget);
  });

  testWidgets('KvEditor key 列未定义变量提示未定义', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 900,
            child: KvEditor(
              entries: [KvEntry(key: '{{nope}}', value: 'x')],
              onChanged: (_) {},
              varsOf: () => {},
            ),
          ),
        ),
      ),
    ));
    await hoverAt(tester, charCenter(tester, 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('「nope」未定义'), findsOneWidget);
  });
}