import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/request_editor.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  testWidgets('URL 文本与方法按钮垂直居中对齐', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: Builder(builder: (context) {
          final tokens = pbOf(context);
          return Center(
            child: Container(
              height: 42,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: tokens.field,
                border: Border.all(color: tokens.strong),
                borderRadius: BorderRadius.circular(radiusSm + 2),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    alignment: Alignment.center,
                    padding:
                        const EdgeInsets.symmetric(horizontal: spaceMd - 4),
                    child: const Text('POST'),
                  ),
                  Container(width: 1, color: tokens.hairline),
                  Expanded(
                    child: PbUrlField(
                      url: 'https://a.test/path',
                      varsOf: () => {},
                      onChanged: (_) {},
                      onSend: () {},
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    ));
    await tester.pumpAndSettle();

    final urlCenter = tester.getCenter(find.byType(EditableText)).dy;
    final methodCenter = tester.getCenter(find.text('POST')).dy;
    expect((urlCenter - methodCenter).abs(), lessThan(1.0));
  });
}