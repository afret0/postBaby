import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/grpc/grpc_runner.dart';
import 'package:postbaby/http/request_runner.dart';
import 'package:postbaby/ui/code_pane.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  group('响应文本缓存', () {
    test('HttpResult bodyText 与 prettyBody 重复读取返回缓存', () {
      final result = HttpResult(
        ok: true,
        contentType: 'application/json',
        bodyBytes: Uint8List.fromList(utf8.encode('{"a":1,"b":[1,2]}')),
      );
      expect(identical(result.bodyText, result.bodyText), isTrue);
      expect(identical(result.prettyBody, result.prettyBody), isTrue);
      expect(result.prettyBody, '{\n  "a": 1,\n  "b": [\n    1,\n    2\n  ]\n}');
    });

    test('HttpResult 替换 bodyBytes 后缓存失效', () {
      final result = HttpResult(
        ok: true,
        contentType: 'application/json',
        bodyBytes: Uint8List.fromList(utf8.encode('{"a":1}')),
      );
      expect(result.prettyBody, contains('"a": 1'));
      result.bodyBytes = Uint8List.fromList(utf8.encode('{"a":2}'));
      expect(result.bodyText, '{"a":2}');
      expect(result.prettyBody, contains('"a": 2'));
      expect(result.sizeBytes, 7);
    });

    test('GrpcResult messagesText 重复读取返回缓存', () {
      final grpc = GrpcResult(ok: true, messages: [
        {'a': 1},
        {'b': 2},
      ]);
      expect(identical(grpc.messagesText, grpc.messagesText), isTrue);
      expect(grpc.messagesText, '{\n  "a": 1\n}\n\n{\n  "b": 2\n}');
    });
  });

  group('CodePane 懒加载', () {
    Widget wrap(Widget child) => MaterialApp(
          theme: ThemeData(extensions: const [PbTokens.light]),
          home: Scaffold(body: child),
        );

    testWidgets('超阈值只构建可视行', (tester) async {
      final text = List.generate(
              40000, (i) => '{"index": $i, "pad": "aaaaaaaaaaaaaaaaaaaaaaaaaaaa"}')
          .join('\n');
      expect(text.length, greaterThan(codePaneLazyThreshold));
      await tester.pumpWidget(wrap(CodePane(text: text)));
      final textCount = tester.widgetList<Text>(find.byType(Text)).length;
      expect(textCount, lessThan(200));
      expect(find.text('1'), findsOneWidget);
      expect(find.text('40000'), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('阈值内保持全量行号与高亮', (tester) async {
      const text = '{\n  "a": 1\n}';
      await tester.pumpWidget(wrap(const CodePane(text: text, highlight: true)));
      expect(find.text('3'), findsOneWidget);
      expect(find.byType(ListView), findsNothing);
      expect(find.byType(RichText), findsWidgets);
    });
  });
}