import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../snippet/snippet_gen.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

List<TextSpan> highlightSnippetSpans(String text, PbTokens tokens) {
  final spans = <TextSpan>[];
  void add(String value, Color color) {
    if (value.isNotEmpty) {
      spans.add(TextSpan(text: value, style: TextStyle(color: color)));
    }
  }

  final lines = text.split('\n');
  for (var l = 0; l < lines.length; l++) {
    final line = lines[l];
    final plain = StringBuffer();
    var i = 0;
    void flush() {
      add(plain.toString(), tokens.inkMuted);
      plain.clear();
    }

    while (i < line.length) {
      final c = line[i];
      if (c == "'" || c == '"') {
        var j = i + 1;
        while (j < line.length) {
          if (line[j] == r'\') {
            j += 2;
            continue;
          }
          if (line[j] == c) {
            j++;
            break;
          }
          j++;
        }
        if (j > line.length) {
          j = line.length;
        }
        flush();
        add(line.substring(i, j), tokens.syntaxString);
        i = j;
        continue;
      }
      if (c == '-' &&
          i + 1 < line.length &&
          RegExp(r'[A-Za-z-]').hasMatch(line[i + 1])) {
        final match =
            RegExp(r'--?[A-Za-z][\w-]*').matchAsPrefix(line, i);
        if (match != null) {
          flush();
          add(match.group(0)!, tokens.syntaxKey);
          i = match.end;
          continue;
        }
      }
      if (c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39) {
        var j = i + 1;
        while (j < line.length &&
            RegExp(r'[0-9.]').hasMatch(line[j])) {
          j++;
        }
        flush();
        add(line.substring(i, j), tokens.syntaxNumber);
        i = j;
        continue;
      }
      plain.write(c);
      i++;
    }
    flush();
    if (l != lines.length - 1) {
      spans.add(const TextSpan(text: '\n'));
    }
  }
  return spans;
}

class CodeSnippetPane extends StatelessWidget {
  const CodeSnippetPane({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final request = state.openRequest;
    final language =
        snippetLanguageById(state.snippetLang) ?? snippetLanguages.first;
    String? snippet;
    String? hint;
    if (request == null) {
      hint = '打开请求后自动生成代码示例';
    } else if (request.method == 'GRPC') {
      hint = 'gRPC 请求暂不支持代码示例';
    } else {
      snippet = language.generate(SnippetInput.fromRequest(request));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '代码示例',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: textSmall,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: tokens.inkMuted,
                  ),
                ),
              ),
              PbIconButton(
                icon: Icons.copy_outlined,
                size: 15,
                onPressed: snippet == null
                    ? null
                    : () async {
                        final text = snippet!;
                        await Clipboard.setData(ClipboardData(text: text));
                        state.showToast('已复制 ${language.label} 代码');
                        developer.log(
                            'done, 代码示例已复制, lang: ${language.id}, chars: ${text.length}');
                      },
              ),
              PbIconButton(
                icon: Icons.close,
                size: 15,
                onPressed: () => state.setSnippetOpen(false),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, spaceSm),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _languagePicker(tokens, language),
          ),
        ),
        Container(height: 1, color: tokens.hairline),
        Expanded(
          child: snippet == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(spaceMd),
                    child: Text(
                      hint!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: tokens.inkFaint, fontSize: textBody),
                    ),
                  ),
                )
              : _codeArea(snippet, tokens),
        ),
      ],
    );
  }

  Widget _languagePicker(PbTokens tokens, SnippetLanguage language) {
    return PopupMenuButton<String>(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(radiusSm),
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(maxHeight: 420, minWidth: 220),
      onSelected: (id) => state.setSnippetLang(id),
      itemBuilder: (context) => [
        for (final item in snippetLanguages)
          PopupMenuItem(
            value: item.id,
            height: 34,
            child: Text(
              item.label,
              style: TextStyle(
                fontSize: textSmall,
                fontWeight: item.id == language.id
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: item.id == language.id
                    ? tokens.accentText
                    : tokens.ink,
              ),
            ),
          ),
      ],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: spaceSm),
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border.all(color: tokens.hairline),
            borderRadius: BorderRadius.circular(radiusSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Text(
                  language.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: textSmall, color: tokens.ink),
                ),
              ),
              Icon(Icons.arrow_drop_down, size: 16, color: tokens.inkFaint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _codeArea(String snippet, PbTokens tokens) {
    final lines = snippet.split('\n');
    final gutterWidth = 18.0 + lines.length.toString().length * 8.0;
    return Scrollbar(
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectionArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, spaceSm, spaceMd, spaceMd),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectionContainer.disabled(
                    child: SizedBox(
                      width: gutterWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < lines.length; i++)
                            Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontFamily: monoFamily,
                                fontFamilyFallback: cjkMonoFallback,
                                fontSize: textMono,
                                height: monoLineHeight,
                                color: tokens.inkFaint.withValues(alpha: 0.6),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: spaceSm),
                  Text.rich(
                    TextSpan(children: highlightSnippetSpans(snippet, tokens)),
                    style: TextStyle(
                      fontFamily: monoFamily,
                      fontFamilyFallback: cjkMonoFallback,
                      fontSize: textMono,
                      height: monoLineHeight,
                      color: tokens.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}