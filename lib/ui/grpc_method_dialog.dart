import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../grpc/proto_parser.dart';
import '../grpc/proto_schema.dart';
import '../grpc/proto_set.dart';
import '../grpc/reflection_client.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

class GrpcMethodSelection {
  GrpcMethodSelection({
    required this.method,
    required this.schema,
    required this.source,
  });

  final ProtoMethod method;
  final ProtoSchema schema;
  final String source;
}

Future<GrpcMethodSelection?> showGrpcMethodDialog(
    BuildContext context, AppState state, Request request) {
  return showDialog<GrpcMethodSelection>(
    context: context,
    builder: (context) => _GrpcMethodDialog(state: state, request: request),
  );
}

class _GrpcMethodDialog extends StatefulWidget {
  const _GrpcMethodDialog({required this.state, required this.request});

  final AppState state;
  final Request request;

  @override
  State<_GrpcMethodDialog> createState() => _GrpcMethodDialogState();
}

class _GrpcMethodDialogState extends State<_GrpcMethodDialog> {
  final _target = TextEditingController();
  List<ProtoFileEntry> _files = [];
  ProtoSchema? _protoSchema;
  String? _protoError;
  ProtoSchema? _reflectedSchema;
  List<ProtoMethod> _cachedReflected = [];
  String _cachedTarget = '';
  bool _reflecting = false;
  String? _reflectError;

  AppState get state => widget.state;
  String get workspaceId => state.workspaceId ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final files = await ProtoSetStore.files(state.db, workspaceId);
    final lastTarget = await ProtoSetStore.lastTarget(state.db, workspaceId);
    ProtoSchema? schema;
    String? error;
    if (files.isNotEmpty) {
      try {
        schema = parseProtoFiles(files);
      } catch (e) {
        error = '$e'.replaceFirst('FormatException: ', '');
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _files = files;
      _protoSchema = schema;
      _protoError = error;
      _target.text = widget.request.url.trim().isNotEmpty
          ? widget.request.url
          : lastTarget;
    });
    await _loadCachedReflection(_target.text);
  }

  Future<void> _loadCachedReflection(String target) async {
    if (target.trim().isEmpty) {
      return;
    }
    final cached =
        await ProtoSetStore.reflectedMethods(state.db, target.trim());
    if (!mounted || cached.isEmpty) {
      return;
    }
    setState(() {
      _cachedReflected = cached;
      _cachedTarget = target.trim();
    });
  }

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _importProtoFiles() async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: '导入 .proto 文件',
      allowMultiple: true,
      withData: true,
      type: FileType.any,
    );
    if (picked == null || picked.files.isEmpty) {
      developer.log('skip, 用户取消 proto 导入');
      return;
    }
    final next = [..._files];
    for (final file in picked.files) {
      final content = file.bytes != null
          ? String.fromCharCodes(file.bytes!)
          : (!kIsWeb && file.path != null
              ? await File(file.path!).readAsString()
              : null);
      if (content == null) {
        continue;
      }
      final name = file.name;
      next.removeWhere((entry) => entry.name == name);
      next.add(ProtoFileEntry(name, content));
    }
    await _saveFiles(next);
  }

  Future<void> _removeFile(ProtoFileEntry entry) async {
    final next = [..._files]..removeWhere((e) => e.name == entry.name);
    await _saveFiles(next);
  }

  Future<void> _saveFiles(List<ProtoFileEntry> next) async {
    await ProtoSetStore.saveFiles(state.db, workspaceId, next);
    ProtoSchema? schema;
    String? error;
    if (next.isNotEmpty) {
      try {
        schema = parseProtoFiles(next);
      } catch (e) {
        error = '$e'.replaceFirst('FormatException: ', '');
        developer.log('fail, proto 解析失败, err: $e');
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _files = next;
      _protoSchema = schema;
      _protoError = error;
    });
  }

  Future<void> _reflect() async {
    final target = _target.text.trim();
    if (target.isEmpty || _reflecting) {
      return;
    }
    setState(() {
      _reflecting = true;
      _reflectError = null;
    });
    try {
      final schema = await reflectSchema(target);
      await ProtoSetStore.saveReflectedMethods(
          state.db, target, schema.allMethods);
      await ProtoSetStore.saveLastTarget(state.db, workspaceId, target);
      if (!mounted) {
        return;
      }
      setState(() {
        _reflectedSchema = schema;
        _cachedReflected = schema.allMethods;
        _cachedTarget = target;
        _reflecting = false;
      });
      if (schema.allMethods.isEmpty) {
        state.showToast('反射成功，但服务端没有暴露任何服务');
      }
    } catch (e) {
      developer.log('fail, 反射对话框获取失败, target: $target, err: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _reflecting = false;
        _reflectError = '$e';
      });
    }
  }

  void _pick(ProtoMethod method, ProtoSchema schema, String source) {
    Navigator.of(context).pop(GrpcMethodSelection(
      method: method,
      schema: schema,
      source: source,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final protoMethods = _protoSchema?.allMethods ?? [];
    final reflected = _reflectedSchema?.allMethods ?? _cachedReflected;
    return AlertDialog(
      backgroundColor: tokens.surface,
      title: Text('选择 gRPC 方法',
          style: TextStyle(fontSize: 15, color: tokens.ink)),
      content: SizedBox(
        width: 560,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _target,
                    style: TextStyle(
                        fontFamily: monoFamily,
                        fontFamilyFallback: cjkMonoFallback,
                        fontSize: 12.5,
                        color: tokens.ink),
                    decoration: InputDecoration(
                      hintText: 'host:port（grpcs:// 前缀启用 TLS）',
                      hintStyle: TextStyle(
                          fontSize: 12, color: tokens.inkFaint),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusSm),
                        borderSide: BorderSide(color: tokens.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusSm),
                        borderSide: BorderSide(color: tokens.hairline),
                      ),
                    ),
                    onSubmitted: (_) => _reflect(),
                  ),
                ),
                const SizedBox(width: spaceSm),
                FilledButton.tonal(
                  onPressed: _reflecting ? null : _reflect,
                  child: _reflecting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child:
                              CircularProgressIndicator(strokeWidth: 2))
                      : const Text('反射获取',
                          style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
            if (_reflectError != null)
              Padding(
                padding: const EdgeInsets.only(top: spaceXs),
                child: Text(_reflectError!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 11.5, color: tokens.danger)),
              ),
            const SizedBox(height: spaceSm),
            Expanded(
              child: ListView(
                children: [
                  if (reflected.isNotEmpty) ...[
                    SectionLabel('反射结果 · $_cachedTarget'),
                    for (final method in reflected)
                      _methodTile(
                        method,
                        tokens,
                        onTap: _reflectedSchema != null
                            ? () => _pick(
                                method, _reflectedSchema!, 'reflection')
                            : () {
                                state.showToast('缓存只含方法清单，请先重新反射一次');
                              },
                      ),
                    const SizedBox(height: spaceSm),
                  ],
                  SectionLabel('工作区 proto 文件'),
                  Wrap(
                    spacing: spaceXs,
                    runSpacing: spaceXs,
                    children: [
                      for (final file in _files)
                        InputChip(
                          label: Text(file.name,
                              style: const TextStyle(fontSize: 11.5)),
                          onDeleted: () => _removeFile(file),
                          deleteIcon: const MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Icon(Icons.close, size: 13),
                          ),
                          side: BorderSide(color: tokens.hairline),
                          backgroundColor: tokens.surfaceAlt,
                        ),
                      ActionChip(
                        mouseCursor: WidgetStateMouseCursor.clickable,
                        avatar: const Icon(Icons.upload_file, size: 14),
                        label: const Text('导入 .proto',
                            style: TextStyle(fontSize: 11.5)),
                        side: BorderSide(color: tokens.hairline),
                        backgroundColor: tokens.surface,
                        onPressed: _importProtoFiles,
                      ),
                    ],
                  ),
                  if (_protoError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: spaceXs),
                      child: Text(_protoError!,
                          style: TextStyle(
                              fontSize: 11.5, color: tokens.danger)),
                    ),
                  for (final method in protoMethods)
                    _methodTile(method, tokens,
                        onTap: () =>
                            _pick(method, _protoSchema!, 'proto')),
                  if (reflected.isEmpty && protoMethods.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(spaceLg),
                      child: Text(
                        '通过服务端反射获取方法，或导入 .proto 文件（与 Postman 一致）',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: tokens.inkFaint),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消',
              style: TextStyle(fontSize: 12.5, color: tokens.inkMuted)),
        ),
      ],
    );
  }

  Widget _methodTile(ProtoMethod method, PbTokens tokens,
      {required VoidCallback onTap}) {
    return ListTile(
      dense: true,
      onTap: onTap,
      title: Text(
        method.label,
        style: TextStyle(
          fontFamily: monoFamily,
          fontFamilyFallback: cjkMonoFallback,
          fontSize: 12.5,
          color: tokens.ink,
        ),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          method.kind,
          style: TextStyle(fontSize: 10.5, color: tokens.accentText),
        ),
      ),
    );
  }
}