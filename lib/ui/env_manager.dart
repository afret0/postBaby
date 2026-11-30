import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'history_dialog.dart';
import 'theme.dart';
import 'variables_editor.dart';
import 'widgets.dart';

Future<void> showEnvManager(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _EnvManagerDialog(state: state),
  );
}

class _EnvManagerDialog extends StatefulWidget {
  const _EnvManagerDialog({required this.state});

  final AppState state;

  @override
  State<_EnvManagerDialog> createState() => _EnvManagerDialogState();
}

class _EnvManagerDialogState extends State<_EnvManagerDialog> {
  String? _selectedEnvId;
  bool _globalsSelected = false;
  List<KvEntry>? _draftVars;
  String? _draftName;
  final TextEditingController _searchController = TextEditingController();
  String _varQuery = '';
  final TextEditingController _nameController = TextEditingController();
  Timer? _nameSaveTimer;
  bool _closing = false;
  bool _popReady = false;

  @override
  void dispose() {
    _nameSaveTimer?.cancel();
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _selectedEnvId = state.activeEnvId ??
        (state.environments.isEmpty ? null : state.environments.first.id);
    _globalsSelected = _selectedEnvId == null;
    _syncNameField();
  }

  void _syncNameField() {
    _nameSaveTimer?.cancel();
    _nameController.text = _selectedEnv?.name ?? '';
  }

  Environment? get _selectedEnv {
    final matches =
        state.environments.where((e) => e.id == _selectedEnvId);
    return matches.isEmpty ? null : matches.first;
  }

  List<KvEntry> get _currentVars {
    if (_draftVars != null) {
      return _draftVars!;
    }
    if (_globalsSelected) {
      return state.globals;
    }
    final env = _selectedEnv;
    return env == null ? [] : KvEntry.listFromJson(env.vars);
  }

  Future<void> _persist() async {
    if (_draftVars == null && _draftName == null) {
      return;
    }
    if (_globalsSelected) {
      if (_draftVars != null) {
        await state.saveGlobals(_draftVars!);
      }
    } else {
      final env = _selectedEnv;
      if (env != null) {
        await state.saveEnvironmentVars(env.id, _draftName ?? env.name,
            _draftVars ?? KvEntry.listFromJson(env.vars));
      }
    }
    _draftVars = null;
    _draftName = null;
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _close() async {
    if (_closing) {
      return;
    }
    _closing = true;
    await _persist();
    if (!mounted) {
      return;
    }
    setState(() => _popReady = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _switchTo(String? envId, bool globals) async {
    await _persist();
    if (!mounted) {
      return;
    }
    setState(() {
      _globalsSelected = globals;
      _selectedEnvId = globals ? null : envId;
      _searchController.clear();
      _varQuery = '';
      _syncNameField();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final env = _selectedEnv;
    final dialog = Dialog(
      backgroundColor: tokens.surface,
      insetPadding: const EdgeInsets.all(spaceXl),
      child: SizedBox(
        width: 860,
        height: 560,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionLabel('环境变量'),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                          horizontal: spaceSm),
                      children: [
                        for (final item in state.environments)
                          _sideItem(
                            label: item.name,
                            selected: !_globalsSelected &&
                                item.id == _selectedEnvId,
                            active: state.activeEnvId == item.id,
                            onTap: () => _switchTo(item.id, false),
                          ),
                        _sideItem(
                          label: 'Globals',
                          selected: _globalsSelected,
                          active: false,
                          onTap: () => _switchTo(null, true),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(spaceSm),
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final name = await promptText(context,
                            title: '新建环境', initial: 'New Environment');
                        if (name != null && name.isNotEmpty) {
                          await _persist();
                          await state.createEnvironment(name);
                          if (mounted) {
                            setState(() {
                              _globalsSelected = false;
                              _selectedEnvId = state.environments.isEmpty
                                  ? null
                                  : state.environments.last.id;
                              _syncNameField();
                            });
                          }
                        }
                      },
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('新建环境',
                          style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ],
              ),
            ),
            const HairlineDivider(vertical: true),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        spaceMd, spaceSm, spaceSm, spaceSm),
                    child: Row(
                      children: [
                        if (_globalsSelected)
                          Text('全局变量（所有空间可用）',
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.ink))
                        else if (env == null)
                          Text('选择一个环境',
                              style: TextStyle(
                                  fontSize: 14, color: tokens.inkFaint))
                        else
                          SizedBox(
                            width: 260,
                            child: TextField(
                              controller: _nameController,
                              onChanged: (name) {
                                final trimmed = name.trim();
                                _draftName =
                                    trimmed.isEmpty ? null : trimmed;
                                _nameSaveTimer?.cancel();
                                _nameSaveTimer = Timer(
                                    const Duration(milliseconds: 500),
                                    _persist);
                              },
                              onSubmitted: (name) {
                                if (name.trim().isNotEmpty) {
                                  _draftName = name.trim();
                                  _persist();
                                }
                              },
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.ink),
                              decoration: const InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none),
                            ),
                          ),
                        if (!_globalsSelected && env != null) ...[
                          const SizedBox(width: spaceSm),
                          _activateButton(env, tokens),
                        ],
                        const Spacer(),
                        PbIconButton(
                          icon: Icons.history_outlined,
                          tooltip: '历史版本',
                          onPressed: () async {
                            await _persist();
                            if (!context.mounted) {
                              return;
                            }
                            final id = _globalsSelected
                                ? AppDb.globalsId
                                : _selectedEnvId;
                            if (id != null) {
                              await showHistory(context, state,
                                  recordId: id,
                                  title: _globalsSelected
                                      ? '历史 · Globals'
                                      : '历史 · ${env?.name ?? ''}');
                            }
                          },
                        ),
                        if (!_globalsSelected && env != null)
                          PbIconButton(
                            icon: Icons.delete_outline,
                            tooltip: '删除环境',
                            onPressed: () async {
                              final ok = await confirmDanger(context,
                                  title: '删除环境',
                                  message: '删除「${env.name}」及其所有变量？');
                              if (ok) {
                                _draftVars = null;
                                _draftName = null;
                                _nameSaveTimer?.cancel();
                                await state.deleteEnvironment(env.id);
                                if (mounted) {
                                  setState(() {
                                    _selectedEnvId =
                                        state.environments.isEmpty
                                            ? null
                                            : state.environments.first.id;
                                    _globalsSelected =
                                        _selectedEnvId == null;
                                    _syncNameField();
                                  });
                                }
                              }
                            },
                          ),
                        PbIconButton(
                          icon: Icons.close,
                          tooltip: '关闭',
                          onPressed: _close,
                        ),
                      ],
                    ),
                  ),
                  const HairlineDivider(),
                  if (_globalsSelected || env != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                          spaceMd, spaceSm, spaceMd, 0),
                      child: Row(
                        children: [
                          SizedBox(width: 240, child: _varSearchBox(tokens)),
                          if (_varQuery.isNotEmpty) ...[
                            const SizedBox(width: spaceSm),
                            Text(
                                '匹配 ${_matchCount(_currentVars, _varQuery)} 条',
                                style: TextStyle(
                                    fontSize: textCaption,
                                    color: tokens.inkFaint)),
                          ],
                        ],
                      ),
                    ),
                  Expanded(
                    child: _globalsSelected || env != null
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.all(spaceMd),
                            child: KvEditor(
                              key: ValueKey(
                                  'env:${_globalsSelected ? 'globals' : _selectedEnvId}'),
                              entries: _currentVars,
                              varsOf: state.effectiveVars,
                              onChanged: (vars) {
                                setState(() => _draftVars = vars);
                              },
                              showDescription: true,
                              filterQuery: _varQuery,
                            ),
                          )
                        : Center(
                            child: Text('新建或选择一个环境开始编辑变量',
                                style: TextStyle(
                                    color: tokens.inkFaint,
                                    fontSize: 13)),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: _popReady,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          unawaited(_close());
        }
      },
      child: dialog,
    );
  }

  static int _matchCount(List<KvEntry> vars, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return vars.length;
    }
    return vars
        .where((e) =>
            e.key.toLowerCase().contains(q) ||
            e.value.toLowerCase().contains(q))
        .length;
  }

  Widget _varSearchBox(PbTokens tokens) {
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: spaceSm + 2),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border.all(color: tokens.hairline),
        borderRadius: BorderRadius.circular(radiusSm),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 15, color: tokens.inkFaint),
          const SizedBox(width: spaceSm - 1),
          Expanded(
            child: TextField(
              controller: _searchController,
              onChanged: (value) {
                setState(() => _varQuery = value);
              },
              textAlignVertical: TextAlignVertical.center,
              style: TextStyle(fontSize: textSmall, color: tokens.ink),
              decoration: InputDecoration(
                isDense: true,
                isCollapsed: true,
                hintText: '搜索变量',
                hintStyle:
                    TextStyle(color: tokens.inkFaint, fontSize: textSmall),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          if (_searchController.text.isNotEmpty)
            PbIconButton(
              icon: Icons.close,
              size: 14,
              onPressed: () {
                _searchController.clear();
                setState(() => _varQuery = '');
              },
            ),
        ],
      ),
    );
  }

  Widget _activateButton(Environment env, PbTokens tokens) {
    final active = state.activeEnvId == env.id;
    Future<void> toggle() async {
      await _persist();
      await state.setActiveEnv(active ? null : env.id);
      if (mounted) {
        setState(() {});
      }
    }

    const labelStyle =
        TextStyle(fontSize: textSmall, fontWeight: FontWeight.w600);
    final shape = WidgetStatePropertyAll(RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusSm)));
    final button = active
        ? FilledButton.tonalIcon(
            onPressed: toggle,
            icon: const Icon(Icons.check_circle, size: 16),
            label: const Text('已激活', style: labelStyle),
            style: ButtonStyle(
              backgroundColor: WidgetStatePropertyAll(tokens.accentSoft),
              foregroundColor: WidgetStatePropertyAll(tokens.accentText),
              minimumSize: const WidgetStatePropertyAll(Size(88, 32)),
              padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: spaceMd)),
              shape: shape,
            ),
          )
        : OutlinedButton.icon(
            onPressed: toggle,
            icon: const Icon(Icons.radio_button_unchecked, size: 16),
            label: const Text('激活', style: labelStyle),
            style: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(tokens.ink),
              side: WidgetStatePropertyAll(
                  BorderSide(color: tokens.hairline)),
              minimumSize: const WidgetStatePropertyAll(Size(88, 32)),
              padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: spaceMd)),
              shape: shape,
            ),
          );
    if (!active) {
      return button;
    }
    return Tooltip(
        message: '点击取消激活',
        waitDuration: const Duration(milliseconds: 600),
        child: button);
  }

  Widget _sideItem({
    required String label,
    required bool selected,
    required bool active,
    required VoidCallback onTap,
  }) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: onTap,
          borderRadius: BorderRadius.circular(radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: spaceSm, vertical: spaceSm),
            child: Row(
              children: [
                if (active)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: spaceSm),
                    decoration: BoxDecoration(
                        color: tokens.accent, shape: BoxShape.circle),
                  ),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected
                          ? tokens.accentText
                          : tokens.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}