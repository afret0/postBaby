import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/synthetic_paste.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> deliverSynthetic(String method) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      'postbaby/synthetic_paste',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      (_) {},
    );
  }

  final clipboardWrites = <String>[];

  void mockClipboard(String text) {
    clipboardWrites.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': text};
        }
        if (call.method == 'Clipboard.hasStrings') {
          return {'value': true};
        }
        if (call.method == 'Clipboard.setData') {
          clipboardWrites.add((call.arguments as Map)['text'] as String);
          return null;
        }
        return null;
      },
    );
    addTearDown(() => binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
  }

  testWidgets('合成粘贴把剪贴板文本插入聚焦输入框', (tester) async {
    SyntheticPaste.install();
    mockClipboard('from raycast');
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(controller: controller, autofocus: true),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('paste');
    await tester.pumpAndSettle();

    expect(controller.text, 'from raycast');
  });

  testWidgets('合成粘贴可粘进 obscureText 密码框', (tester) async {
    SyntheticPaste.install();
    mockClipboard('p@ssw0rd');
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('paste');
    await tester.pumpAndSettle();

    expect(controller.text, 'p@ssw0rd');
  });

  testWidgets('合成全选选中聚焦输入框全部文本', (tester) async {
    SyntheticPaste.install();
    final controller = TextEditingController(text: 'secret');
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(controller: controller, autofocus: true),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('selectAll');
    await tester.pumpAndSettle();

    expect(controller.selection.baseOffset, 0);
    expect(controller.selection.extentOffset, 'secret'.length);
  });

  testWidgets('合成复制把选中文本写入剪贴板且不改动内容', (tester) async {
    SyntheticPaste.install();
    mockClipboard('');
    final controller = TextEditingController(text: 'hello')
      ..selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(controller: controller, autofocus: true),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('copy');
    await tester.pumpAndSettle();

    expect(clipboardWrites, ['hello']);
    expect(controller.text, 'hello');
  });

  testWidgets('合成剪切清空选区并写入剪贴板', (tester) async {
    SyntheticPaste.install();
    mockClipboard('');
    final controller = TextEditingController(text: 'hello')
      ..selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(controller: controller, autofocus: true),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('cut');
    await tester.pumpAndSettle();

    expect(clipboardWrites, ['hello']);
    expect(controller.text, isEmpty);
  });

  testWidgets('合成撤销与重做回退并恢复上一次编辑', (tester) async {
    SyntheticPaste.install();
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(controller: controller, autofocus: true),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(find.byType(TextField), 'ab');
    await tester.pump(const Duration(milliseconds: 600));

    await deliverSynthetic('undo');
    await tester.pumpAndSettle();
    expect(controller.text, 'a');

    await deliverSynthetic('redo');
    await tester.pumpAndSettle();
    expect(controller.text, 'ab');
  });

  testWidgets('祖先 PasteTextIntent override 优先于标准粘贴', (tester) async {
    SyntheticPaste.install();
    mockClipboard('from raycast');
    var overridden = false;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Actions(
          actions: {
            PasteTextIntent: CallbackAction<PasteTextIntent>(
              onInvoke: (_) {
                overridden = true;
                return null;
              },
            ),
          },
          child: TextField(controller: controller, autofocus: true),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await deliverSynthetic('paste');
    await tester.pumpAndSettle();

    expect(overridden, isTrue);
    expect(controller.text, isEmpty);
  });
}