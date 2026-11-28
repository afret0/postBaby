import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'json_highlight.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showExamples(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ExamplesDialog(state: state),
  );
}

class _ExamplesDialog extends StatefulWidget {
  const _ExamplesDialog({required this.state});

  final AppState state;

  @override
  State<_ExamplesDialog> createState() => _ExamplesDialogState();
}

class _ExamplesDialogState extends State<_ExamplesDialog> {
  String? _selectedId;
  bool _showHeaders = false;
  bool _busy = false;

  AppState get state => widget.state;

  List<RequestExample> get _examples => state.openRequestExamples();

  RequestExample? _selected(List<RequestExample> examples) {
    if (examples.isEmpty) {
      return null;
    }
    for (final e in examples) {
      if (e.id == _selectedId) {
        return e;
      }
    }
    return examples.first;
  }

  static String _formatTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  static String _pretty(String raw) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }

  static bool _isJson(String raw) {
    try {
      jsonDecode(raw);
      return true;
    } catch (_) {
      return false;
    }
  }

  Widget _statusBadge(RequestExample example) {
    if (example.status >= 100) {
      return StatusChip(
          status: example.status, statusText: example.statusText);
    }
    return MetaChip(
        '${example.status}${example.statusText.isEmpty ? '' : ' ${example.statusText}'}');
  }

  Future<void> _rename(RequestExample example) async {
    final name = await promptText(context,
        title: '重命名示例', initial: example.name, confirmLabel: '保存');
    if (!mounted || name == null || name.isEmpty || name == example.name) {
      return;
    }
    setState(() => _busy = true);
    await state.renameResponseExample(example.id, name);
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  Future<void> _editBody(RequestExample example) async {
    final controller = TextEditingController(text: example.body);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        final tokens = pbOf(context);
        return Dialog(
          backgroundColor: tokens.surface,
          child: SizedBox(
            width: 720,
            height: 520,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      spaceMd, spaceSm, spaceSm, spaceSm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('编辑示例 Body · ${example.name}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: textTitle,
                                fontWeight: FontWeight.w600,
                                color: tokens.ink)),
                      ),
                      PbIconButton(
                        icon: Icons.close,
                        onPressed: () => Navigator.of(context).pop(false),
                      ),
                    ],
                  ),
                ),
                const HairlineDivider(),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(spaceMd),
                    child: TextField(
                      controller: controller,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: textMono,
                        height: monoLineHeight,
                        color: tokens.ink,
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                ),
                const HairlineDivider(),
                Padding(
                  padding: const EdgeInsets.all(spaceSm),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text('取消',
                            style: TextStyle(color: tokens.inkMuted)),
                      ),
                      const SizedBox(width: spaceSm),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            backgroundColor: tokens.accent),
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('保存',
                            style: TextStyle(fontSize: textSmall)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    final text = controller.text;
    controller.dispose();
    if (!mounted || saved != true) {
      return;
    }
    setState(() => _busy = true);
    await state.editResponseExampleBody(example.id, text);
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  Future<void> _delete(RequestExample example) async {
    final ok = await confirmDanger(context,
        title: '删除示例',
        message: '删除「${example.name}」？会同步到其它设备，发布文档随之更新。');
    if (!ok || !mounted) {
      return;
    }
    setState(() => _busy = true);
    await state.deleteResponseExample(example.id);
    if (mounted) {
      setState(() {
        _busy = false;
        _selectedId = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final examples = _examples;
    final selected = _selected(examples);
    return Dialog(
      backgroundColor: tokens.surface,
      insetPadding: const EdgeInsets.all(spaceXl),
      child: SizedBox(
        width: 860,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceSm),
              child: Row(
                children: [
                  Text('响应示例',
                      style: TextStyle(
                          fontSize: textName,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink)),
                  const SizedBox(width: spaceSm),
                  Text('随请求同步，发布文档会展示',
                      style: TextStyle(
                          fontSize: textCaption, color: tokens.inkFaint)),
                  const Spacer(),
                  if (_busy)
                    Padding(
                      padding: const EdgeInsets.only(right: spaceSm),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: tokens.accent),
                      ),
                    ),
                  PbIconButton(
                    icon: Icons.close,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const HairlineDivider(),
            Expanded(
              child: examples.isEmpty
                  ? Center(
                      child: Text('暂无示例，发送成功后点「存为示例」',
                          style: TextStyle(
                              color: tokens.inkFaint, fontSize: textBody)))
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 280,
                          child: ListView(
                            padding: const EdgeInsets.symmetric(
                                horizontal: spaceSm, vertical: spaceSm),
                            children: [
                              for (final example in examples)
                                _exampleItem(example,
                                    selected?.id == example.id, tokens),
                            ],
                          ),
                        ),
                        const HairlineDivider(vertical: true),
                        Expanded(child: _detail(selected, tokens)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _exampleItem(
      RequestExample example, bool selected, PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () => setState(() {
            _selectedId = example.id;
            _showHeaders = false;
          }),
          borderRadius: BorderRadius.circular(radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: spaceSm, vertical: spaceSm),
            child: Row(
              children: [
                if (selected)
                  Container(
                    width: 3,
                    height: 28,
                    margin: const EdgeInsets.only(right: spaceSm),
                    decoration: BoxDecoration(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(2)),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        example.name.isEmpty ? '(未命名)' : example.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: textBody,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: selected ? tokens.accentText : tokens.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatTime(example.updateAt),
                        style: TextStyle(
                            fontFamily: monoFamily,
                            fontFamilyFallback: cjkMonoFallback,
                            fontSize: textCaption,
                            color: tokens.inkFaint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: spaceSm),
                Text(
                  '${example.status}',
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: textCaption,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(RequestExample? example, PbTokens tokens) {
    if (example == null) {
      return Center(
          child: Text('选择一条示例查看内容',
              style:
                  TextStyle(color: tokens.inkFaint, fontSize: textBody)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceSm),
          child: Row(
            children: [
              _statusBadge(example),
              const SizedBox(width: spaceSm),
              Expanded(
                child: Text(
                  example.name,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(fontSize: textSmall, color: tokens.inkMuted),
                ),
              ),
              PbIconButton(
                icon: Icons.drive_file_rename_outline,
                tooltip: '重命名',
                onPressed: _busy ? null : () => _rename(example),
              ),
              PbIconButton(
                icon: Icons.edit_note,
                tooltip: '编辑 Body',
                onPressed: _busy ? null : () => _editBody(example),
              ),
              PbIconButton(
                icon: Icons.delete_outline,
                tooltip: '删除示例',
                color: tokens.danger,
                onPressed: _busy ? null : () => _delete(example),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: spaceMd),
          child: Row(
            children: [
              for (final entry in [
                (false, 'Body'),
                (true, 'Headers (${example.headers.length})'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: spaceSm),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () =>
                          setState(() => _showHeaders = entry.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: spaceSm + 2, vertical: spaceXs),
                        decoration: BoxDecoration(
                          color: _showHeaders == entry.$1
                              ? tokens.surfaceAlt
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(radiusSm - 2),
                          border: _showHeaders == entry.$1
                              ? Border.all(color: tokens.hairline)
                              : null,
                        ),
                        child: Text(
                          entry.$2,
                          style: TextStyle(
                            fontSize: textCaption,
                            fontWeight: FontWeight.w600,
                            color: _showHeaders == entry.$1
                                ? tokens.ink
                                : tokens.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: spaceSm),
        const HairlineDivider(),
        Expanded(
          child: _showHeaders
              ? _headersPane(example, tokens)
              : _bodyPane(example, tokens),
        ),
      ],
    );
  }

  Widget _bodyPane(RequestExample example, PbTokens tokens) {
    if (example.body.isEmpty) {
      return Center(
          child: Text('示例 Body 为空',
              style:
                  TextStyle(color: tokens.inkFaint, fontSize: textBody)));
    }
    final pretty = _isJson(example.body) ? _pretty(example.body) : null;
    final text = pretty ?? example.body;
    return Scrollbar(
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Padding(
            padding: const EdgeInsets.all(spaceMd),
            child: SelectionArea(
              child: pretty != null
                  ? Text.rich(
                      TextSpan(children: highlightJsonSpans(text, tokens)),
                      style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: textMono,
                        height: monoLineHeight,
                        color: tokens.ink,
                      ),
                    )
                  : Text(
                      text,
                      style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: textMono,
                        height: monoLineHeight,
                        color: tokens.ink,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _headersPane(RequestExample example, PbTokens tokens) {
    if (example.headers.isEmpty) {
      return Center(
          child: Text('没有响应头',
              style:
                  TextStyle(color: tokens.inkFaint, fontSize: textBody)));
    }
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, spaceMd),
        children: [
          for (final (index, header) in example.headers.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: spaceSm),
              decoration: index == 0
                  ? null
                  : BoxDecoration(
                      border:
                          Border(top: BorderSide(color: tokens.hairline))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 220,
                    child: Text(
                      header['key'] ?? '',
                      style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: textSmall,
                        fontWeight: FontWeight.w600,
                        color: tokens.inkMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      header['value'] ?? '',
                      style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: textSmall,
                        color: tokens.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}