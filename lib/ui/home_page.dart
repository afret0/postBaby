import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'conflict_dialog.dart';
import 'env_manager.dart';
import 'publish_dialog.dart';
import 'request_editor.dart';
import 'response_viewer.dart';
import 'settings_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  double _sidebarWidth = 200;
  double _listWidth = 300;
  double _editorRatio = 0.52;
  bool _narrowDetail = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _loadPaneWidths();
  }

  Future<void> _loadPaneWidths() async {
    final sidebar = double.tryParse(
        await state.db.setting(AppDb.paneWidthSidebarKey));
    final list =
        double.tryParse(await state.db.setting(AppDb.paneWidthListKey));
    if (mounted && (sidebar != null || list != null)) {
      setState(() {
        _sidebarWidth = (sidebar ?? _sidebarWidth).clamp(160.0, 320.0);
        _listWidth = (list ?? _listWidth).clamp(220.0, 480.0);
      });
    }
  }

  void _savePaneWidths() {
    state.db.setSetting(
        AppDb.paneWidthSidebarKey, '${_sidebarWidth.round()}');
    state.db.setSetting(AppDb.paneWidthListKey, '${_listWidth.round()}');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Scaffold(
      backgroundColor: tokens.paper,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 760;
          return Column(
            children: [
              _topBar(tokens),
              const HairlineDivider(),
              Expanded(
                child: narrow ? _narrowBody(tokens) : _wideBody(tokens),
              ),
              if (state.toast != null) _toastBar(tokens),
            ],
          );
        },
      ),
    );
  }

  Widget _wideBody(PbTokens tokens) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: _sidebarWidth, child: _sidebar(tokens)),
        _dragHandle(
          onDrag: (dx) {
            setState(() {
              _sidebarWidth = (_sidebarWidth + dx).clamp(160.0, 320.0);
            });
          },
          onEnd: _savePaneWidths,
        ),
        SizedBox(width: _listWidth, child: _requestList(tokens)),
        _dragHandle(
          onDrag: (dx) {
            setState(() {
              _listWidth = (_listWidth + dx).clamp(220.0, 480.0);
            });
          },
          onEnd: _savePaneWidths,
        ),
        Expanded(child: _detail(tokens)),
      ],
    );
  }

  Widget _narrowBody(PbTokens tokens) {
    if (_narrowDetail && state.openRequest != null) {
      return Column(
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
      );
    }
    return _requestList(tokens);
  }

  Widget _dragHandle({
    required ValueChanged<double> onDrag,
    required VoidCallback onEnd,
  }) {
    final tokens = pbOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: (details) => onDrag(details.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        child: Container(width: 5, color: tokens.hairline),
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
          Icon(Icons.rocket_launch_outlined,
              size: 18, color: tokens.accent),
          const SizedBox(width: spaceSm),
          Text(
            'postBaby',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: tokens.ink,
            ),
          ),
          const SizedBox(width: spaceLg),
          _workspaceSwitcher(tokens),
          const Spacer(),
          InkWell(
            onTap: () => showEnvManager(context, state),
            borderRadius: BorderRadius.circular(radiusSm),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: spaceSm, vertical: spaceXs + 2),
              decoration: BoxDecoration(
                border: Border.all(color: tokens.hairline),
                borderRadius: BorderRadius.circular(radiusSm),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.data_object,
                      size: 14, color: tokens.inkMuted),
                  const SizedBox(width: spaceXs),
                  Text(
                    envName,
                    style: TextStyle(
                        fontSize: 12, color: tokens.inkMuted),
                  ),
                  Icon(Icons.arrow_drop_down,
                      size: 16, color: tokens.inkFaint),
                ],
              ),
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
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onPressed: () => showSettings(context, state),
          ),
        ],
      ),
    );
  }

  Widget _workspaceSwitcher(PbTokens tokens) {
    final current =
        state.workspaces.where((w) => w.id == state.workspaceId);
    return DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: current.isEmpty ? null : current.first.id,
        hint: Text('工作空间',
            style: TextStyle(fontSize: 13, color: tokens.inkMuted)),
        isDense: true,
        borderRadius: BorderRadius.circular(radiusSm),
        dropdownColor: tokens.surface,
        style: TextStyle(fontSize: 13, color: tokens.ink),
        items: [
          for (final workspace in state.workspaces)
            DropdownMenuItem(
              value: workspace.id,
              child: Text(workspace.name),
            ),
        ],
        onChanged: (id) {
          if (id != null) {
            state.selectWorkspace(id);
          }
        },
      ),
    );
  }

  Widget _sidebar(PbTokens tokens) {
    return Container(
      color: tokens.surfaceAlt,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel('工作空间'),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: spaceSm),
              children: [
                for (final workspace in state.workspaces)
                  _workspaceItem(workspace, tokens),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(spaceSm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final name = await promptText(context,
                        title: '新建工作空间', initial: 'New Workspace');
                    if (name != null && name.isNotEmpty) {
                      await state.createWorkspace(name);
                    }
                  },
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('新建空间',
                      style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(height: spaceXs),
                OutlinedButton.icon(
                  onPressed: _importCollection,
                  icon: const Icon(Icons.file_download_outlined, size: 15),
                  label: const Text('导入 Postman',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _workspaceItem(Workspace workspace, PbTokens tokens) {
    final selected = workspace.id == state.workspaceId;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          onTap: () => state.selectWorkspace(workspace.id),
          borderRadius: BorderRadius.circular(radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: spaceSm, vertical: spaceSm),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 16,
                  margin: const EdgeInsets.only(right: spaceSm),
                  decoration: BoxDecoration(
                    color: selected ? tokens.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: Text(
                    workspace.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: selected
                          ? tokens.accentText
                          : tokens.ink,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_horiz,
                      size: 16, color: tokens.inkFaint),
                  splashRadius: 14,
                  padding: EdgeInsets.zero,
                  color: tokens.surface,
                  onSelected: (action) async {
                    switch (action) {
                      case 'rename':
                        final name = await promptText(context,
                            title: '重命名工作空间',
                            initial: workspace.name);
                        if (name != null && name.isNotEmpty) {
                          await state.renameWorkspace(workspace.id, name);
                        }
                      case 'delete':
                        final ok = await confirmDanger(context,
                            title: '删除工作空间',
                            message:
                                '删除「${workspace.name}」及其全部集合、请求、环境？删除会同步到其它设备。');
                        if (ok) {
                          await state.deleteWorkspace(workspace.id);
                        }
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                        value: 'rename',
                        child: Text('重命名',
                            style: TextStyle(fontSize: 12.5))),
                    PopupMenuItem(
                        value: 'delete',
                        child: Text('删除',
                            style: TextStyle(
                                fontSize: 12.5, color: tokens.danger))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _requestList(PbTokens tokens) {
    return Container(
      color: tokens.surface,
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
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.inkMuted)),
                const Spacer(),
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
          const HairlineDivider(),
          Expanded(
            child: state.collections.isEmpty
                ? Center(
                    child: Text('还没有集合',
                        style: TextStyle(
                            color: tokens.inkFaint, fontSize: 13)),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: spaceMd),
                    children: [
                      for (final collection in state.collections)
                        _collectionSection(collection, tokens),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _collectionSection(Collection collection, PbTokens tokens) {
    final items = state.requests
        .where((r) => r.collectionId == collection.id)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceXs, 0),
          child: Row(
            children: [
              Icon(Icons.folder_outlined,
                  size: 14, color: tokens.inkFaint),
              const SizedBox(width: spaceXs),
              Expanded(
                child: Text(
                  collection.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkMuted,
                  ),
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
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz,
                    size: 15, color: tokens.inkFaint),
                splashRadius: 14,
                padding: EdgeInsets.zero,
                color: tokens.surface,
                onSelected: (action) async {
                  switch (action) {
                    case 'rename':
                      final name = await promptText(context,
                          title: '重命名集合', initial: collection.name);
                      if (name != null && name.isNotEmpty) {
                        await state.renameCollection(collection.id, name);
                      }
                    case 'export':
                      await _exportCollection(collection);
                    case 'publish':
                      if (context.mounted) {
                        await showPublishDialog(context, state, collection);
                      }
                    case 'delete':
                      final ok = await confirmDanger(context,
                          title: '删除集合',
                          message:
                              '删除「${collection.name}」及其 ${items.length} 个请求？删除会同步到其它设备。');
                      if (ok) {
                        await state.deleteCollection(collection.id);
                      }
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                      value: 'rename',
                      child:
                          Text('重命名', style: TextStyle(fontSize: 12.5))),
                  const PopupMenuItem(
                      value: 'export',
                      child: Text('导出 Postman JSON',
                          style: TextStyle(fontSize: 12.5))),
                  const PopupMenuItem(
                      value: 'publish',
                      child:
                          Text('发布文档', style: TextStyle(fontSize: 12.5))),
                  PopupMenuItem(
                      value: 'delete',
                      child: Text('删除',
                          style: TextStyle(
                              fontSize: 12.5, color: tokens.danger))),
                ],
              ),
            ],
          ),
        ),
        for (final request in items) _requestItem(request, tokens),
      ],
    );
  }

  Widget _requestItem(Request request, PbTokens tokens) {
    final selected = request.id == state.requestId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceSm, 0, spaceSm, 2),
      child: Material(
        color: selected ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(radiusSm),
        child: InkWell(
          onTap: () {
            state.selectRequest(request.id);
            setState(() => _narrowDetail = true);
          },
          borderRadius: BorderRadius.circular(radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: spaceSm, vertical: spaceSm - 1),
            child: Row(
              children: [
                SizedBox(
                  width: 42,
                  child: MethodBadge(request.method, compact: true),
                ),
                Expanded(
                  child: Text(
                    request.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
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
  }

  Widget _detail(PbTokens tokens) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final editorHeight =
            (constraints.maxHeight * _editorRatio).clamp(160.0, constraints.maxHeight - 120.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: editorHeight,
              child: RequestEditor(state: state),
            ),
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragUpdate: (details) {
                setState(() {
                  _editorRatio = ((_editorRatio *
                                  constraints.maxHeight +
                              details.delta.dy) /
                          constraints.maxHeight)
                      .clamp(0.25, 0.8);
                });
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeRow,
                child: Container(height: 5, color: tokens.hairline),
              ),
            ),
            Expanded(child: ResponseViewer(state: state)),
          ],
        );
      },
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
          fontSize: 12.5,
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