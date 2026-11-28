import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../grpc/grpc_runner.dart';
import '../http/request_runner.dart';
import '../state/app_state.dart';
import 'examples_dialog.dart';
import 'json_highlight.dart';
import 'theme.dart';
import 'widgets.dart';

class ResponseViewer extends StatefulWidget {
  const ResponseViewer({super.key, required this.state});

  final AppState state;

  @override
  State<ResponseViewer> createState() => _ResponseViewerState();
}

class _ResponseViewerState extends State<ResponseViewer>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  bool _pretty = true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  AppState get state => widget.state;

  Future<void> _saveExample() async {
    final request = state.openRequest;
    if (request == null) {
      return;
    }
    final name = await promptText(context,
        title: '存为示例', initial: request.name, confirmLabel: '保存');
    if (!mounted || name == null) {
      return;
    }
    await state.saveResponseExample(name.isEmpty ? request.name : name);
  }

  Widget _examplesLink(PbTokens tokens) {
    final count = state.openRequestExamples().length;
    if (count == 0) {
      return const SizedBox.shrink();
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => showExamples(context, state),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: spaceSm, vertical: spaceXs),
          child: Text(
            '示例 ($count)',
            style: TextStyle(
              fontSize: textCaption,
              fontWeight: FontWeight.w600,
              color: readableOn(tokens.accent, tokens.surface),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    if (state.sending) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: tokens.accent),
            ),
            const SizedBox(height: spaceMd),
            Text('请求发送中…',
                style: TextStyle(color: tokens.inkMuted, fontSize: textBody)),
          ],
        ),
      );
    }
    if (state.openRequest?.method == 'GRPC') {
      final grpc = state.lastGrpcResult;
      if (grpc == null) {
        return _emptyPane(tokens);
      }
      return _grpcPane(grpc, tokens);
    }
    final result = state.lastResult;
    if (result == null) {
      return _emptyPane(tokens);
    }
    if (!result.ok) {
      return _errorPane(result.error ?? 'unknown error', result.elapsedMs);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _metaRow(result, tokens),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  const Tab(text: 'Body'),
                  Tab(text: 'Headers (${result.headers.length})'),
                  const Tab(text: '实际请求'),
                ],
              ),
            ),
            if (result.prettyBody != null)
              Padding(
                padding: const EdgeInsets.only(
                    right: spaceMd, bottom: spaceSm + 1),
                child: _prettyToggle(tokens),
              ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _bodyPane(result),
              _kvListPane(result.headers, emptyText: '没有响应头'),
              _preparedPane(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _emptyPane(PbTokens tokens) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '发送请求后在这里查看响应',
            style: TextStyle(color: tokens.inkFaint, fontSize: textBody),
          ),
          if (state.openRequestExamples().isNotEmpty) ...[
            const SizedBox(height: spaceSm),
            _examplesLink(tokens),
          ],
        ],
      ),
    );
  }

  Widget _prettyToggle(PbTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.surfaceAlt,
        borderRadius: BorderRadius.circular(radiusSm),
        border: Border.all(color: tokens.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in const [(true, 'Pretty'), (false, 'Raw')])
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(() => _pretty = entry.$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: spaceSm + 2, vertical: spaceXs),
                  decoration: BoxDecoration(
                    color: _pretty == entry.$1
                        ? tokens.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(radiusSm - 2),
                    border: _pretty == entry.$1
                        ? Border.all(color: tokens.hairline)
                        : null,
                  ),
                  child: Text(
                    entry.$2,
                    style: TextStyle(
                      fontSize: textCaption,
                      fontWeight: FontWeight.w600,
                      color: _pretty == entry.$1
                          ? tokens.ink
                          : tokens.inkMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _metaRow(HttpResult result, PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceSm),
      child: Row(
        children: [
          StatusChip(status: result.status, statusText: result.statusText),
          const SizedBox(width: spaceSm),
          MetaChip('${result.elapsedMs} ms'),
          const SizedBox(width: spaceSm - 2),
          MetaChip(_sizeLabel(result.sizeBytes)),
          if (result.redirects > 0) ...[
            const SizedBox(width: spaceSm - 2),
            MetaChip('${result.redirects} 次重定向'),
          ],
          const Spacer(),
          _examplesLink(tokens),
          PbIconButton(
            icon: Icons.save_outlined,
            tooltip: '存为示例',
            onPressed: _saveExample,
          ),
          PbIconButton(
            icon: Icons.copy_outlined,
            tooltip: '复制响应体',
            onPressed: () async {
              await Clipboard.setData(
                  ClipboardData(text: result.bodyText));
              if (mounted) {
                state.showToast('响应体已复制');
              }
            },
          ),
        ],
      ),
    );
  }

  static String _sizeLabel(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }

  Widget _errorPane(String error, int elapsedMs) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.all(spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: tokens.danger, size: 18),
              const SizedBox(width: spaceSm),
              Text('请求失败',
                  style: TextStyle(
                      fontSize: textBody,
                      fontWeight: FontWeight.w600,
                      color: tokens.danger)),
              const Spacer(),
              _examplesLink(tokens),
              MetaChip('$elapsedMs ms'),
            ],
          ),
          const SizedBox(height: spaceSm),
          Expanded(
            child: SingleChildScrollView(
              child: SelectableText(
                error,
                style: TextStyle(
                  fontFamily: monoFamily,
                  fontFamilyFallback: cjkMonoFallback,
                  fontSize: textMono,
                  height: monoLineHeight,
                  color: tokens.danger,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bodyPane(HttpResult result) {
    final pretty = result.prettyBody;
    final usePretty = _pretty && pretty != null;
    final text = usePretty ? pretty : result.bodyText;
    if (text.isEmpty) {
      return Center(
        child: Text('响应体为空',
            style: TextStyle(color: pbOf(context).inkFaint, fontSize: textBody)),
      );
    }
    return _codePane(text, highlight: usePretty);
  }

  Widget _codePane(String text,
      {bool highlight = false, Widget? header}) {
    final tokens = pbOf(context);
    final lines = text.split('\n');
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
                  if (header != null)
                    Padding(
                      padding: const EdgeInsets.only(
                          left: spaceLg, bottom: spaceSm),
                      child: header,
                    ),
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
                                Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontFamily: monoFamily,
                                    fontFamilyFallback: cjkMonoFallback,
                                    fontSize: textMono,
                                    height: monoLineHeight,
                                    color: tokens.inkFaint
                                        .withValues(alpha: 0.6),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: spaceMd),
                      highlight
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

  Widget _grpcPane(GrpcResult grpc, PbTokens tokens) {
    final ok = grpc.ok;
    final chipColor = ok
        ? MethodColors.inkOn(
            'GET', tokens.surface, Theme.of(context).brightness)
        : tokens.danger;
    final bodyText = grpc.error ?? grpc.messagesText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceSm),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: spaceSm + 1, vertical: spaceXs),
                decoration: BoxDecoration(
                  color: chipColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(radiusSm - 1),
                ),
                child: Text(
                  ok
                      ? 'OK'
                      : (grpc.codeName.isNotEmpty
                          ? '${grpc.code} ${grpc.codeName}'
                          : 'ERROR'),
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: textCaption,
                    fontWeight: FontWeight.w700,
                    color: chipColor,
                  ),
                ),
              ),
              const SizedBox(width: spaceSm),
              MetaChip('${grpc.elapsedMs} ms'),
              const SizedBox(width: spaceSm - 2),
              MetaChip('${grpc.messages.length} 条消息'),
              const Spacer(),
              _examplesLink(tokens),
              if (ok)
                PbIconButton(
                  icon: Icons.save_outlined,
                  tooltip: '存为示例',
                  onPressed: _saveExample,
                ),
              PbIconButton(
                icon: Icons.copy_outlined,
                tooltip: '复制响应',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: bodyText));
                  if (mounted) {
                    state.showToast('响应已复制');
                  }
                },
              ),
            ],
          ),
        ),
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            const Tab(text: 'Messages'),
            Tab(text: 'Headers (${grpc.headers.length})'),
            Tab(text: 'Trailers (${grpc.trailers.length})'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _grpcMessagesPane(grpc),
              _kvListPane(grpc.headers, emptyText: '没有响应头'),
              _kvListPane(grpc.trailers, emptyText: '没有 Trailers'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _grpcMessagesPane(GrpcResult grpc) {
    final tokens = pbOf(context);
    final text = grpc.messagesText;
    final details = grpc.error ?? grpc.details;
    if (text.isEmpty && details.isEmpty) {
      return Center(
        child: Text('响应为空',
            style: TextStyle(color: tokens.inkFaint, fontSize: textBody)),
      );
    }
    return _codePane(
      text.isEmpty ? details : text,
      highlight: text.isNotEmpty,
      header: details.isNotEmpty && text.isNotEmpty
          ? Text(
              details,
              style: TextStyle(
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                fontSize: textMono,
                height: monoLineHeight,
                color: tokens.danger,
              ),
            )
          : null,
    );
  }

  Widget _kvListPane(List<MapEntry<String, String>> headers,
      {required String emptyText}) {
    final tokens = pbOf(context);
    if (headers.isEmpty) {
      return Center(
        child: Text(emptyText,
            style: TextStyle(color: tokens.inkFaint, fontSize: textBody)),
      );
    }
    return SelectionArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, spaceMd),
        children: [
          for (final (index, header) in headers.indexed)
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
                      header.key,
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
                      header.value,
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

  Widget _preparedPane() {
    final tokens = pbOf(context);
    final prepared = state.lastPrepared;
    if (prepared == null) {
      return Center(
        child: Text('无请求快照',
            style: TextStyle(color: tokens.inkFaint, fontSize: textBody)),
      );
    }
    final lines = StringBuffer()
      ..writeln('${prepared.method} ${prepared.url}');
    for (final header in prepared.headers) {
      lines.writeln('${header.key}: ${header.value}');
    }
    if (prepared.body.isNotEmpty && prepared.bodyMode != 'none') {
      lines
        ..writeln()
        ..writeln(prepared.body);
    }
    return _codePane(lines.toString());
  }
}