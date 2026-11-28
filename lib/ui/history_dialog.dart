import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showHistory(BuildContext context, AppState state,
    {String? recordId, String? title}) {
  return showDialog<void>(
    context: context,
    builder: (context) =>
        _HistoryDialog(state: state, recordId: recordId, title: title),
  );
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog({required this.state, this.recordId, this.title});

  final AppState state;
  final String? recordId;
  final String? title;

  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  List<HistoryEntry>? _entries;
  HistoryEntry? _selected;
  bool _hasMore = false;
  bool _busy = false;

  AppState get state => widget.state;
  AppDb get db => state.db;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int? before}) async {
    final page = await db.historyPage(
        recordId: widget.recordId, before: before);
    if (!mounted) {
      return;
    }
    setState(() {
      _entries = [...?_entries, ...page];
      _hasMore = page.length == AppDb.historyPageSize;
      _selected ??= page.isEmpty ? null : page.first;
    });
  }

  Future<void> _reload() async {
    setState(() {
      _entries = null;
      _selected = null;
      _hasMore = false;
    });
    await _load();
  }

  Future<void> _restore(HistoryEntry entry) async {
    final isDelete = entry.op == AppDb.historyOpDelete;
    final ok = await confirmDanger(context,
        title: isDelete ? '恢复记录' : '回滚到此版本',
        message: isDelete
            ? '恢复「${entry.name}」？恢复会作为新编辑同步到其它设备。'
            : '把「${entry.name}」回滚到 ${_formatTime(entry.createAt)} 的版本？当前内容会先存入历史，回滚会同步到其它设备。',
        confirmLabel: isDelete ? '恢复' : '回滚');
    if (!ok || !mounted) {
      return;
    }
    setState(() => _busy = true);
    await state.restoreHistoryEntry(entry);
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    await _reload();
    developer.log(
        'done, 历史对话框回滚完成, recordId: ${entry.recordId}, op: ${entry.op}');
  }

  static String _kindLabel(String kind) {
    switch (kind) {
      case AppDb.kindWorkspace:
        return '空间';
      case AppDb.kindCollection:
        return '集合';
      case AppDb.kindRequest:
        return '请求';
      case AppDb.kindEnvironment:
        return '环境';
      case AppDb.kindGlobals:
        return '全局';
    }
    return kind;
  }

  static String _opLabel(String op) {
    switch (op) {
      case AppDb.historyOpCreate:
        return '新建';
      case AppDb.historyOpDelete:
        return '删除';
    }
    return '修改';
  }

  static String _formatTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  static String _pretty(String raw) {
    try {
      return const JsonEncoder.withIndent('  ')
          .convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final entries = _entries;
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
                  Text(widget.title ?? '历史版本',
                      style: TextStyle(
                          fontSize: textName,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink)),
                  const SizedBox(width: spaceSm),
                  Text('仅本机保存，不参与同步',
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
              child: entries == null
                  ? const Center(child: CircularProgressIndicator())
                  : entries.isEmpty
                      ? Center(
                          child: Text('暂无历史记录',
                              style: TextStyle(
                                  color: tokens.inkFaint,
                                  fontSize: textBody)))
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 280,
                              child: ListView(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: spaceSm, vertical: spaceSm),
                                children: [
                                  for (final entry in entries)
                                    _entryItem(entry, tokens),
                                  if (_hasMore)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: spaceSm),
                                      child: OutlinedButton(
                                        onPressed: () => _load(
                                            before: entries.last.createAt),
                                        child: const Text('加载更多',
                                            style: TextStyle(
                                                fontSize: textSmall)),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const HairlineDivider(vertical: true),
                            Expanded(child: _detail(tokens)),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entryItem(HistoryEntry entry, PbTokens tokens) {
    final selected = _selected?.id == entry.id;
    final isDelete = entry.op == AppDb.historyOpDelete;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () => setState(() => _selected = entry),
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
                        entry.name.isEmpty ? '(未命名)' : entry.name,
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
                        '${_formatTime(entry.createAt)}'
                        '${widget.recordId == null ? ' · ${_kindLabel(entry.kind)}' : ''}',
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
                  _opLabel(entry.op),
                  style: TextStyle(
                    fontSize: textCaption,
                    fontWeight: FontWeight.w600,
                    color: isDelete ? tokens.danger : tokens.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(PbTokens tokens) {
    final entry = _selected;
    if (entry == null) {
      return Center(
          child: Text('选择一条历史查看内容',
              style:
                  TextStyle(color: tokens.inkFaint, fontSize: textBody)));
    }
    final isDelete = entry.op == AppDb.historyOpDelete;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, spaceSm),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_kindLabel(entry.kind)} · ${_opLabel(entry.op)} · '
                  '${_formatTime(entry.createAt)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: textSmall, color: tokens.inkMuted),
                ),
              ),
              const SizedBox(width: spaceSm),
              FilledButton(
                onPressed: _busy ? null : () => _restore(entry),
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  fixedSize: const Size.fromHeight(32),
                ),
                child: Text(isDelete ? '恢复' : '回滚到此版本',
                    style: const TextStyle(fontSize: textSmall)),
              ),
            ],
          ),
        ),
        const HairlineDivider(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(spaceMd),
            child: SelectableText(
              _pretty(entry.json),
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
      ],
    );
  }
}