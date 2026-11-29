import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'json_highlight.dart';
import 'theme.dart';

const codePaneLazyThreshold = 1024 * 1024;

class CodePane extends StatefulWidget {
  const CodePane({
    super.key,
    required this.text,
    this.highlight = false,
    this.header,
  });

  final String text;
  final bool highlight;
  final Widget? header;

  @override
  State<CodePane> createState() => _CodePaneState();
}

class _CodePaneState extends State<CodePane> {
  String? _linesSource;
  List<String> _lines = const [];
  double? _lazyContentWidth;
  String? _spansSource;
  PbTokens? _spansTokens;
  List<TextSpan>? _spans;

  List<String> _splitLines() {
    if (_linesSource != widget.text) {
      _linesSource = widget.text;
      _lines = widget.text.split('\n');
      _lazyContentWidth = null;
    }
    return _lines;
  }

  List<TextSpan> _highlightSpans(PbTokens tokens) {
    if (_spans == null ||
        _spansSource != widget.text ||
        !identical(_spansTokens, tokens)) {
      _spansSource = widget.text;
      _spansTokens = tokens;
      _spans = highlightJsonSpans(widget.text, tokens);
    }
    return _spans!;
  }

  static double _measureWidth(String sample, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: sample, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  double _contentWidth(List<String> lines, TextStyle style) {
    final cached = _lazyContentWidth;
    if (cached != null) {
      return cached;
    }
    var longest = '';
    for (final line in lines) {
      if (line.length > longest.length) {
        longest = line;
      }
    }
    var width = 0.0;
    if (longest.isNotEmpty) {
      final sample =
          longest.length <= 1000 ? longest : longest.substring(0, 1000);
      width = _measureWidth(sample, style) * longest.length / sample.length;
      final hasWideChars = sample.runes.any((rune) => rune > 0x7F);
      if (hasWideChars) {
        width *= 2;
      }
    }
    return _lazyContentWidth = width + spaceMd;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final lines = _splitLines();
    final textStyle = TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: cjkMonoFallback,
      fontSize: textMono,
      height: monoLineHeight,
      color: tokens.ink,
    );
    final numberStyle = textStyle.copyWith(
      color: tokens.inkFaint.withValues(alpha: 0.6),
    );
    if (widget.text.length > codePaneLazyThreshold) {
      return _lazyPane(lines, textStyle, numberStyle);
    }
    return _fullPane(tokens, lines, textStyle, numberStyle);
  }

  Widget _headerBlock() {
    return Padding(
      padding: const EdgeInsets.only(
          left: spaceLg, top: spaceSm, bottom: spaceSm),
      child: widget.header,
    );
  }

  Widget _fullPane(PbTokens tokens, List<String> lines, TextStyle textStyle,
      TextStyle numberStyle) {
    return Scrollbar(
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectionArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, spaceSm, spaceMd, spaceMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.header != null) _headerBlock(),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectionContainer.disabled(
                        child: SizedBox(
                          width: 46,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (var i = 0; i < lines.length; i++)
                                Text('${i + 1}', style: numberStyle),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: spaceMd),
                      widget.highlight
                          ? Text.rich(
                              TextSpan(children: _highlightSpans(tokens)),
                              style: textStyle,
                            )
                          : Text(widget.text, style: textStyle),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _lazyPane(
      List<String> lines, TextStyle textStyle, TextStyle numberStyle) {
    final lineHeight = textMono * monoLineHeight;
    final numberWidth = math.max(
        46.0, _measureWidth('${lines.length}', numberStyle) + spaceSm);
    final contentWidth = _contentWidth(lines, textStyle);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: numberWidth + spaceMd + contentWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.header != null) _headerBlock(),
            Expanded(
              child: SelectionArea(
                child: Scrollbar(
                  child: ListView.builder(
                    padding:
                        const EdgeInsets.fromLTRB(0, spaceSm, spaceMd, spaceMd),
                    itemCount: lines.length,
                    itemExtent: lineHeight,
                    itemBuilder: (context, index) {
                      return Row(
                        children: [
                          SelectionContainer.disabled(
                            child: SizedBox(
                              width: numberWidth,
                              child: Text(
                                '${index + 1}',
                                textAlign: TextAlign.end,
                                style: numberStyle,
                              ),
                            ),
                          ),
                          const SizedBox(width: spaceMd),
                          Flexible(
                            child: Text(
                              lines[index],
                              style: textStyle,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.visible,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}