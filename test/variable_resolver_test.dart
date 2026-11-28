import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/http/variable_resolver.dart';

void main() {
  group('VarResolver', () {
    test('substitutes and reports unresolved', () {
      final resolver = VarResolver({'host': 'example.com', 'v': 'v1'});
      final result = resolver.resolve('https://{{host}}/api/{{v}}/{{missing}}');
      expect(result.text, 'https://example.com/api/v1/{{missing}}');
      expect(result.unresolved, ['missing']);
    });

    test('nested variables resolved up to maxDepth', () {
      final resolver =
          VarResolver({'a': '{{b}}', 'b': '{{c}}', 'c': 'final'});
      expect(resolver.resolve('{{a}}').text, 'final');
    });

    test('cycle stops at maxDepth without infinite loop', () {
      final resolver = VarResolver({'a': '{{b}}', 'b': '{{a}}'});
      final result = resolver.resolve('{{a}}');
      expect(result.text.contains('{{'), true);
    });

    test('whitespace inside braces tolerated', () {
      final resolver = VarResolver({'x': '1'});
      expect(resolver.resolve('{{ x }}').text, '1');
    });

    test('empty vars leaves text untouched', () {
      final resolver = VarResolver({});
      final result = resolver.resolve('plain text');
      expect(result.text, 'plain text');
      expect(result.unresolved, isEmpty);
    });
  });
}