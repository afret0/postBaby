import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../publish/docs_preview.dart';
import 'request_editor.dart';
import 'theme.dart';

typedef PbLinkLauncher = Future<void> Function(String url);

bool pbMarkdownLinkOpenModifier() {
  switch (defaultTargetPlatform) {
    case TargetPlatform.macOS:
      return HardwareKeyboard.instance.isMetaPressed;
    case TargetPlatform.windows:
    case TargetPlatform.linux:
      return HardwareKeyboard.instance.isControlPressed;
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return false;
  }
}

class PbMarkdownField extends StatefulWidget {
  const PbMarkdownField({
    super.key,
    required this.text,
    required this.hint,
    required this.onChanged,
    this.launcher,
  });

  final String text;
  final String hint;
  final ValueChanged<String> onChanged;
  final PbLinkLauncher? launcher;

  @override
  State<PbMarkdownField> createState() => _PbMarkdownFieldState();
}

class _PbMarkdownFieldState extends State<PbMarkdownField> {
  bool _editing = false;
  Offset? _downPos;
  bool _linkOpened = false;

  void _enterEdit() {
    setState(() => _editing = true);
  }

  Future<void> _openLink(String href) async {
    developer.log('hit, Cmd/Ctrl+点击打开说明链接, url: $href');
    try {
      final launcher = widget.launcher;
      if (launcher != null) {
        await launcher(href);
      } else {
        await DocsPreview.openFile(href);
      }
      developer.log('done, 说明链接已打开, url: $href');
    } catch (e) {
      developer.log('fail, 说明链接打开浏览器失败, url: $href, err: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    if (_editing) {
      return PbMonoArea(
        text: widget.text,
        hint: widget.hint,
        mono: false,
        autofocus: true,
        onChanged: widget.onChanged,
        onBlur: () {
          if (mounted) {
            setState(() => _editing = false);
          }
        },
      );
    }
    final empty = widget.text.trim().isEmpty;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          _downPos = event.position;
          _linkOpened = false;
        },
        onPointerUp: (event) {
          final down = _downPos;
          _downPos = null;
          if (down == null || (event.position - down).distance >= kTouchSlop) {
            return;
          }
          scheduleMicrotask(() {
            if (!mounted || _editing || _linkOpened) {
              return;
            }
            _enterEdit();
          });
        },
        child: Container(
          width: double.infinity,
          height: double.infinity,
          padding: const EdgeInsets.all(spaceMd),
          decoration: BoxDecoration(
            color: tokens.field,
            borderRadius: BorderRadius.circular(radiusSm),
            border: Border.all(color: tokens.hairline),
          ),
          child: empty
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    widget.hint,
                    style: TextStyle(
                        fontSize: textMono,
                        height: monoLineHeight,
                        color: tokens.inkFaint),
                  ),
                )
              : SelectionArea(
                  child: SingleChildScrollView(
                    child: MarkdownBody(
                      data: widget.text,
                      extensionSet: md.ExtensionSet.gitHubFlavored,
                      styleSheet: pbMarkdownStyleSheet(tokens),
                      onTapLink: (text, href, title) {
                        if (href == null || href.isEmpty) {
                          return;
                        }
                        if (!pbMarkdownLinkOpenModifier()) {
                          developer.log(
                              'skip, 说明链接保持纯文本, 打开需桌面 Cmd/Ctrl+点击, url: $href');
                          _enterEdit();
                          return;
                        }
                        _linkOpened = true;
                        _openLink(href);
                      },
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

MarkdownStyleSheet pbMarkdownStyleSheet(PbTokens tokens) {
  TextStyle sans(double size, FontWeight weight, Color color) => TextStyle(
        fontFamily: miSansFamily,
        fontFamilyFallback: cjkSansFallback,
        fontSize: size,
        fontWeight: weight,
        height: monoLineHeight,
        color: color,
      );
  final mono = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: cjkMonoFallback,
    fontSize: textMono,
    height: monoLineHeight,
    color: tokens.ink,
  );
  return MarkdownStyleSheet(
    p: sans(textBody, FontWeight.w400, tokens.ink),
    a: sans(textBody, FontWeight.w400, tokens.accentText),
    strong: sans(textBody, FontWeight.w600, tokens.ink),
    em: sans(textBody, FontWeight.w400, tokens.ink)
        .copyWith(fontStyle: FontStyle.italic),
    del: sans(textBody, FontWeight.w400, tokens.inkMuted),
    h1: sans(textHeadingLg, FontWeight.w700, tokens.ink),
    h2: sans(textHeadingMd, FontWeight.w700, tokens.ink),
    h3: sans(textName, FontWeight.w600, tokens.ink),
    h4: sans(textTitle, FontWeight.w600, tokens.ink),
    h5: sans(textBody, FontWeight.w600, tokens.ink),
    h6: sans(textBody, FontWeight.w600, tokens.inkMuted),
    h1Padding: const EdgeInsets.only(top: spaceSm, bottom: spaceXs),
    h2Padding: const EdgeInsets.only(top: spaceSm, bottom: spaceXs),
    h3Padding: const EdgeInsets.only(top: spaceSm, bottom: spaceXs),
    listBullet: sans(textBody, FontWeight.w400, tokens.inkMuted),
    listIndent: spaceLg,
    blockSpacing: spaceSm,
    blockquote: sans(textBody, FontWeight.w400, tokens.inkMuted),
    blockquoteDecoration: BoxDecoration(
      color: tokens.surfaceAlt,
      border: Border(left: BorderSide(color: tokens.strong, width: 3)),
      borderRadius: BorderRadius.circular(radiusSm - 4),
    ),
    blockquotePadding:
        const EdgeInsets.symmetric(horizontal: spaceMd - 4, vertical: spaceXs),
    code: mono.copyWith(fontSize: textSmall, backgroundColor: tokens.surfaceAlt),
    codeblockDecoration: BoxDecoration(
      color: tokens.surfaceAlt,
      borderRadius: BorderRadius.circular(radiusSm),
      border: Border.all(color: tokens.hairline),
    ),
    codeblockPadding: const EdgeInsets.all(spaceMd - 4),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: tokens.hairline)),
    ),
    tableHead: sans(textBody, FontWeight.w600, tokens.ink),
    tableBody: sans(textBody, FontWeight.w400, tokens.ink),
    tableBorder: TableBorder.all(color: tokens.hairline),
    tableHeadAlign: TextAlign.left,
    tableCellsPadding:
        const EdgeInsets.symmetric(horizontal: spaceSm, vertical: spaceXs),
    tableCellsDecoration: const BoxDecoration(),
    img: const TextStyle(),
  );
}