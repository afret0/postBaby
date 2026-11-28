import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/ui/theme.dart';

void main() {
  const palettes = {'light': PbTokens.light, 'dark': PbTokens.dark};
  const methods = [
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
    'HEAD',
    'OPTIONS',
    'GRPC',
  ];

  for (final entry in palettes.entries) {
    final name = entry.key;
    final tokens = entry.value;
    final softOnSurface = Color.alphaBlend(tokens.accentSoft, tokens.surface);

    group('$name palette contrast', () {
      test('body text inks meet 4.5:1 on all surfaces', () {
        for (final background in [
          tokens.paper,
          tokens.surface,
          tokens.surfaceAlt,
          tokens.field,
          softOnSurface,
        ]) {
          for (final ink in [
            tokens.ink,
            tokens.inkMuted,
            tokens.inkFaint,
          ]) {
            expect(
              contrastRatio(ink, background),
              greaterThanOrEqualTo(4.5),
              reason: '$ink on $background',
            );
          }
        }
      });

      test('syntax colors meet 4.5:1 on surface', () {
        for (final color in [
          tokens.syntaxKey,
          tokens.syntaxString,
          tokens.syntaxNumber,
        ]) {
          expect(contrastRatio(color, tokens.surface),
              greaterThanOrEqualTo(4.5));
        }
      });

      test('accent/danger text and send button meet 4.5:1', () {
        expect(contrastRatio(tokens.accentText, tokens.surface),
            greaterThanOrEqualTo(4.5));
        expect(contrastRatio(tokens.accentText, softOnSurface),
            greaterThanOrEqualTo(4.5));
        expect(contrastRatio(tokens.danger, tokens.surface),
            greaterThanOrEqualTo(4.5));
        expect(contrastRatio(tokens.onAccent, tokens.accent),
            greaterThanOrEqualTo(4.5));
      });
    });
  }

  for (final brightness in Brightness.values) {
    final tokens = brightness == Brightness.light
        ? PbTokens.light
        : PbTokens.dark;
    test('method inks readable on $brightness surfaces', () {
      for (final method in methods) {
        for (final background in [
          tokens.surface,
          tokens.surfaceAlt,
          tokens.field,
        ]) {
          expect(
            contrastRatio(
                MethodColors.inkOn(method, background, brightness),
                background),
            greaterThanOrEqualTo(4.5),
            reason: '$method on $background ($brightness)',
          );
        }
      }
    });
  }
}