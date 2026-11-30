import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import '../state/bg_state.dart';
import 'code_snippet.dart';
import 'collection_docs.dart';
import 'conflict_dialog.dart';
import 'env_manager.dart';
import 'folder_tree.dart';
import 'list_reorder.dart';
import 'history_dialog.dart';
import 'publish_dialog.dart';
import 'request_editor.dart';
import 'request_search.dart';
import 'response_viewer.dart';
import 'settings_dialog.dart';
import 'shell_background.dart';
import 'theme.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state, this.bg});

  final AppState state;
  final BgState? bg;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  double _listWidth = 300;
  double? _snippetWidth;
  double _editorRatio = 0.52;
  bool _narrowDetail = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  AppState get state => widget.state;

  BgState? get bg => widget.bg;

  bool get bgActive => bg?.active ?? false;

  @override
  void initState() {
    super.initState();
    _loadPaneSizes();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPaneSizes() async {
    final list =
        double.tryParse(await state.db.setting(AppDb.paneWidthListKey));
    if (mounted && list != null) {
      setState(() {
        _listWidth = list.clamp(220.0, 480.0);
      });
    }
    final snippet =
        double.tryParse(await state.db.setting(AppDb.snippetWidthKey));
    if (mounted && snippet != null) {
      setState(() {
        _snippetWidth = snippet.clamp(240.0, 560.0);
      });
    }
    final ratio =
        double.tryParse(await state.db.setting(AppDb.paneRatioEditorKey));
    if (mounted && ratio != null) {
      setState(() {
        _editorRatio = ratio.clamp(0.25, 0.8);
      });
    }
  }

  void _savePaneWidths() {
    state.db.setSetting(AppDb.paneWidthListKey, '${_listWidth.round()}');
  }

  void _saveSnippetWidth() {
    final width = _snippetWidth;
    if (width != null) {
      state.db.setSetting(AppDb.snippetWidthKey, '${width.round()}');
    }
  }

  void _saveEditorRatio() {
    state.db
        .setSetting(AppDb.paneRatioEditorKey, _editorRatio.toStringAsFixed(4));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 760;
        return Column(
          children: [
            _topBar(tokens),
            Expanded(
              child: narrow
                  ? _narrowBody(tokens)
                  : _wideBody(tokens, constraints.maxWidth),
            ),
            if (state.toast != null) _toastBar(tokens),
          ],
        );
      },
    );
    return Scaffold(
      backgroundColor: tokens.paper,
      body: bgActive
          ? Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: ShellBackground(
                      theme: bg!.theme, enabled: bg!.shapes),
                ),
                body,
              ],
            )
          : body,
    );
  }

  Widget _wideBody(PbTokens tokens, double maxWidth) {
    final snippetVisible = state.snippetOpen && !state.docOpen;
    final snippetWidth =
        _snippetWidth ?? (maxWidth * 0.30).clamp(240.0, 340.0).toDouble();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: _listWidth, child: _requestList(tokens)),
        _dragHandle(
          onDrag: (dx) {
            setState(() {
              _listWidth = (_listWidth + dx).clamp(220.0, 480.0);
            });
          },
          onEnd: _savePaneWidths,
        ),
        Expanded(child: _paneFill(_detail(tokens, snugRight: snippetVisible))),
        if (snippetVisible && state.snippetCollapsed)
          _paneFill(
            Padding(
              padding: const EdgeInsets.fromLTRB(0, spaceXs, spaceMd, spaceMd),
              child: SizedBox(
                width: 36,
                child: _panelCard(_snippetRail(tokens), tokens),
              ),
            ),
          )
        else if (snippetVisible) ...[
          _dragHandle(
            key: const Key('snippetWidthHandle'),
            onDrag: (dx) {
              setState(() {
                _snippetWidth = (snippetWidth - dx).clamp(240.0, 560.0);
              });
            },
            onEnd: _saveSnippetWidth,
          ),
          _paneFill(
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(0, spaceXs, spaceMd, spaceMd),
              child: SizedBox(
                width: snippetWidth,
                child: _panelCard(CodeSnippetPane(state: state), tokens),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _snippetRail(PbTokens tokens) {
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      onTap: () => state.setSnippetCollapsed(false),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: spaceSm),
            child: Icon(Icons.chevron_left, size: 16, color: tokens.inkMuted),
          ),
          Expanded(
            child: Center(
              child: RotatedBox(
                quarterTurns: 1,
                child: Text(
                  '代码示例',
                  style: TextStyle(
                    fontSize: textSmall,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: tokens.inkMuted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paneFill(Widget child) {
    if (bg?.detailOpaque ?? true) {
      return ColoredBox(color: pbOf(context).paper, child: child);
    }
    return child;
  }

  Widget _narrowBody(PbTokens tokens) {
    if (_narrowDetail && state.docOpen) {
      return _paneFill(Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(spaceSm, spaceXs, spaceSm, 0),
            child: Row(
              children: [
                PbIconButton(
                  icon: Icons.arrow_back,
                  onPressed: () => setState(() => _narrowDetail = false),
                ),
                Expanded(
                  child: Text(
                    state.docName,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: tokens.ink),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _detail(tokens)),
        ],
      ));
    }
    if (_narrowDetail && state.openRequest != null) {
      return _paneFill(Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(spaceSm, spaceXs, spaceSm, 0),
            child: Row(
              children: [
                PbIconButton(
                  icon: Icons.arrow_back,
                  onPressed: () => setState(() => _narrowDetail = false),
                ),
                Expanded(
                  child: Text(
                    state.openRequest!.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: tokens.ink),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _detail(tokens)),
        ],
      ));
    }
    return _requestList(tokens);
  }

  Widget _dragHandle({
    Key? key,
    required ValueChanged<double> onDrag,
    required VoidCallback onEnd,
  }) {
    final tokens = pbOf(context);
    return MouseRegion(
      key: key,
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        child: SizedBox(
          width: spaceSm,
          child: Center(
            child: Container(width: 1, color: tokens.hairline),
          ),
        ),
      ),
    );
  }

  Widget _topBar(PbTokens tokens) {
    final envName = state.activeEnvId == null
        ? '无环境'
        : state.environments
                .where((e) => e.id == state.activeEnvId)
                .isEmpty
            ? '无环境'
            : state.environments
                .firstWhere((e) => e.id == state.activeEnvId)
                .name;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.asset('assets/logo.png',
                width: 24, height: 24, filterQuality: FilterQuality.none),
          ),
          const SizedBox(width: spaceSm),
          Text(
            'postBaby',
            style: TextStyle(
              fontSize: textTitle,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: tokens.ink,
            ),
          ),
          const SizedBox(width: spaceMd),
          _workspaceSwitcher(tokens),
          const SizedBox(width: spaceSm),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: _requestSearchBox(tokens),
              ),
            ),
          ),
          Container(
            height: 32,
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border.all(color: tokens.hairline),
              borderRadius: BorderRadius.circular(radiusSm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(radiusSm),
                  position: PopupMenuPosition.under,
                  onSelected: (action) async {
                    await state.setActiveEnv(
                        action == 'none' ? null : action.substring(4));
                  },
                  itemBuilder: (context) => [
                    for (final env in state.environments)
                      PopupMenuItem(
                        value: 'env:${env.id}',
                        child: Text(
                          env.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: env.id == state.activeEnvId
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: env.id == state.activeEnvId
                                ? tokens.accentText
                                : tokens.ink,
                          ),
                        ),
                      ),
                    if (state.environments.isNotEmpty)
                      const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'none',
                      child: Text(
                        '无环境',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: state.activeEnvId == null
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: state.activeEnvId == null
                              ? tokens.accentText
                              : tokens.ink,
                        ),
                      ),
                    ),
                  ],
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: spaceSm + 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '{}',
                            style: TextStyle(
                              fontFamily: monoFamily,
                              fontFamilyFallback: cjkMonoFallback,
                              fontSize: textCaption,
                              fontWeight: FontWeight.w700,
                              color: tokens.accentText,
                            ),
                          ),
                          const SizedBox(width: spaceSm - 1),
                          Text(
                            envName,
                            style: TextStyle(
                                fontSize: textSmall,
                                color: tokens.inkMuted),
                          ),
                          Icon(Icons.arrow_drop_down,
                              size: 16, color: tokens.inkFaint),
                        ],
                      ),
                    ),
                  ),
                ),
                Container(width: 1, height: 16, color: tokens.hairline),
                Tooltip(
                  message: '编辑环境变量',
                  waitDuration: const Duration(milliseconds: 600),
                  child: InkWell(
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    onTap: () => showEnvManager(context, state),
                    borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(radiusSm - 1)),
                    child: SizedBox(
                      width: 30,
                      height: 30,
                      child: Icon(Icons.edit_outlined,
                          size: 14, color: tokens.inkMuted),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: spaceSm),
          if (state.sync.conflictIds.isNotEmpty)
            PbIconButton(
              icon: Icons.merge_type,
              color: tokens.danger,
              tooltip: '同步冲突 ${state.sync.conflictIds.length} 条',
              onPressed: () => showConflicts(context, state),
            ),
          PbIconButton(
            icon: state.sync.syncing
                ? Icons.sync
                : Icons.sync_outlined,
            tooltip: state.sync.syncing ? '同步中…' : '立即同步',
            onPressed: state.sync.syncing
                ? null
                : () async {
                    final outcome =
                        await state.sync.requestSync('manual');
                    if (!mounted) {
                      return;
                    }
                    if (outcome.error != null) {
                      state.showToast('同步失败: ${outcome.error}');
                    } else if (!outcome.ran) {
                      state.showToast('未配置同步远端，去设置里开启');
                    }
                  },
          ),
          PbIconButton(
            icon: Icons.history_outlined,
            tooltip: '历史版本',
            onPressed: () => showHistory(context, state),
          ),
          PbIconButton(
            icon: Icons.code,
            color: state.snippetOpen ? tokens.accentText : null,
            onPressed: () => state.setSnippetOpen(!state.snippetOpen),
          ),
          PbIconButton(
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onPressed: () => showSettings(
              context,
              state,
              bg: bg,
              routeSettings: const RouteSettings(name: 'settings'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _workspaceSwitcher(PbTokens tokens) {
    final current =
        state.workspaces.where((w) => w.id == state.workspaceId);
    final currentName = current.isEmpty ? null : current.first.name;
    return PopupMenuButton<String>(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(radiusSm),
      position: PopupMenuPosition.under,
      onSelected: (action) async {
        if (action.startsWith('ws:')) {
          state.selectWorkspace(action.substring(3));
          return;
        }
        switch (action) {
          case 'new':
            final name = await promptText(context,
                title: '新建工作空间', initial: 'New Workspace');
            if (name != null && name.isNotEmpty) {
              await state.createWorkspace(name);
            }
          case 'rename':
            final name = await promptText(context,
                title: '重命名工作空间', initial: currentName ?? '');
            if (name != null && name.isNotEmpty) {
              await state.renameWorkspace(state.workspaceId!, name);
            }
          case 'history':
            if (context.mounted) {
              await showHistory(context, state,
                  recordId: state.workspaceId,
                  title: '历史 · ${currentName ?? '工作空间'}');
            }
          case 'delete':
            final ok = await confirmDanger(context,
                title: '删除工作空间',
                message:
                    '删除「$currentName」及其全部集合、请求、环境？删除会同步到其它设备。');
            if (ok) {
              await state.deleteWorkspace(state.workspaceId!);
            }
        }
      },
      itemBuilder: (context) => [
        for (final workspace in state.workspaces)
          PopupMenuItem(
            value: 'ws:${workspace.id}',
            child: Text(
              workspace.name,
              style: TextStyle(
                fontSize: 13,
                fontWeight: workspace.id == state.workspaceId
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: workspace.id == state.workspaceId
                    ? tokens.accentText
                    : tokens.ink,
              ),
            ),
          ),
        if (state.workspaces.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'new',
          child: Text('新建空间…', style: TextStyle(fontSize: 12.5)),
        ),
        if (current.isNotEmpty) ...[
          const PopupMenuItem(
            value: 'rename',
            child: Text('重命名当前空间', style: TextStyle(fontSize: 12.5)),
          ),
          const PopupMenuItem(
            value: 'history',
            child: Text('历史版本', style: TextStyle(fontSize: 12.5)),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Text('删除当前空间',
                style: TextStyle(fontSize: 12.5, color: tokens.danger)),
          ),
        ],
      ],
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: spaceSm + 2),
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border.all(color: tokens.hairline),
            borderRadius: BorderRadius.circular(radiusSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  currentName ?? '工作空间',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: textBody,
                    color:
                        currentName == null ? tokens.inkMuted : tokens.ink,
                  ),
                ),
              ),
              Icon(Icons.arrow_drop_down, size: 16, color: tokens.inkFaint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _requestSearchBox(PbTokens tokens) {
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
                setState(() => _searchQuery = normalizeRequestQuery(value));
              },
              textAlignVertical: TextAlignVertical.center,
              style: TextStyle(fontSize: textSmall, color: tokens.ink),
              decoration: InputDecoration(
                isDense: true,
                isCollapsed: true,
                hintText: '搜索接口',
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
                setState(() => _searchQuery = '');
              },
            ),
        ],
      ),
    );
  }

  Widget _requestList(PbTokens tokens) {
    return Container(
      color: (bg?.listOpaque ?? true) ? tokens.paper : Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding:
                const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceSm, spaceSm),
            child: Row(
              children: [
                Text('集合',
                    style: TextStyle(
                        fontSize: textSmall,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: tokens.inkMuted)),
                const Spacer(),
                Semantics(
                  button: true,
                  label: '折叠所有集合',
                  child: PbIconButton(
                    icon: Icons.unfold_less,
                    onPressed: state.collapseAllCollections,
                  ),
                ),
                PbIconButton(
                  icon: Icons.file_download_outlined,
                  tooltip: '导入 Postman',
                  onPressed: _importCollection,
                ),
                PbIconButton(
                  icon: Icons.create_new_folder_outlined,
                  tooltip: '新建集合',
                  onPressed: () async {
                    final name = await promptText(context,
                        title: '新建集合', initial: 'New Collection');
                    if (name != null && name.isNotEmpty) {
                      await state.createCollection(name);
                    }
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: state.collections.isEmpty
                ? Center(
                    child: Text('还没有集合',
                        style: TextStyle(
                            color: tokens.inkFaint, fontSize: textBody)),
                  )
                : _searchQuery.isNotEmpty &&
                        filterRequestsByQuery(state.requests, _searchQuery)
                            .isEmpty
                    ? Center(
                        child: Text('无匹配接口',
                            style: TextStyle(
                                color: tokens.inkFaint, fontSize: textBody)),
                      )
                    : Builder(
                        builder: (context) {
                          final flat = _flatList(tokens);
                          return ReorderableListView(
                            buildDefaultDragHandles: false,
                            padding: const EdgeInsets.fromLTRB(
                                spaceSm, spaceXs, spaceSm, spaceMd),
                            onReorderItem: (oldIndex, newIndex) =>
                                _onListReorder(flat.entries, oldIndex, newIndex),
                            children: flat.children,
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  ({List<DragEntry> entries, List<Widget> children}) _flatList(
      PbTokens tokens) {
    final entries = <DragEntry>[];
    final children = <Widget>[];
    final draggable = _searchQuery.isEmpty;
    for (final collection in state.collections) {
      final items = filterRequestsByQuery(
          state.requests.where((r) => r.collectionId == collection.id),
          _searchQuery);
      if (_searchQuery.isNotEmpty && items.isEmpty) {
        continue;
      }
      final collapsed = _searchQuery.isEmpty &&
          state.collapsedCollections.contains(collection.id);
      final index = entries.length;
      entries.add(DragEntry(
          kind: DragEntryKind.collection, collectionId: collection.id));
      Widget header =
          _collectionHeader(collection, items.length, collapsed, tokens);
      if (draggable) {
        header = _reorderHandle(index, header);
      }
      children.add(KeyedSubtree(
          key: ValueKey('c:${collection.id}'), child: header));
      if (!collapsed) {
        _emitFolderChildren(collection, buildFolderTree(items), tokens, 1,
            entries, children, draggable);
      }
    }
    return (entries: entries, children: children);
  }

  void _emitFolderChildren(
      Collection collection,
      FolderNode node,
      PbTokens tokens,
      int depth,
      List<DragEntry> entries,
      List<Widget> children,
      bool draggable) {
    for (final child in node.children) {
      if (child is FolderNode) {
        final stateKey = '${collection.id}/${child.key}';
        final collapsed = _searchQuery.isEmpty &&
            state.collapsedFolders.contains(stateKey);
        entries.add(DragEntry(
            kind: DragEntryKind.folder,
            collectionId: collection.id,
            folderKey: child.key));
        children.add(KeyedSubtree(
            key: ValueKey('f:$stateKey'),
            child: _indentGuides(
                _folderHeader(collection, child, collapsed, tokens, depth),
                depth,
                tokens)));
        if (!collapsed) {
          _emitFolderChildren(collection, child, tokens, depth + 1, entries,
              children, draggable);
        }
      } else {
        final request = child as Request;
        final index = entries.length;
        entries.add(DragEntry(
            kind: DragEntryKind.request,
            collectionId: collection.id,
            requestId: request.id,
            folderKey:
                KvEntry.decodeFolderPath(request.folderPath).join('/')));
        Widget row = _indentGuides(
            _requestItem(request, tokens, depth: depth), depth, tokens);
        if (draggable) {
          row = _reorderHandle(index, row);
        }
        children.add(
            KeyedSubtree(key: ValueKey('r:${request.id}'), child: row));
      }
    }
  }

  static double _indentOf(int depth) =>
      depth == 0 ? spaceSm : spaceSm + 2 + depth * 14;

  Widget _indentGuides(Widget row, int depth, PbTokens tokens) {
    if (depth <= 0) {
      return row;
    }
    return Stack(
      children: [
        row,
        for (var level = 0; level < depth; level++)
          Positioned(
            left: _indentOf(level) + 7,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(width: 1, color: tokens.hairline),
            ),
          ),
      ],
    );
  }

  Widget _reorderHandle(int index, Widget child) {
    final desktop =
        kIsWeb || Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    return desktop
        ? ReorderableDragStartListener(index: index, child: child)
        : ReorderableDelayedDragStartListener(index: index, child: child);
  }

  Future<void> _onListReorder(
      List<DragEntry> entries, int oldIndex, int newIndex) async {
    final decision = resolveListReorder(entries, oldIndex, newIndex,
        collectionOrder: [for (final c in state.collections) c.id],
        requestOrder: {
          for (final c in state.collections)
            c.id: [
              for (final r
                  in state.requests.where((r) => r.collectionId == c.id))
                RequestSlot(
                    id: r.id,
                    folderKey:
                        KvEntry.decodeFolderPath(r.folderPath).join('/')),
            ],
        });
    if (decision == null) {
      developer.log(
          'skip, 拖动落点无效已回弹, oldIndex: $oldIndex, newIndex: $newIndex');
      return;
    }
    if (decision.collection) {
      await state.moveCollectionTo(decision.id, decision.target);
    } else {
      await state.moveRequestTo(decision.id, decision.target);
    }
  }

  Widget _collectionHeader(Collection collection, int count, bool collapsed,
      PbTokens tokens) {
    final selected =
        state.docCollectionId == collection.id && !state.docIsFolder;
    final header = Material(
      color: selected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(radiusSm + 1),
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: BorderRadius.circular(radiusSm + 1),
        onTap: () => state.toggleCollectionCollapsed(collection.id),
        onSecondaryTapDown: (details) => _showCollectionMenu(
            collection, details.globalPosition, tokens),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(spaceSm, spaceXs, spaceXs, 2),
          child: SizedBox(
            height: 32,
            child: Row(
              children: [
                Icon(
                    collapsed
                        ? Icons.chevron_right
                        : Icons.expand_more,
                    size: 15,
                    color: tokens.inkFaint),
                const SizedBox(width: 2),
                Icon(Icons.folder_outlined,
                    size: 15, color: tokens.inkFaint),
                const SizedBox(width: spaceSm - 1),
                Expanded(
                  child: InkWell(
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    borderRadius: BorderRadius.circular(radiusSm),
                    onTap: () async {
                      if (state.collapsedCollections
                          .contains(collection.id)) {
                        await state
                            .toggleCollectionCollapsed(collection.id);
                      }
                      await state.openDoc(collection.id);
                      if (mounted) {
                        setState(() => _narrowDetail = true);
                      }
                    },
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        collection.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: textBody,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? tokens.accentText
                              : tokens.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  '$count',
                  style: TextStyle(
                    fontFamily: monoFamily,
                    fontFamilyFallback: cjkMonoFallback,
                    fontSize: textCaption,
                    color: tokens.inkFaint,
                  ),
                ),
                PbIconButton(
                  icon: Icons.add,
                  size: 15,
                  tooltip: '新建请求',
                  onPressed: () async {
                    await state.createRequest(collection.id);
                    if (mounted) {
                      setState(() => _narrowDetail = true);
                    }
                  },
                ),
                Builder(
                  builder: (menuContext) => PbIconButton(
                    icon: Icons.more_horiz,
                    size: 15,
                    tooltip: '集合菜单',
                    onPressed: () {
                      final box =
                          menuContext.findRenderObject() as RenderBox;
                      _showCollectionMenu(
                          collection,
                          box.localToGlobal(
                              box.size.bottomLeft(Offset.zero)),
                          tokens);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!selected) {
      return header;
    }
    return Stack(
      children: [
        header,
        Positioned(
          left: spaceSm,
          top: 7,
          bottom: 9,
          child: IgnorePointer(
            child: Container(
              width: 3,
              decoration: BoxDecoration(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _folderHeader(Collection collection, FolderNode node, bool collapsed,
      PbTokens tokens, int depth) {
    final stateKey = '${collection.id}/${node.key}';
    final selected = state.docCollectionId == collection.id &&
        FolderDocs.keyOf(state.docFolderPath) == node.key;
    final indent = _indentOf(depth);
    final header = Material(
      color: selected ? tokens.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(radiusSm + 1),
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: BorderRadius.circular(radiusSm + 1),
        onTap: () => state.toggleFolderCollapsed(stateKey),
        child: Padding(
          padding: EdgeInsets.only(left: indent, bottom: 2),
          child: SizedBox(
            height: 30,
            child: Row(
              children: [
                Icon(
                    collapsed
                        ? Icons.chevron_right
                        : Icons.expand_more,
                    size: 15,
                    color: tokens.inkFaint),
                const SizedBox(width: 2),
                Icon(Icons.folder_outlined,
                    size: 14, color: tokens.inkFaint),
                const SizedBox(width: spaceSm - 1),
                Expanded(
                  child: InkWell(
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    borderRadius: BorderRadius.circular(radiusSm),
                    onTap: () async {
                      if (state.collapsedFolders.contains(stateKey)) {
                        await state.toggleFolderCollapsed(stateKey);
                      }
                      await state.openDoc(collection.id, node.path);
                      if (mounted) {
                        setState(() => _narrowDetail = true);
                      }
                    },
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        node.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: textBody,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selected
                              ? tokens.accentText
                              : tokens.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: spaceSm),
                  child: Text(
                    '${node.totalCount}',
                    style: TextStyle(
                      fontFamily: monoFamily,
                      fontFamilyFallback: cjkMonoFallback,
                      fontSize: textCaption,
                      color: tokens.inkFaint,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!selected) {
      return header;
    }
    return Stack(
      children: [
        header,
        Positioned(
          left: indent,
          top: 7,
          bottom: 9,
          child: IgnorePointer(
            child: Container(
              width: 3,
              decoration: BoxDecoration(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<PopupMenuEntry<String>> _collectionMenuItems(
      Collection collection, PbTokens tokens) {
    final index = state.collections.indexWhere((c) => c.id == collection.id);
    return [
      PopupMenuItem(
          value: 'moveUp',
          enabled: index > 0,
          child: const Text('上移', style: TextStyle(fontSize: textMono))),
      PopupMenuItem(
          value: 'moveDown',
          enabled: index >= 0 && index < state.collections.length - 1,
          child: const Text('下移', style: TextStyle(fontSize: textMono))),
      const PopupMenuDivider(),
      const PopupMenuItem(
          value: 'rename',
          child: Text('重命名', style: TextStyle(fontSize: 12.5))),
      const PopupMenuItem(
          value: 'export',
          child:
              Text('导出 Postman JSON', style: TextStyle(fontSize: 12.5))),
      const PopupMenuItem(
          value: 'history',
          child: Text('历史版本', style: TextStyle(fontSize: 12.5))),
      const PopupMenuItem(
          value: 'publish',
          child: Text('发布文档', style: TextStyle(fontSize: 12.5))),
      PopupMenuItem(
          value: 'delete',
          child: Text('删除',
              style: TextStyle(fontSize: 12.5, color: tokens.danger))),
    ];
  }

  Future<void> _onCollectionMenuAction(
      String action, Collection collection) async {
    switch (action) {
      case 'moveUp':
        await state.moveCollection(collection.id, up: true);
      case 'moveDown':
        await state.moveCollection(collection.id, up: false);
      case 'rename':
        final name = await promptText(context,
            title: '重命名集合', initial: collection.name);
        if (name != null && name.isNotEmpty) {
          await state.renameCollection(collection.id, name);
        }
      case 'export':
        await _exportCollection(collection);
      case 'history':
        if (context.mounted) {
          await showHistory(context, state,
              recordId: collection.id, title: '历史 · ${collection.name}');
        }
      case 'publish':
        if (context.mounted) {
          await showPublishDialog(context, state, collection);
        }
      case 'delete':
        final total = state.requests
            .where((r) => r.collectionId == collection.id)
            .length;
        final ok = await confirmDanger(context,
            title: '删除集合',
            message:
                '删除「${collection.name}」及其 $total 个请求？删除会同步到其它设备。');
        if (ok) {
          await state.deleteCollection(collection.id);
        }
    }
  }

  Future<void> _showCollectionMenu(
      Collection collection, Offset position, PbTokens tokens) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx, position.dy),
      color: tokens.surface,
      items: _collectionMenuItems(collection, tokens),
    );
    if (action != null && mounted) {
      await _onCollectionMenuAction(action, collection);
    }
  }

  Widget _requestItem(Request request, PbTokens tokens, {int depth = 0}) {
    final selected = request.id == state.requestId;
    final indent = _indentOf(depth);
    final row = Padding(
      padding: EdgeInsets.only(left: indent, bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm + 1),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () {
            state.selectRequest(request.id);
            setState(() => _narrowDetail = true);
          },
          borderRadius: BorderRadius.circular(radiusSm + 1),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: spaceSm + 2),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: MethodBadge(request.method, compact: true),
                ),
                Expanded(
                  child: Text(
                    request.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: textBody,
                      fontWeight: selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color:
                          selected ? tokens.accentText : tokens.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final item = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) =>
          _showRequestMenu(request, details.globalPosition, tokens),
      child: row,
    );
    if (!selected) {
      return item;
    }
    return Stack(
      children: [
        item,
        Positioned(
          left: indent,
          top: 7,
          bottom: 9,
          child: IgnorePointer(
            child: Container(
              width: 3,
              decoration: BoxDecoration(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<PopupMenuEntry<String>> _requestMenuItems(
      Request request, PbTokens tokens) {
    final siblings = state.requests
        .where((r) => r.collectionId == request.collectionId)
        .toList();
    final index = siblings.indexWhere((r) => r.id == request.id);
    return [
      PopupMenuItem(
          value: 'moveUp',
          enabled: index > 0,
          child: const Text('上移', style: TextStyle(fontSize: textMono))),
      PopupMenuItem(
          value: 'moveDown',
          enabled: index >= 0 && index < siblings.length - 1,
          child: const Text('下移', style: TextStyle(fontSize: textMono))),
      const PopupMenuDivider(),
      const PopupMenuItem(
          value: 'duplicate',
          child: Text('复制请求', style: TextStyle(fontSize: textMono))),
      const PopupMenuItem(
          value: 'history',
          child: Text('历史版本', style: TextStyle(fontSize: textMono))),
      PopupMenuItem(
          value: 'delete',
          child: Text('删除',
              style: TextStyle(fontSize: textMono, color: tokens.danger))),
    ];
  }

  Future<void> _onRequestMenuAction(String action, Request request) async {
    switch (action) {
      case 'moveUp':
        await state.moveRequest(request.id, up: true);
      case 'moveDown':
        await state.moveRequest(request.id, up: false);
      case 'duplicate':
        await state.duplicateRequest(request.id);
        if (mounted) {
          setState(() => _narrowDetail = true);
        }
      case 'history':
        if (context.mounted) {
          await showHistory(context, state,
              recordId: request.id, title: '历史 · ${request.name}');
        }
      case 'delete':
        final ok = await confirmDanger(context,
            title: '删除请求',
            message: '删除「${request.name}」？删除会通过同步传播到其它设备。');
        if (ok) {
          await state.deleteRequest(request.id);
        }
    }
  }

  Future<void> _showRequestMenu(
      Request request, Offset position, PbTokens tokens) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx, position.dy),
      color: tokens.surface,
      items: _requestMenuItems(request, tokens),
    );
    if (action != null && mounted) {
      await _onRequestMenuAction(action, request);
    }
  }

  Widget _detail(PbTokens tokens, {bool snugRight = false}) {
    if (state.docOpen) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
            spaceXs, spaceXs, snugRight ? spaceSm : spaceMd, spaceMd),
        child: _panelCard(
            CollectionDocs(
              key: ValueKey(
                  'doc:${state.docCollectionId}:${state.docFolderPath.join('/')}'),
              state: state,
            ),
            tokens),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
          spaceXs, spaceXs, snugRight ? spaceSm : spaceMd, spaceMd),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final available = constraints.maxHeight - gap;
          final editorHeight =
              (available * _editorRatio).clamp(160.0, available - 120.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: editorHeight,
                child: _panelCard(RequestEditor(state: state), tokens),
              ),
              GestureDetector(
                key: const Key('editorSplitHandle'),
                behavior: HitTestBehavior.translucent,
                onVerticalDragUpdate: (details) {
                  setState(() {
                    _editorRatio = ((_editorRatio * available +
                                details.delta.dy) /
                            available)
                        .clamp(0.25, 0.8);
                  });
                },
                onVerticalDragEnd: (_) => _saveEditorRatio(),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeRow,
                  child: SizedBox(
                    height: gap,
                    child: Center(
                      child: Container(height: 1, color: tokens.hairline),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _panelCard(ResponseViewer(state: state), tokens),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _panelCard(Widget child, PbTokens tokens) {
    final opaque =
        bg?.cardOpaque(state.openRequest != null || state.docOpen) ?? true;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: opaque ? tokens.surface : Colors.transparent,
        border: Border.all(color: tokens.hairline),
        borderRadius: BorderRadius.circular(radiusMd),
      ),
      child: child,
    );
  }

  Widget _toastBar(PbTokens tokens) {
    return Container(
      width: double.infinity,
      color: tokens.navy,
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Text(
        state.toast!,
        style: TextStyle(
          fontSize: textMono,
          color: readableOn(const Color(0xFFFFFFFF), tokens.navy),
        ),
      ),
    );
  }

  Future<void> _importCollection() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) {
      developer.log('skip, 用户取消导入选择');
      return;
    }
    final file = picked.files.first;
    final raw = file.bytes != null
        ? utf8.decode(file.bytes!, allowMalformed: true)
        : file.path != null
            ? await File(file.path!).readAsString()
            : null;
    if (raw == null) {
      state.showToast('无法读取所选文件');
      return;
    }
    await state.importPostmanJson(raw);
  }

  Future<void> _exportCollection(Collection collection) async {
    final json = state.exportCollectionJson(collection.id);
    if (json.isEmpty) {
      return;
    }
    final fileName =
        '${collection.name.replaceAll(RegExp(r'[^\w\u4e00-\u9fff-]'), '_')}.postman_collection.json';
    if (!kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      final target = await FilePicker.platform.saveFile(
        dialogTitle: '导出 Postman 集合',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (target == null) {
        developer.log('skip, 用户取消导出保存');
        return;
      }
      await File(target).writeAsString(json);
      state.showToast('已导出 $target');
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
    final target = File('${dir.path}/$fileName');
    await target.writeAsString(json);
    state.showToast('已导出到 ${target.path}');
  }
}