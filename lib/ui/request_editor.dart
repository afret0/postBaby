import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_db.dart';
import '../grpc/grpc_runner.dart';
import '../grpc/proto_parser.dart';
import '../http/request_runner.dart';
import '../state/app_state.dart';
import 'grpc_method_dialog.dart';
import 'header_preset_dialog.dart';
import 'history_dialog.dart';
import 'markdown_field.dart';
import 'theme.dart';
import 'variables_editor.dart';
import 'widgets.dart';

class RequestEditor extends StatefulWidget {
  const RequestEditor({super.key, required this.state});

  final AppState state;

  @override
  State<RequestEditor> createState() => _RequestEditorState();
}

class _RequestEditorState extends State<RequestEditor>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final request = state.openRequest;
    if (request == null) {
      return const _EmptyPane();
    }
    final tokens = pbOf(context);
    final isGrpc = request.method == 'GRPC';
    final tabCount = isGrpc ? 3 : 4;
    if (_tabs.length != tabCount) {
      final previous = _tabs;
      _tabs = TabController(
        length: tabCount,
        vsync: this,
        initialIndex: previous.index.clamp(0, tabCount - 1),
      );
      previous.dispose();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _nameRow(request, tokens),
        _urlBar(request, tokens),
        _tabBar(isGrpc),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: isGrpc
                ? [
                    _kvTab(request.headers, 'Metadata', (raw) {
                      state.updateOpenRequest(request.copyWith(headers: raw));
                    }),
                    _grpcMessageTab(request),
                    _descriptionTab(request),
                  ]
                : [
                    _kvTab(request.headers, 'Header', (raw) {
                      state.updateOpenRequest(request.copyWith(headers: raw));
                    }, showPresets: true),
                    _kvTab(request.params, 'Query Param', (raw) {
                      state.updateOpenRequest(request.copyWith(params: raw));
                    }),
                    _bodyTab(request),
                    _descriptionTab(request),
                  ],
          ),
        ),
      ],
    );
  }

  Widget _grpcMessageTab(Request request) {
    final tokens = pbOf(context);
    final config = GrpcCallConfig.fromRequestBody(request.body);
    final hasMethod = config.service.isNotEmpty && config.method.isNotEmpty;
    final messageValid = _jsonValid(config.messageJson);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  hasMethod ? config.label : '尚未选择方法',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: textSmall,
                    color: hasMethod ? tokens.ink : tokens.inkFaint,
                  ),
                ),
              ),
              if (hasMethod && !messageValid)
                Padding(
                  padding: const EdgeInsets.only(right: spaceSm),
                  child: Text('JSON 无效',
                      style:
                          TextStyle(fontSize: textCaption, color: tokens.danger)),
                ),
              TextButton.icon(
                onPressed: () => _pickGrpcMethod(request),
                icon: const Icon(Icons.list_alt, size: 15),
                label: const Text('选择方法',
                    style: TextStyle(fontSize: textMono)),
                style: TextButton.styleFrom(
                    foregroundColor: tokens.accentText),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(spaceMd),
            child: PbMonoArea(
              key: ValueKey('grpc:${request.id}'),
              text: config.messageJson,
              hint: '{\n  "field": "value"\n}',
              onChanged: (text) {
                _updateGrpcMessage(request, config, text);
              },
            ),
          ),
        ),
      ],
    );
  }

  static bool _jsonValid(String raw) {
    if (raw.trim().isEmpty) {
      return true;
    }
    try {
      jsonDecode(raw);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _updateGrpcMessage(
      Request request, GrpcCallConfig config, String text) {
    final json = config.toJson();
    json['rawMessage'] = text;
    if (_jsonValid(text)) {
      json['body'] = text.trim().isEmpty ? {} : jsonDecode(text);
    } else {
      json.remove('body');
    }
    state.updateOpenRequest(
        request.copyWith(bodyMode: 'grpc', body: jsonEncode(json)));
  }

  Future<void> _pickGrpcMethod(Request request) async {
    final selection = await showGrpcMethodDialog(context, state, request);
    if (selection == null) {
      return;
    }
    final previous = GrpcCallConfig.fromRequestBody(request.body);
    final method = selection.method;
    final sameMethod = previous.service == method.service &&
        previous.method == method.name;
    String messageJson = previous.messageJson;
    if (!sameMethod || messageJson.trim().isEmpty || messageJson == '{}') {
      final template =
          methodInputTemplate(selection.schema, method.inputType);
      messageJson = const JsonEncoder.withIndent('  ').convert(template);
    }
    final config = GrpcCallConfig(
      target: request.url.trim().isNotEmpty ? request.url : previous.target,
      service: method.service,
      method: method.name,
      inputType: method.inputType,
      outputType: method.outputType,
      messageJson: messageJson,
      clientStreaming: method.clientStreaming,
      serverStreaming: method.serverStreaming,
      schemaSource: selection.source,
    );
    developer.log(
        'done, gRPC 方法已选择, method: ${method.label}, source: ${selection.source}');
    state.updateOpenRequest(request.copyWith(
      method: 'GRPC',
      bodyMode: 'grpc',
      body: jsonEncode(config.toJson()),
    ));
  }

  Widget _nameRow(Request request, PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceXs),
      child: Row(
        children: [
          Expanded(
            child: PbInlineName(
              key: ValueKey('name:${request.id}'),
              name: request.name,
              onRename: (name) {
                state.updateOpenRequest(request.copyWith(name: name));
              },
            ),
          ),
          if (!state.autoSave)
            Semantics(
              label: '保存',
              button: true,
              child: PbIconButton(
                icon: Icons.save_outlined,
                color: state.requestDirty ? tokens.accentText : null,
                onPressed: state.requestDirty
                    ? () {
                        developer.log(
                            'hit, 手动保存按钮, requestId: ${request.id}');
                        state.saveOpenRequestNow();
                      }
                    : null,
              ),
            ),
          PbIconButton(
            icon: Icons.history_outlined,
            tooltip: '历史版本',
            onPressed: () => showHistory(context, state,
                recordId: request.id, title: '历史 · ${request.name}'),
          ),
          PbIconButton(
            icon: Icons.copy_outlined,
            tooltip: '复制请求',
            onPressed: () => state.duplicateRequest(request.id),
          ),
          PbIconButton(
            icon: Icons.delete_outline,
            tooltip: '删除请求',
            onPressed: () async {
              final ok = await confirmDanger(context,
                  title: '删除请求',
                  message: '删除「${request.name}」？删除会通过同步传播到其它设备。');
              if (ok) {
                await state.deleteRequest(request.id);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _urlBar(Request request, PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, spaceSm),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 42,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: tokens.field,
                border: Border.all(color: tokens.strong),
                borderRadius: BorderRadius.circular(radiusSm + 2),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _methodSegment(request, tokens),
                  Container(width: 1, color: tokens.hairline),
                  Expanded(
                    child: PbUrlField(
                      key: ValueKey('url:${request.id}'),
                      url: request.url,
                      varsOf: state.effectiveVars,
                      onChanged: (url) {
                        state.updateOpenRequest(request.copyWith(url: url));
                      },
                      onSend: state.send,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: spaceSm + 2),
          state.sending
              ? OutlinedButton(
                  onPressed: state.cancelSend,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.danger,
                    side: BorderSide(color: tokens.danger),
                    fixedSize: const Size.fromHeight(42),
                    padding:
                        const EdgeInsets.symmetric(horizontal: spaceLg),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(radiusSm + 2)),
                  ),
                  child: const Text('取消',
                      style: TextStyle(
                          fontSize: textBody, fontWeight: FontWeight.w600)),
                )
              : FilledButton.icon(
                  onPressed: request.url.trim().isEmpty ? null : state.send,
                  icon: const Icon(Icons.send, size: 15),
                  label: const Text('发送',
                      style: TextStyle(
                          fontSize: textBody, fontWeight: FontWeight.w600)),
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    foregroundColor: tokens.onAccent,
                    fixedSize: const Size.fromHeight(42),
                    padding:
                        const EdgeInsets.symmetric(horizontal: spaceLg - 4),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(radiusSm + 2)),
                  ),
                ),
        ],
      ),
    );
  }

  Widget _methodSegment(Request request, PbTokens tokens) {
    final brightness = Theme.of(context).brightness;
    final method = RequestRunner.methods.contains(request.method)
        ? request.method
        : 'GET';
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      color: tokens.surface,
      borderRadius: BorderRadius.circular(radiusSm),
      position: PopupMenuPosition.under,
      tooltip: '请求方法',
      onSelected: (method) {
        state.updateOpenRequest(request.copyWith(method: method));
      },
      itemBuilder: (context) => [
        for (final item in RequestRunner.methods)
          PopupMenuItem(
            value: item,
            child: Text(
              item,
              style: TextStyle(
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                fontSize: textMono,
                fontWeight: FontWeight.w700,
                color: MethodColors.inkOn(item, tokens.surface, brightness),
              ),
            ),
          ),
      ],
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: spaceMd - 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              method,
              style: TextStyle(
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                fontSize: textMono,
                fontWeight: FontWeight.w700,
                color: MethodColors.inkOn(method, tokens.field, brightness),
              ),
            ),
            const SizedBox(width: spaceXs),
            Icon(Icons.keyboard_arrow_down,
                size: 15, color: tokens.inkFaint),
          ],
        ),
      ),
    );
  }

  Widget _tabBar(bool isGrpc) {
    return TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: [
        if (isGrpc) ...[
          const Tab(text: 'Metadata'),
          const Tab(text: 'Message'),
          const Tab(text: 'Description'),
        ] else ...[
          const Tab(text: 'Headers'),
          const Tab(text: 'Params'),
          const Tab(text: 'Body'),
          const Tab(text: 'Description'),
        ],
      ],
    );
  }

  Widget _kvTab(String raw, String kind, ValueChanged<String> onChanged,
      {bool showPresets = false}) {
    final editor = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, spaceMd),
      child: KvEditor(
        key: ValueKey('$kind:${state.requestId}'),
        entries: KvEntry.listFromJson(raw),
        varsOf: state.effectiveVars,
        onChanged: (entries) => onChanged(KvEntry.listToJson(entries)),
        showDescription: true,
      ),
    );
    if (!showPresets) {
      return editor;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [_presetsButton()],
          ),
        ),
        Expanded(child: editor),
      ],
    );
  }

  Widget _presetsButton() {
    final tokens = pbOf(context);
    final presets = state.headerPresets;
    return PopupMenuButton<int>(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(radiusSm),
      position: PopupMenuPosition.under,
      onSelected: (index) async {
        if (index < 0) {
          await showHeaderPresetDialog(context, state);
          return;
        }
        state.applyHeaderPreset(presets[index]);
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: -1,
          child: Text('Manage Presets',
              style: TextStyle(fontSize: textSmall, color: tokens.ink)),
        ),
        if (presets.isNotEmpty) const PopupMenuDivider(),
        for (var i = 0; i < presets.length; i++)
          PopupMenuItem(
            value: i,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                presets[i].menuLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: monoFamily,
                  fontFamilyFallback: cjkMonoFallback,
                  fontSize: textMono,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: spaceSm + 2, vertical: spaceXs + 1),
        decoration: BoxDecoration(
          color: tokens.surfaceAlt,
          borderRadius: BorderRadius.circular(radiusSm),
          border: Border.all(color: tokens.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Presets',
                style:
                    TextStyle(fontSize: textCaption, color: tokens.inkMuted)),
            const SizedBox(width: spaceXs),
            Icon(Icons.keyboard_arrow_down, size: 15, color: tokens.inkFaint),
          ],
        ),
      ),
    );
  }

  Widget _bodyTab(Request request) {
    final tokens = pbOf(context);
    const modes = ['none', 'json', 'raw', 'urlencoded', 'formdata'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: Row(
            children: [
              for (final mode in modes)
                Padding(
                  padding: const EdgeInsets.only(right: spaceSm),
                  child: ChoiceChip(
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    label: Text(mode,
                        style: const TextStyle(fontSize: textCaption)),
                    selected: request.bodyMode == mode,
                    showCheckmark: false,
                    selectedColor: tokens.accentSoft,
                    labelStyle: TextStyle(
                      color: request.bodyMode == mode
                          ? tokens.accentText
                          : tokens.inkMuted,
                    ),
                    side: BorderSide(color: tokens.hairline),
                    backgroundColor: tokens.surface,
                    onSelected: (_) {
                      state.updateOpenRequest(request.copyWith(bodyMode: mode));
                    },
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: request.bodyMode == 'none'
              ? Center(
                  child: Text('该请求没有 Body',
                      style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
                )
              : request.bodyMode == 'urlencoded' ||
                      request.bodyMode == 'formdata'
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(spaceMd),
                      child: KvEditor(
                        key: ValueKey('bodykv:${request.id}'),
                        entries: KvEntry.listFromJson(request.body),
                        varsOf: state.effectiveVars,
                        onChanged: (entries) {
                          state.updateOpenRequest(
                              request.copyWith(body: KvEntry.listToJson(entries)));
                        },
                        showDescription: true,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(spaceMd),
                      child: PbMonoArea(
                        key: ValueKey('body:${request.id}'),
                        text: request.body,
                        hint: request.bodyMode == 'json'
                            ? '{\n  "key": "value"\n}'
                            : 'Raw body',
                        onChanged: (body) {
                          state.updateOpenRequest(request.copyWith(body: body));
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _descriptionTab(Request request) {
    return Padding(
      padding: const EdgeInsets.all(spaceMd),
      child: PbMarkdownField(
        key: ValueKey('desc:${request.id}'),
        text: request.description,
        hint: '接口说明（支持 Markdown，点击编辑；导出时随 Postman 集合格式携带）',
        onChanged: (description) {
          state.updateOpenRequest(request.copyWith(description: description));
        },
      ),
    );
  }
}

class PbUrlField extends StatefulWidget {
  const PbUrlField({
    super.key,
    required this.url,
    required this.varsOf,
    required this.onChanged,
    required this.onSend,
  });

  final String url;
  final Map<String, String> Function() varsOf;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;

  @override
  State<PbUrlField> createState() => _PbUrlFieldState();
}

class _PbUrlFieldState extends State<PbUrlField> {
  late PbVarEditingController _controller;
  late FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _controller = PbVarEditingController(text: widget.url);
    _focus = FocusNode();
  }

  @override
  void didUpdateWidget(covariant PbUrlField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.url;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): widget.onSend,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true):
            widget.onSend,
      },
      child: Center(
        child: PbVarHover(
          controller: _controller,
          varsOf: widget.varsOf,
          child: TextField(
            controller: _controller,
            focusNode: _focus,
            onChanged: widget.onChanged,
            onSubmitted: (_) => widget.onSend(),
            textAlignVertical: TextAlignVertical.center,
            style: TextStyle(
              fontFamily: monoFamily,
              fontFamilyFallback: cjkMonoFallback,
              fontSize: textBody,
              color: tokens.ink,
              height: 1.4,
            ),
            decoration: InputDecoration(
              isDense: true,
              isCollapsed: true,
              hintText: 'https://api.example.com/{{path}}',
              hintStyle: TextStyle(
                color: tokens.inkFaint,
                fontSize: textBody,
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                height: 1.4,
              ),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: spaceMd - 2, vertical: spaceSm),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
      ),
    );
  }
}

class PbInlineName extends StatefulWidget {
  const PbInlineName({super.key, required this.name, required this.onRename});

  final String name;
  final ValueChanged<String> onRename;

  @override
  State<PbInlineName> createState() => _InlineNameState();
}

class _InlineNameState extends State<PbInlineName> {
  bool _editing = false;
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    final text = _controller.text.trim();
    setState(() => _editing = false);
    if (text.isNotEmpty && text != widget.name) {
      widget.onRename(text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    if (_editing) {
      return TextField(
        controller: _controller,
        autofocus: true,
        onSubmitted: (_) => _commit(),
        onTapOutside: (_) => _commit(),
        style: TextStyle(
            fontSize: textName, fontWeight: FontWeight.w600, color: tokens.ink),
        decoration: const InputDecoration(isDense: true),
      );
    }
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      onTap: () {
        _controller.text = widget.name;
        setState(() => _editing = true);
      },
      borderRadius: BorderRadius.circular(radiusSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: spaceSm, vertical: spaceXs),
        child: Text(
          widget.name,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: textName, fontWeight: FontWeight.w600, color: tokens.ink),
        ),
      ),
    );
  }
}

class PbMonoArea extends StatefulWidget {
  const PbMonoArea({
    super.key,
    required this.text,
    required this.hint,
    required this.onChanged,
    this.mono = true,
    this.autofocus = false,
    this.onBlur,
  });

  final String text;
  final String hint;
  final ValueChanged<String> onChanged;
  final bool mono;
  final bool autofocus;
  final VoidCallback? onBlur;

  @override
  State<PbMonoArea> createState() => _MonoAreaState();
}

class _MonoAreaState extends State<PbMonoArea> {
  late TextEditingController _controller;
  late FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.text);
    _focus = FocusNode();
    _focus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!_focus.hasFocus) {
      widget.onBlur?.call();
    }
  }

  @override
  void didUpdateWidget(covariant PbMonoArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return TextField(
      controller: _controller,
      focusNode: _focus,
      autofocus: widget.autofocus,
      onChanged: widget.onChanged,
      maxLines: null,
      expands: true,
      textAlignVertical: TextAlignVertical.top,
      style: TextStyle(
        fontFamily: widget.mono ? monoFamily : miSansFamily,
        fontFamilyFallback:
            widget.mono ? cjkMonoFallback : cjkSansFallback,
        fontSize: textMono,
        height: monoLineHeight,
        color: tokens.ink,
      ),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: TextStyle(color: tokens.inkFaint, fontSize: textMono),
        filled: true,
        fillColor: tokens.field,
        contentPadding: const EdgeInsets.all(spaceMd),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: tokens.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: tokens.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: tokens.strong),
        ),
      ),
    );
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane();

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.send_outlined, size: 40, color: tokens.inkFaint),
          const SizedBox(height: spaceMd),
          Text(
            '选择或新建一个请求',
            style: TextStyle(color: tokens.inkFaint, fontSize: 13),
          ),
        ],
      ),
    );
  }
}