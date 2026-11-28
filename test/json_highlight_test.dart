import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/json_highlight.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  group('tokenizeJsonLine', () {
    test('key vs string classification', () {
      expect(tokenizeJsonLine('  "name": "postBaby",'), [
        const JsonToken('  ', JsonTokenKind.plain),
        const JsonToken('"name"', JsonTokenKind.key),
        const JsonToken(': ', JsonTokenKind.plain),
        const JsonToken('"postBaby"', JsonTokenKind.string),
        const JsonToken(',', JsonTokenKind.plain),
      ]);
    });

    test('escaped quotes stay inside the string token', () {
      expect(tokenizeJsonLine(r'"a\"b": "x\\"'), [
        const JsonToken(r'"a\"b"', JsonTokenKind.key),
        const JsonToken(': ', JsonTokenKind.plain),
        const JsonToken(r'"x\\"', JsonTokenKind.string),
      ]);
    });

    test('numbers and literals', () {
      expect(tokenizeJsonLine('  -12.5e+3,'), [
        const JsonToken('  ', JsonTokenKind.plain),
        const JsonToken('-12.5e+3', JsonTokenKind.number),
        const JsonToken(',', JsonTokenKind.plain),
      ]);
      expect(tokenizeJsonLine('true'), [
        const JsonToken('true', JsonTokenKind.literal),
      ]);
      expect(tokenizeJsonLine('null'), [
        const JsonToken('null', JsonTokenKind.literal),
      ]);
    });

    test('unterminated string consumes the rest of the line', () {
      expect(tokenizeJsonLine('"abc'), [
        const JsonToken('"abc', JsonTokenKind.string),
      ]);
    });

    test('empty line yields no tokens', () {
      expect(tokenizeJsonLine(''), isEmpty);
      expect(tokenizeJsonLine('{'), [
        const JsonToken('{', JsonTokenKind.plain),
      ]);
    });
  });

  test('highlightJsonSpans round-trips the exact text', () {
    const sample = '{\n  "n": -1,\n  "s": "a\\"b",\n  "ok": true,\n'
        '  "list": [1, 2.5, null],\n  "中文": "值"\n}';
    for (final tokens in [PbTokens.light, PbTokens.dark]) {
      final spans = highlightJsonSpans(sample, tokens);
      final rebuilt = spans.map((span) => span.text ?? '').join();
      expect(rebuilt, sample);
    }
  });
}