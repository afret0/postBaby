import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/publish/docs_preview.dart';

void main() {
  final template = File('server/web/docs.html').readAsStringSync();
  final snippetsJs = File('server/web/docs_snippets.js').readAsStringSync();
  final markdownJs = File('server/web/docs_markdown.js').readAsStringSync();
  const logoDataUri = 'data:image/png;base64,aGVsbG8=';

  Map<String, dynamic> viewOf({String description = ''}) => {
        'name': '预览文档',
        'updateAt': 1700000000000,
        'collection': {
          'info': {'name': '预览文档', 'description': description},
          'item': [
            {
              'name': '获取用户',
              'request': {
                'method': 'GET',
                'url': {'raw': 'https://api.test/api/users?uid=1'},
                'header': [
                  {'key': 'X-Token', 'value': '{{token}}'},
                ],
              },
              'response': [
                {'name': '成功', 'code': 200, 'status': 'OK', 'body': '{}'},
              ],
            },
          ],
        },
      };

  String build({Map<String, dynamic>? view}) => DocsPreview.buildOfflineHtml(
        template: template,
        snippetsJs: snippetsJs,
        markdownJs: markdownJs,
        logoDataUri: logoDataUri,
        view: view ?? viewOf(),
      );

  test('离线预览内联全部依赖且不再请求服务端', () {
    final html = build();
    expect(html.contains('src="/assets/docs_snippets.js"'), isFalse);
    expect(html.contains('src="/assets/docs_markdown.js"'), isFalse);
    expect(html.contains('PbSnippets'), isTrue);
    expect(html.contains('marked v'), isTrue);
    expect(html.contains('src="/logo.png"'), isFalse);
    expect(html.contains('src="$logoDataUri"'), isTrue);
    expect(html.contains('await fetch('), isFalse);
    expect(html.contains('__PB_VIEW__'), isFalse);
    expect(html.contains('https://api.test/api/users'), isTrue);
    expect(html.contains('function gate'), isFalse);
    expect(html.contains('__DOC_ID__'), isFalse);
    expect(html.contains('restoreSizes();\nrender({'), isTrue);
    expect(html.contains('"updateAt":1700000000000'), isTrue);
    expect(html.contains('获取用户'), isTrue);
    expect('</script>'.allMatches(html).length,
        '</script>'.allMatches(template).length);
  });

  test('内容里的 </script> 被转义不会截断内联脚本', () {
    final html = build(
        view: viewOf(
            description: '</script><script>alert(1)</script>{{host}}'));
    expect(html.contains('</script><script>alert(1)'), isFalse);
    expect(html.contains(r'\u003c/script>\u003cscript>alert(1)'), isTrue);
    expect('</script>'.allMatches(html).length,
        '</script>'.allMatches(template).length);
  });

  test('模板锚点漂移时显式报错而不是静默产出坏文件', () {
    expect(
      () => DocsPreview.buildOfflineHtml(
        template: template.replaceFirst(
            '<script src="/assets/docs_snippets.js"></script>', ''),
        snippetsJs: snippetsJs,
        markdownJs: markdownJs,
        logoDataUri: logoDataUri,
        view: viewOf(),
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('generate 加载真实资产并覆盖写入同一临时文件', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('pb_preview_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final collectionJson = jsonEncode(viewOf()['collection']);
    Future<String> generate() => DocsPreview.generate(
          name: '预览文档',
          collectionJson: collectionJson,
          collectionId: 'col-1',
          nowMs: 1700000000000,
          dirPath: dir.path,
        );
    final path = await generate();
    expect(path, '${dir.path}/postbaby_preview_col-1.html');
    final html = File(path).readAsStringSync();
    expect(html.contains('restoreSizes();\nrender({'), isTrue);
    expect(html.contains('"updateAt":1700000000000'), isTrue);
    expect(html.contains('data:image/png;base64,'), isTrue);
    expect(html.contains('src="/logo.png"'), isFalse);
    expect(await generate(), path);
    expect(dir.listSync().length, 1);
  });
}