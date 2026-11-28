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

  void mockClipboard(String text) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': text};
        }
        if (call.method == 'Clipboard.hasStrings') {
          return {'value': true};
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