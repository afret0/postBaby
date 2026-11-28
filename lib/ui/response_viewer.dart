import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../grpc/grpc_runner.dart';
import '../http/request_runner.dart';
import '../state/app_state.dart';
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
                style: TextStyle(color: tokens.inkMuted, fontSize: 13)),
          ],
        ),
      );
    }
    if (state.openRequest?.method == 'GRPC') {
      final grpc = state.lastGrpcResult;
      if (grpc == null) {
        return Center(
          child: Text(
            '发送请求后在这里查看响应',
            style: TextStyle(color: tokens.inkFaint, fontSize: 13),
          ),
        );
      }
      return _grpcPane(grpc, tokens);
    }
    final result = state.lastResult;
    if (result == null) {
      return Center(
        child: Text(
          '发送请求后在这里查看响应',
          style: TextStyle(color: tokens.inkFaint, fontSize: 13),
        ),
      );
    }
    if (!result.ok) {
      return _errorPane(result.error ?? 'unknown error', result.elapsedMs);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _metaRow(result, tokens),
        const HairlineDivider(),
        Container(
          color: tokens.surface,
          child: Row(
            children: [
              Expanded(
                child: TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: tokens.accentText,
                  unselectedLabelColor: tokens.inkMuted,
                  indicatorColor: tokens.accent,
                  indicatorSize: TabBarIndicatorSize.label,
                  dividerColor: tokens.hairline,
                  labelStyle: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w600),
                  tabs: [
                    const Tab(text: 'Body'),
                    Tab(text: 'Headers (${result.headers.length})'),
                    const Tab(text: '实际请求'),
                  ],
                ),
              ),
              if (result.prettyBody != null)
                Padding(
                  padding: const EdgeInsets.only(right: spaceSm),
                  child: ChoiceChip(
                    label:
                        const Text('Pretty', style: TextStyle(fontSize: 11)),
                    selected: _pretty,
                    showCheckmark: false,
                    selectedColor: tokens.accentSoft,
                    labelStyle: TextStyle(
                        color: _pretty
                            ? tokens.accentText
                            : tokens.inkMuted),
                    side: BorderSide(color: tokens.hairline),
                    backgroundColor: tokens.surface,
                    onSelected: (_) => setState(() => _pretty = true),
                  ),
                ),
            ],
          ),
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

  Widget _metaRow(HttpResult result, PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Row(
        children: [
          StatusChip(status: result.status, statusText: result.statusText),
          const SizedBox(width: spaceMd),
          _metaStat('${result.elapsedMs} ms', tokens),
          const SizedBox(width: spaceMd),
          _metaStat(_sizeLabel(result.sizeBytes), tokens),
          if (result.redirects > 0) ...[
            const SizedBox(width: spaceMd),
            _metaStat('${result.redirects} 次重定向', tokens),
          ],
          const Spacer(),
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

  Widget _metaStat(String text, PbTokens tokens) => Text(
        text,
        style: TextStyle(
          fontFamily: monoFamily,
          fontFamilyFallback: cjkMonoFallback,
          fontSize: 12,
          color: tokens.inkMuted,
        ),
      );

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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(spaceLg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: tokens.danger, size: 32),
            const SizedBox(height: spaceMd),
            SelectableText(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                fontSize: 13,
                color: tokens.danger,
              ),
            ),
            const SizedBox(height: spaceSm),
            Text('$elapsedMs ms',
                style: TextStyle(color: tokens.inkFaint, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _bodyPane(HttpResult result) {
    final tokens = pbOf(context);
    final pretty = result.prettyBody;
    final text = _pretty && pretty != null ? pretty : result.bodyText;
    if (text.isEmpty) {
      return Center(
        child: Text('响应体为空',
            style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
      );
    }
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(spaceMd),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            text,
            style: TextStyle(
              fontFamily: monoFamily,
              fontFamilyFallback: cjkMonoFallback,
              fontSize: 12.5,
              height: 1.55,
              color: tokens.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _grpcPane(GrpcResult grpc, PbTokens tokens) {
    final ok = grpc.ok;
    final chipColor = ok ? const Color(0xFF16A34A) : tokens.danger;
    final bodyText = grpc.error ?? grpc.messagesText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: spaceMd, vertical: spaceSm),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: spaceSm, vertical: 3),
                decoration: BoxDecoration(
                  color: chipColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(radiusSm),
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
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: chipColor,
                  ),
                ),
              ),
              const SizedBox(width: spaceMd),
              _metaStat('${grpc.elapsedMs} ms', tokens),
              const SizedBox(width: spaceMd),
              _metaStat('${grpc.messages.length} 条消息', tokens),
              const Spacer(),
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
        const HairlineDivider(),
        Container(
          color: tokens.surface,
          child: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: tokens.accentText,
            unselectedLabelColor: tokens.inkMuted,
            indicatorColor: tokens.accent,
            indicatorSize: TabBarIndicatorSize.label,
            dividerColor: tokens.hairline,
            labelStyle: const TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w600),
            tabs: [
              const Tab(text: 'Messages'),
              Tab(text: 'Headers (${grpc.headers.length})'),
              Tab(text: 'Trailers (${grpc.trailers.length})'),
            ],
          ),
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
            style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
      );
    }
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(spaceMd),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (details.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: spaceSm),
                  child: Text(
                    details,
                    style: TextStyle(
                      fontFamily: monoFamily,
                      fontFamilyFallback: cjkMonoFallback,
                      fontSize: 12.5,
                      height: 1.55,
                      color: tokens.danger,
                    ),
                  ),
                ),
              if (text.isNotEmpty)
                Text(
                  text,
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: 12.5,
                    height: 1.55,
                    color: tokens.ink,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kvListPane(List<MapEntry<String, String>> headers,
      {required String emptyText}) {
    final tokens = pbOf(context);
    if (headers.isEmpty) {
      return Center(
        child: Text(emptyText,
            style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
      );
    }
    return SelectionArea(
      child: ListView.separated(
        padding: const EdgeInsets.all(spaceMd),
        itemCount: headers.length,
        separatorBuilder: (_, _) => const SizedBox(height: spaceSm),
        itemBuilder: (context, index) {
          final header = headers[index];
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 220,
                child: Text(
                  header.key,
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: 12,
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
                    fontSize: 12,
                    color: tokens.ink,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _preparedPane() {
    final tokens = pbOf(context);
    final prepared = state.lastPrepared;
    if (prepared == null) {
      return Center(
        child: Text('无请求快照',
            style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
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
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(spaceMd),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            lines.toString(),
            style: TextStyle(
              fontFamily: monoFamily,
              fontFamilyFallback: cjkMonoFallback,
              fontSize: 12.5,
              height: 1.55,
              color: tokens.ink,
            ),
          ),
        ),
      ),
    );
  }
}