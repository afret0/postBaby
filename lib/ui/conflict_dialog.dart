import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import '../sync/sync_engine.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showConflicts(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ConflictDialog(state: state),
  );
}

class _ConflictDialog extends StatefulWidget {
  const _ConflictDialog({required this.state});

  final AppState state;

  @override
  State<_ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<_ConflictDialog> {
  List<String> _ids = [];
  String? _selectedId;
  Map<String, dynamic>? _payload;
  List<bool> _pickLocal = [];

  AppState get state => widget.state;
  SyncEngine get sync => state.sync;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ids = (await state.db.conflictIds()).toList()..sort();
    if (!mounted) {
      return;
    }
    setState(() {
      _ids = ids;
      _selectedId = ids.contains(_selectedId)
          ? _selectedId
          : ids.isEmpty
              ? null
              : ids.first;
    });
    await _loadPayload();
  }

  Future<void> _loadPayload() async {
    final id = _selectedId;
    if (id == null) {
      setState(() => _payload = null);
      return;
    }
    final payload = await state.db.getConflict(id);
    if (!mounted) {
      return;
    }
    final segments = payload?['segments'] as List? ?? [];
    setState(() {
      _payload = payload;
      _pickLocal = [
        for (final raw in segments)
          if ((raw as Map)['conflict'] == true) true,
      ];
    });
  }

  Future<void> _resolveRequest() async {
    final id = _selectedId;
    if (id == null) {
      return;
    }
    await sync.resolveConflict(id, pickLocalBlocks: _pickLocal);
    await state.refreshAfterSync();
    await _load();
  }

  Future<void> _resolveVars(bool pickLocal) async {
    final id = _selectedId;
    if (id == null) {
      return;
    }
    await sync.resolveConflict(id, pickLocal: pickLocal);
    await state.refreshAfterSync();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Dialog(
      backgroundColor: tokens.surface,
      insetPadding: const EdgeInsets.all(spaceXl),
      child: SizedBox(
        width: 900,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  spaceMd, spaceSm, spaceSm, spaceSm),
              child: Row(
                children: [
                  Text('同步冲突（${_ids.length}）',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink)),
                  const Spacer(),
                  PbIconButton(
                    icon: Icons.close,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const HairlineDivider(),
            Expanded(
              child: _ids.isEmpty
                  ? Center(
                      child: Text('没有待裁决的冲突',
                          style: TextStyle(
                              color: tokens.inkFaint, fontSize: 13)),
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 220,
                          child: ListView(
                            padding: const EdgeInsets.all(spaceSm),
                            children: [
                              for (final id in _ids)
                                _conflictItem(id, tokens),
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

  Widget _conflictItem(String id, PbTokens tokens) {
    final selected = id == _selectedId;
    final request = state.requests.where((r) => r.id == id).toList();
    final label = request.isNotEmpty ? request.first.name : id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () {
            setState(() => _selectedId = id);
            _loadPayload();
          },
          borderRadius: BorderRadius.circular(radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: spaceSm, vertical: spaceSm),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight:
                    selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? tokens.accentText : tokens.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(PbTokens tokens) {
    final payload = _payload;
    if (payload == null) {
      return Center(
        child: Text('冲突记录已不存在',
            style: TextStyle(color: tokens.inkFaint, fontSize: 13)),
      );
    }
    final kind = payload['kind'] as String? ?? AppDb.kindRequest;
    if (kind == AppDb.kindRequest) {
      return _requestDetail(payload, tokens);
    }
    return _varsDetail(payload, kind, tokens);
  }

  Widget _requestDetail(Map<String, dynamic> payload, PbTokens tokens) {
    final segments = (payload['segments'] as List? ?? []);
    var conflictIndex = 0;
    final widgets = <Widget>[];
    for (final raw in segments) {
      final segment = raw as Map<String, dynamic>;
      if (segment['conflict'] == true) {
        final index = conflictIndex++;
        widgets.add(_conflictBlock(
          index: index,
          local: segment['local'] as String? ?? '',
          remote: segment['remote'] as String? ?? '',
          tokens: tokens,
        ));
      } else {
        final text = segment['text'] as String? ?? '';
        if (text.isNotEmpty) {
          widgets.add(Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: spaceSm),
            padding: const EdgeInsets.all(spaceSm),
            decoration: BoxDecoration(
              color: tokens.surfaceAlt,
              borderRadius: BorderRadius.circular(radiusSm),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontFamily: monoFamily,
                fontFamilyFallback: cjkMonoFallback,
                fontSize: 12,
                height: 1.5,
                color: tokens.inkMuted,
              ),
            ),
          ));
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SelectionArea(
            child: ListView(
              padding: const EdgeInsets.all(spaceMd),
              children: widgets,
            ),
          ),
        ),
        const HairlineDivider(),
        Padding(
          padding: const EdgeInsets.all(spaceSm),
          child: Row(
            children: [
              Text('逐块选择保留哪端, 合并后自动同步',
                  style: TextStyle(
                      fontSize: 12, color: tokens.inkFaint)),
              const Spacer(),
              FilledButton(
                onPressed: _resolveRequest,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  foregroundColor: tokens.onAccent,
                ),
                child: const Text('按选择合并'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _conflictBlock({
    required int index,
    required String local,
    required String remote,
    required PbTokens tokens,
  }) {
    Widget side(String label, String text, bool picked, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: onTap,
          borderRadius: BorderRadius.circular(radiusSm),
          child: Container(
            padding: const EdgeInsets.all(spaceSm),
            decoration: BoxDecoration(
              color: picked ? tokens.accentSoft : tokens.surfaceAlt,
              borderRadius: BorderRadius.circular(radiusSm),
              border: Border.all(
                color: picked ? tokens.accent : tokens.hairline,
                width: picked ? 1.4 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: picked
                        ? tokens.accentText
                        : tokens.inkFaint,
                  ),
                ),
                const SizedBox(height: spaceXs),
                Text(
                  text.isEmpty ? '(空)' : text,
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: 12,
                    height: 1.5,
                    color: tokens.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: spaceSm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          side('本地 #${index + 1}', local, _pickLocal[index], () {
            setState(() => _pickLocal[index] = true);
          }),
          const SizedBox(width: spaceSm),
          side('远端 #${index + 1}', remote, !_pickLocal[index], () {
            setState(() => _pickLocal[index] = false);
          }),
        ],
      ),
    );
  }

  Widget _varsDetail(
      Map<String, dynamic> payload, String kind, PbTokens tokens) {
    final localJson = payload['localJson'] as Map<String, dynamic>? ?? {};
    final remoteJson = payload['remoteJson'] as Map<String, dynamic>? ?? {};
    Widget column(String label, Map<String, dynamic> json) {
      final vars = (json['vars'] as List? ?? [])
          .map((v) => KvEntry.fromJson(Map<String, dynamic>.from(v as Map)))
          .toList();
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkMuted)),
            const SizedBox(height: spaceSm),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(spaceSm),
                decoration: BoxDecoration(
                  color: tokens.surfaceAlt,
                  borderRadius: BorderRadius.circular(radiusSm),
                  border: Border.all(color: tokens.hairline),
                ),
                child: vars.isEmpty
                    ? Text('（无变量）',
                        style: TextStyle(
                            color: tokens.inkFaint, fontSize: 12))
                    : ListView(
                        children: [
                          for (final entry in vars)
                            Padding(
                              padding:
                                  const EdgeInsets.only(bottom: spaceXs),
                              child: Text(
                                '${entry.enabled ? '' : '(禁用) '}${entry.key} = ${entry.value}',
                                style: TextStyle(
                                  fontFamily: monoFamily,
                                  fontFamilyFallback: cjkMonoFallback,
                                  fontSize: 12,
                                  color: tokens.ink,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
    }

    final kindLabel =
        kind == AppDb.kindEnvironment ? '环境' : '全局变量';
    return Padding(
      padding: const EdgeInsets.all(spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$kindLabel双端都有改动，选择保留一整份（不做逐行合并）',
              style:
                  TextStyle(fontSize: 12.5, color: tokens.inkMuted)),
          const SizedBox(height: spaceMd),
          Expanded(
            child: SelectionArea(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  column('本地', localJson),
                  const SizedBox(width: spaceMd),
                  column('远端', remoteJson),
                ],
              ),
            ),
          ),
          const SizedBox(height: spaceMd),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(
                onPressed: () => _resolveVars(true),
                child: const Text('保留本地'),
              ),
              const SizedBox(width: spaceSm),
              FilledButton(
                onPressed: () => _resolveVars(false),
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  foregroundColor: tokens.onAccent,
                ),
                child: const Text('采用远端'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}