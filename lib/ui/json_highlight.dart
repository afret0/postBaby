import 'package:flutter/material.dart';

import 'theme.dart';

enum JsonTokenKind { plain, key, string, number, literal }

class JsonToken {
  const JsonToken(this.text, this.kind);

  final String text;
  final JsonTokenKind kind;

  @override
  bool operator ==(Object other) =>
      other is JsonToken && other.text == text && other.kind == kind;

  @override
  int get hashCode => Object.hash(text, kind);

  @override
  String toString() => 'JsonToken($kind, $text)';
}

List<JsonToken> tokenizeJsonLine(String line) {
  final tokens = <JsonToken>[];
  final plain = StringBuffer();
  var i = 0;

  void flushPlain() {
    if (plain.isNotEmpty) {
      tokens.add(JsonToken(plain.toString(), JsonTokenKind.plain));
      plain.clear();
    }
  }

  while (i < line.length) {
    final c = line[i];
    if (c == '"') {
      var j = i + 1;
      while (j < line.length) {
        if (line[j] == r'\') {
          j += 2;
          continue;
        }
        if (line[j] == '"') {
          j++;
          break;
        }
        j++;
      }
      if (j > line.length) {
        j = line.length;
      }
      final text = line.substring(i, j);
      var k = j;
      while (k < line.length && (line[k] == ' ' || line[k] == '\t')) {
        k++;
      }
      final isKey = k < line.length && line[k] == ':';
      flushPlain();
      tokens.add(JsonToken(
          text, isKey ? JsonTokenKind.key : JsonTokenKind.string));
      i = j;
      continue;
    }
    if (c == '-' || (c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39)) {
      var j = i + 1;
      while (j < line.length && _numberChars.contains(line[j])) {
        j++;
      }
      flushPlain();
      tokens.add(JsonToken(line.substring(i, j), JsonTokenKind.number));
      i = j;
      continue;
    }
    const literals = ['true', 'false', 'null'];
    final literal = literals.firstWhere(
      (word) => line.startsWith(word, i),
      orElse: () => '',
    );
    if (literal.isNotEmpty) {
      flushPlain();
      tokens.add(JsonToken(literal, JsonTokenKind.literal));
      i += literal.length;
      continue;
    }
    plain.write(c);
    i++;
  }
  flushPlain();
  return tokens;
}

const _numberChars = '0123456789.eE+-';

List<TextSpan> highlightJsonSpans(String text, PbTokens tokens) {
  final spans = <TextSpan>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    for (final token in tokenizeJsonLine(lines[i])) {
      spans.add(TextSpan(
        text: token.text,
        style: TextStyle(color: _tokenColor(token.kind, tokens)),
      ));
    }
    if (i != lines.length - 1) {
      spans.add(const TextSpan(text: '\n'));
    }
  }
  return spans;
}

Color _tokenColor(JsonTokenKind kind, PbTokens tokens) {
  switch (kind) {
    case JsonTokenKind.key:
      return tokens.syntaxKey;
    case JsonTokenKind.string:
      return tokens.syntaxString;
    case JsonTokenKind.number:
    case JsonTokenKind.literal:
      return tokens.syntaxNumber;
    case JsonTokenKind.plain:
      return tokens.inkMuted;
  }
}