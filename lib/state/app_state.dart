import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:uuid/uuid.dart';

import '../data/app_db.dart';
import '../grpc/grpc_runner.dart';
import '../grpc/proto_schema.dart';
import '../grpc/proto_set.dart';
import '../grpc/reflection_client.dart';
import '../http/request_runner.dart';
import '../http/variable_resolver.dart';
import '../postman/postman_codec.dart';
import '../publish/docs_auto_sync.dart';
import '../snippet/snippet_gen.dart';
import '../sync/sync_engine.dart';
import 'manage_server.dart';

class AppState extends ChangeNotifier {
  AppState(this.db, this.sync) {
    docsAutoSync = DocsAutoSync(db);
    sync.addListener(_onSyncChanged);
    addListener(_scheduleDocsAutoSync);
  }

  final AppDb db;
  final SyncEngine sync;
  late final DocsAutoSync docsAutoSync;
  late final ManageServer manageApi = ManageServer(this);
  final RequestRunner runner = RequestRunner();
  final GrpcRunner grpcRunner = GrpcRunner();

  List<Workspace> workspaces = [];
  List<Collection> collections = [];
  List<Request> requests = [];
  List<Environment> environments = [];
  List<KvEntry> globals = [];
  List<HeaderPreset> headerPresets = [];
  Set<String> collapsedCollections = {};
  Set<String> collapsedFolders = {};

  String? workspaceId;
  String? collectionId;
  String? requestId;
  String? activeEnvId;
  Request? openRequest;
  String? docCollectionId;
  List<String> docFolderPath = const [];
  String docName = '';
  String docDescription = '';
  bool docDirty = false;
  HttpResult? lastResult;
  GrpcResult? lastGrpcResult;
  PreparedRequest? lastPrepared;
  bool sending = false;
  bool _cancelRequested = false;
  ThemeMode themeMode = ThemeMode.system;
  bool autoSave = true;
  bool requestDirty = false;
  bool snippetOpen = true;
  bool snippetCollapsed = false;
  String snippetLang = 'curl';
  String? toast;

  Timer? _saveTimer;
  Timer? _docSaveTimer;
  Timer? _toastTimer;
  bool _initialized = false;

  bool get docOpen => docCollectionId != null;

  bool get docIsFolder => docFolderPath.isNotEmpty;

  Future<void> init() async {
    final mode = await db.setting(AppDb.themeModeKey);
    themeMode = switch (mode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    autoSave =
        await db.setting(AppDb.autoSaveKey, fallback: 'true') != 'false';
    snippetOpen =
        await db.setting(AppDb.snippetOpenKey, fallback: 'true') != 'false';
    snippetCollapsed =
        await db.setting(AppDb.snippetCollapsedKey, fallback: 'false') == 'true';
    final lang = await db.setting(AppDb.snippetLangKey, fallback: 'curl');
    snippetLang = snippetLanguageById(lang) == null ? 'curl' : lang;
    final purged = await db.purgeHistory();
    if (purged > 0) {
      developer.log('done, 启动清理过期历史, purged: $purged');
    }
    workspaces = await db.workspacesOrdered();
    if (workspaces.isEmpty) {
      final id = await db.createWorkspace('My Workspace');
      await db.createCollection(id, 'Sample Collection');
      workspaces = await db.workspacesOrdered();
      developer.log('hit, 首次启动创建默认工作空间与集合');
    }
    final remembered = await db.setting(AppDb.lastWorkspaceKey);
    workspaceId = workspaces.any((w) => w.id == remembered)
        ? remembered
        : workspaces.first.id;
    await _loadWorkspace();
    _initialized = true;
    notifyListeners();
    developer.log(
        'done, 应用状态就绪, workspaces: ${workspaces.length}, workspaceId: $workspaceId');
    unawaited(sync.requestSync('startup'));
  }

  void _onSyncChanged() {
    if (!sync.syncing) {
      unawaited(refreshAfterSync());
      docsAutoSync.schedule('syncSettled', immediate: true);
    }
  }

  void _scheduleDocsAutoSync() {
    docsAutoSync.schedule('localChange');
  }

  Future<void> refreshAfterSync() async {
    if (!_initialized) {
      return;
    }
    workspaces = await db.workspacesOrdered();
    if (workspaceId == null ||
        !workspaces.any((w) => w.id == workspaceId)) {
      workspaceId = workspaces.isEmpty ? null : workspaces.first.id;
      collectionId = null;
      requestId = null;
      openRequest = null;
    }
    final openId = requestId;
    final keptResult = lastResult;
    final keptGrpcResult = lastGrpcResult;
    final keptPrepared = lastPrepared;
    await _loadWorkspace();
    if (requestId != null && requestId == openId) {
      lastResult = keptResult;
      lastGrpcResult = keptGrpcResult;
      lastPrepared = keptPrepared;
      if (keptResult != null || keptGrpcResult != null) {
        developer.log('hit, 同步刷新保留当前响应, requestId: $requestId');
      }
    }
    if (requestId != null) {
      final current = requests.where((r) => r.id == requestId).toList();
      if (current.isEmpty) {
        requestId = null;
        openRequest = null;
        requestDirty = false;
      } else if (openRequest != null &&
          current.first.updateAt != openRequest!.updateAt) {
        if (_hasPendingRequestEdit) {
          developer.log(
              'skip, 打开中的请求有未落盘修改, 不被远端版本覆盖, requestId: $requestId, requestDirty: $requestDirty, saveTimerActive: ${_saveTimer?.isActive ?? false}');
        } else {
          openRequest = current.first;
          developer.log(
              'hit, 打开中的请求被同步更新已刷新, requestId: $requestId');
        }
      }
    }
    notifyListeners();
  }

  Future<void> _loadWorkspace() async {
    final id = workspaceId;
    if (id == null) {
      collections = [];
      requests = [];
      environments = [];
      headerPresets = [];
      collapsedCollections = {};
      collapsedFolders = {};
      requestDirty = false;
      _clearDoc();
      return;
    }
    collections = await db.collectionsOf(id);
    requests = [
      for (final collection in collections)
        ...await db.requestsOf(collection.id),
    ];
    final allSettings = await db.settingsMap();
    collapsedCollections = {
      for (final collection in collections)
        if (allSettings[
                '${AppDb.collapsedCollectionKeyPrefix}${collection.id}'] !=
            'false')
          collection.id,
    };
    final folders = <String>{};
    for (final request in requests) {
      final path = KvEntry.decodeFolderPath(request.folderPath);
      for (var depth = 1; depth <= path.length; depth++) {
        final key =
            '${request.collectionId}/${path.sublist(0, depth).join('/')}';
        if (allSettings['${AppDb.collapsedFolderKeyPrefix}$key'] != 'false') {
          folders.add(key);
        }
      }
    }
    collapsedFolders = folders;
    developer.log(
        'done, 折叠状态已加载, 折叠集合: ${collapsedCollections.length}/${collections.length}, 折叠文件夹: ${collapsedFolders.length}');
    environments = await db.environmentsOf(id);
    globals = await db.globalVars();
    headerPresets = HeaderPresets.decode(
        await db.setting('${AppDb.headerPresetsKeyPrefix}$id'));
    final rememberedEnv =
        await db.setting('${AppDb.activeEnvKeyPrefix}$id');
    activeEnvId = environments.any((e) => e.id == rememberedEnv)
        ? rememberedEnv
        : null;
    final rememberedRequest =
        await db.setting('${AppDb.lastRequestKeyPrefix}$id');
    if (_reloadDocDraft()) {
      collectionId = docCollectionId;
      requestId = null;
      openRequest = null;
      requestDirty = false;
    } else if (requests.any((r) => r.id == rememberedRequest)) {
      collectionId =
          requests.firstWhere((r) => r.id == rememberedRequest).collectionId;
      requestId = rememberedRequest;
      final index = requests.indexWhere((r) => r.id == rememberedRequest);
      if (_hasPendingRequestEdit &&
          openRequest != null &&
          openRequest!.id == rememberedRequest) {
        requests[index] = openRequest!;
        developer.log(
            'skip, 重载工作空间保留未落盘修改, requestId: $rememberedRequest, requestDirty: $requestDirty, saveTimerActive: ${_saveTimer?.isActive ?? false}');
      } else {
        openRequest = requests[index];
        requestDirty = false;
      }
    } else {
      collectionId = collections.isEmpty ? null : collections.first.id;
      requestId = null;
      openRequest = null;
      requestDirty = false;
    }
    lastResult = null;
    lastPrepared = null;
  }

  Future<void> selectWorkspace(String id) async {
    if (workspaceId == id) {
      return;
    }
    await flushPendingSave();
    _clearDoc();
    workspaceId = id;
    await db.setSetting(AppDb.lastWorkspaceKey, id);
    await _loadWorkspace();
    notifyListeners();
    developer.log('done, 切换工作空间, workspaceId: $id');
  }

  void selectRequest(String id) {
    final target = requests.where((r) => r.id == id).toList();
    if (target.isEmpty) {
      return;
    }
    flushPendingSave();
    _clearDoc();
    collectionId = target.first.collectionId;
    requestId = id;
    openRequest = target.first;
    lastResult = null;
    lastPrepared = null;
    final ws = workspaceId;
    if (ws != null) {
      unawaited(
          db.setSetting('${AppDb.lastRequestKeyPrefix}$ws', id));
    }
    notifyListeners();
  }

  void updateOpenRequest(Request next) {
    openRequest = next;
    final index = requests.indexWhere((r) => r.id == next.id);
    if (index >= 0) {
      requests[index] = next;
    }
    _saveTimer?.cancel();
    if (autoSave) {
      _saveTimer = Timer(const Duration(milliseconds: 500), () async {
        await saveOpenRequestNow();
      });
    } else {
      if (!requestDirty) {
        developer.log('hit, 手动保存模式产生未保存修改, requestId: ${next.id}');
      }
      requestDirty = true;
    }
    notifyListeners();
  }

  Future<void> saveOpenRequestNow() async {
    _saveTimer?.cancel();
    final current = openRequest;
    if (current == null) {
      return;
    }
    requestDirty = false;
    final stored = current.copyWith(updateAt: db.clock());
    openRequest = stored;
    final index = requests.indexWhere((r) => r.id == stored.id);
    if (index >= 0) {
      requests[index] = stored;
    }
    await db.saveRequest(stored);
    notifyListeners();
    unawaited(sync.requestSync('requestSaved'));
  }

  bool get _hasPendingRequestEdit =>
      requestDirty || (_saveTimer?.isActive ?? false);

  Future<void> flushPendingSave() async {
    if ((_saveTimer?.isActive ?? false) || requestDirty) {
      await saveOpenRequestNow();
    }
    if ((_docSaveTimer?.isActive ?? false) || docDirty) {
      await saveDocNow();
    }
  }

  Future<void> setAutoSave(bool enabled) async {
    autoSave = enabled;
    await db.setSetting(AppDb.autoSaveKey, enabled ? 'true' : 'false');
    if (enabled) {
      await flushPendingSave();
    } else {
      if (_saveTimer?.isActive ?? false) {
        _saveTimer?.cancel();
        requestDirty = true;
        developer.log(
            'hit, 关闭自动保存时防抖未落盘, 转为未保存修改, requestId: $requestId');
      }
      if (_docSaveTimer?.isActive ?? false) {
        _docSaveTimer?.cancel();
        docDirty = true;
        developer.log(
            'hit, 关闭自动保存时说明防抖未落盘, 转为未保存修改, collectionId: $docCollectionId');
      }
    }
    notifyListeners();
    developer.log('done, 自动保存开关已切换, autoSave: $enabled');
  }

  void _clearDoc() {
    _docSaveTimer?.cancel();
    docCollectionId = null;
    docFolderPath = const [];
    docName = '';
    docDescription = '';
    docDirty = false;
  }

  bool _docFolderExists() {
    final id = docCollectionId;
    if (id == null || docFolderPath.isEmpty) {
      return false;
    }
    final prefix = FolderDocs.keyOf(docFolderPath);
    for (final r in requests) {
      if (r.collectionId != id) {
        continue;
      }
      final key = FolderDocs.keyOf(KvEntry.decodeFolderPath(r.folderPath));
      if (key == prefix || key.startsWith('$prefix/')) {
        return true;
      }
    }
    return false;
  }

  String _docDescriptionOf(Collection collection) => docIsFolder
      ? FolderDocs.decode(collection.folderDocs)[
              FolderDocs.keyOf(docFolderPath)] ??
          ''
      : collection.description;

  bool _reloadDocDraft() {
    final id = docCollectionId;
    if (id == null) {
      return false;
    }
    final found = collections.where((c) => c.id == id).toList();
    if (found.isEmpty || (docIsFolder && !_docFolderExists())) {
      developer.log(
          'skip, 说明页目标已不存在已关闭, collectionId: $id, folder: ${FolderDocs.keyOf(docFolderPath)}');
      _clearDoc();
      return false;
    }
    if (!docDirty) {
      docName = docIsFolder ? docFolderPath.last : found.first.name;
      docDescription = _docDescriptionOf(found.first);
    } else {
      developer.log(
          'skip, 说明页有未保存修改不被重载覆盖, collectionId: $id');
    }
    return true;
  }

  Future<void> openDoc(String collectionId,
      [List<String> folderPath = const []]) async {
    await flushPendingSave();
    final row = await db.collectionById(collectionId);
    if (row == null) {
      developer.log('skip, 集合不存在无法打开说明页, collectionId: $collectionId');
      return;
    }
    _clearDoc();
    docCollectionId = collectionId;
    docFolderPath = List.of(folderPath);
    if (docIsFolder && !_docFolderExists()) {
      developer.log(
          'skip, 文件夹不存在无法打开说明页, collectionId: $collectionId, folder: ${FolderDocs.keyOf(docFolderPath)}');
      _clearDoc();
      return;
    }
    docName = docIsFolder ? docFolderPath.last : row.name;
    docDescription = _docDescriptionOf(row);
    this.collectionId = collectionId;
    requestId = null;
    openRequest = null;
    requestDirty = false;
    lastResult = null;
    lastGrpcResult = null;
    lastPrepared = null;
    notifyListeners();
    developer.log(
        'done, 打开说明编辑页, collectionId: $collectionId, folder: ${FolderDocs.keyOf(docFolderPath)}');
  }

  void updateDoc({String? name, String? description}) {
    if (docCollectionId == null) {
      return;
    }
    if (name != null) {
      docName = name;
    }
    if (description != null) {
      docDescription = description;
    }
    _docSaveTimer?.cancel();
    if (autoSave) {
      _docSaveTimer = Timer(const Duration(milliseconds: 500), () async {
        await saveDocNow();
      });
    } else {
      if (!docDirty) {
        developer.log(
            'hit, 手动保存模式产生未保存说明修改, collectionId: $docCollectionId');
      }
      docDirty = true;
    }
    notifyListeners();
  }

  Future<void> saveDocNow() async {
    _docSaveTimer?.cancel();
    final id = docCollectionId;
    if (id == null) {
      return;
    }
    final path = List<String>.of(docFolderPath);
    final isFolder = path.isNotEmpty;
    final nameDraft = docName.trim();
    final description = docDescription;
    final found = collections.where((c) => c.id == id).toList();
    if (found.isEmpty) {
      developer.log('skip, 集合已删除放弃说明保存, collectionId: $id');
      _clearDoc();
      notifyListeners();
      return;
    }
    docDirty = false;
    var renamed = false;
    var effectivePath = path;
    var effectiveName = nameDraft;
    if (isFolder) {
      if (nameDraft != path.last) {
        renamed = await db.renameFolder(id, path, nameDraft);
        if (renamed) {
          effectivePath = [...path.sublist(0, path.length - 1), nameDraft];
        } else {
          effectiveName = path.last;
          showToast('文件夹名已存在或含非法字符');
        }
      }
      await db.updateFolderDoc(id, effectivePath, description);
    } else {
      effectiveName = nameDraft.isEmpty ? found.first.name : nameDraft;
      await db.updateCollectionMeta(id, effectiveName, description);
    }
    if (docCollectionId == id &&
        listEquals(docFolderPath, path) &&
        !docDirty) {
      docFolderPath = effectivePath;
      docName = effectiveName;
    }
    final ws = workspaceId;
    if (docCollectionId == id && renamed) {
      await _loadWorkspace();
    } else if (ws != null) {
      collections = await db.collectionsOf(ws);
      if (renamed) {
        requests = [
          for (final collection in collections)
            ...await db.requestsOf(collection.id),
        ];
        final openId = requestId;
        final current = openId == null
            ? <Request>[]
            : requests.where((r) => r.id == openId).toList();
        if (current.isNotEmpty) {
          if (requestDirty &&
              openRequest != null &&
              openRequest!.id == openId) {
            openRequest =
                openRequest!.copyWith(folderPath: current.first.folderPath);
          } else {
            openRequest = current.first;
          }
        }
      }
    }
    notifyListeners();
    unawaited(sync.requestSync('collectionDocSaved'));
    developer.log(
        'done, 说明已保存, collectionId: $id, folder: ${FolderDocs.keyOf(effectivePath)}, renamed: $renamed, length: ${description.length}');
  }

  static const _uuid = Uuid();

  List<RequestExample> openRequestExamples() {
    final current = openRequest;
    return current == null
        ? []
        : RequestExample.listFromJson(current.examples);
  }

  Future<void> _storeExamples(List<RequestExample> next) async {
    await flushPendingSave();
    final current = openRequest;
    if (current == null) {
      return;
    }
    openRequest =
        current.copyWith(examples: RequestExample.listToJson(next));
    await saveOpenRequestNow();
  }

  Future<void> saveResponseExample(String name) async {
    final current = openRequest;
    if (current == null) {
      return;
    }
    final list = RequestExample.listFromJson(current.examples);
    if (list.length >= RequestExample.maxPerRequest) {
      developer.log(
          'skip, 示例已达上限拒绝保存, requestId: ${current.id}, count: ${list.length}, max: ${RequestExample.maxPerRequest}');
      showToast('示例最多 ${RequestExample.maxPerRequest} 条，请先删除旧示例');
      return;
    }
    final now = db.clock();
    RequestExample example;
    if (current.method == 'GRPC') {
      final grpc = lastGrpcResult;
      if (grpc == null || !grpc.ok) {
        developer.log('skip, 没有成功的 gRPC 响应可存示例, requestId: ${current.id}');
        return;
      }
      example = RequestExample(
        id: _uuid.v4(),
        name: name,
        status: grpc.code,
        statusText: grpc.codeName,
        headers: [
          for (final h in grpc.headers) {'key': h.key, 'value': h.value},
        ],
        body: grpc.messagesText,
        createAt: now,
        updateAt: now,
      );
    } else {
      final result = lastResult;
      if (result == null || !result.ok) {
        developer.log('skip, 没有成功的响应可存示例, requestId: ${current.id}');
        return;
      }
      example = RequestExample(
        id: _uuid.v4(),
        name: name,
        status: result.status,
        statusText: result.statusText,
        headers: [
          for (final h in result.headers) {'key': h.key, 'value': h.value},
        ],
        body: result.bodyText,
        createAt: now,
        updateAt: now,
      );
    }
    await _storeExamples([...list, example]);
    developer.log(
        'done, 响应已存为示例, requestId: ${current.id}, exampleId: ${example.id}, name: $name, status: ${example.status}');
    showToast('已存为示例「$name」');
  }

  Future<void> renameResponseExample(String exampleId, String name) async {
    final list = openRequestExamples();
    final index = list.indexWhere((e) => e.id == exampleId);
    if (index < 0) {
      developer.log('skip, 示例不存在无法重命名, exampleId: $exampleId');
      return;
    }
    list[index] = list[index].copyWith(name: name, updateAt: db.clock());
    await _storeExamples(list);
    developer.log('done, 示例已重命名, exampleId: $exampleId, name: $name');
  }

  Future<void> editResponseExampleBody(String exampleId, String body) async {
    final list = openRequestExamples();
    final index = list.indexWhere((e) => e.id == exampleId);
    if (index < 0) {
      developer.log('skip, 示例不存在无法编辑, exampleId: $exampleId');
      return;
    }
    if (list[index].body == body) {
      developer.log('skip, 示例 body 无变化不保存, exampleId: $exampleId');
      return;
    }
    list[index] = list[index].copyWith(body: body, updateAt: db.clock());
    await _storeExamples(list);
    developer.log(
        'done, 示例 body 已编辑, exampleId: $exampleId, length: ${body.length}');
  }

  Future<void> deleteResponseExample(String exampleId) async {
    final list = openRequestExamples();
    final next = list.where((e) => e.id != exampleId).toList();
    if (next.length == list.length) {
      developer.log('skip, 示例不存在无需删除, exampleId: $exampleId');
      return;
    }
    await _storeExamples(next);
    developer.log('done, 示例已删除, exampleId: $exampleId');
  }

  Future<void> createWorkspace(String name) async {
    final id = await db.createWorkspace(name);
    final colId = await db.createCollection(id, 'New Collection');
    await db.setSetting(
        '${AppDb.collapsedCollectionKeyPrefix}$colId', 'false');
    workspaces = await db.workspacesOrdered();
    await selectWorkspace(id);
    unawaited(sync.requestSync('workspaceCreated'));
  }

  Future<void> renameWorkspace(String id, String name) async {
    await db.renameWorkspace(id, name);
    workspaces = await db.workspacesOrdered();
    notifyListeners();
    unawaited(sync.requestSync('workspaceRenamed'));
  }

  Future<void> deleteWorkspace(String id) async {
    await db.deleteWorkspace(id);
    workspaces = await db.workspacesOrdered();
    if (workspaceId == id) {
      workspaceId = workspaces.isEmpty ? null : workspaces.first.id;
      await _loadWorkspace();
    }
    notifyListeners();
    unawaited(sync.requestSync('workspaceDeleted'));
  }

  Future<void> createCollection(String name) async {
    final ws = workspaceId;
    if (ws == null) {
      return;
    }
    final id = await db.createCollection(ws, name);
    await db.setSetting(
        '${AppDb.collapsedCollectionKeyPrefix}$id', 'false');
    collections = await db.collectionsOf(ws);
    collectionId = id;
    notifyListeners();
    unawaited(sync.requestSync('collectionCreated'));
  }

  Future<void> renameCollection(String id, String name) async {
    final existing = collections.where((c) => c.id == id).toList();
    await db.updateCollectionMeta(
        id, name, existing.isEmpty ? '' : existing.first.description);
    final ws = workspaceId;
    if (ws != null) {
      collections = await db.collectionsOf(ws);
    }
    notifyListeners();
    unawaited(sync.requestSync('collectionRenamed'));
  }

  Future<void> toggleCollectionCollapsed(String id) async {
    final collapsed = !collapsedCollections.contains(id);
    if (collapsed) {
      collapsedCollections.add(id);
    } else {
      collapsedCollections.remove(id);
    }
    await db.setSetting('${AppDb.collapsedCollectionKeyPrefix}$id',
        collapsed ? 'true' : 'false');
    notifyListeners();
    developer.log('done, 集合折叠切换, id: $id, collapsed: $collapsed');
  }

  Future<void> toggleFolderCollapsed(String key) async {
    final collapsed = !collapsedFolders.contains(key);
    if (collapsed) {
      collapsedFolders.add(key);
    } else {
      collapsedFolders.remove(key);
    }
    await db.setSetting('${AppDb.collapsedFolderKeyPrefix}$key',
        collapsed ? 'true' : 'false');
    notifyListeners();
    developer.log('done, 文件夹折叠切换, key: $key, collapsed: $collapsed');
  }

  Future<void> collapseAllCollections() async {
    final added = [
      for (final collection in collections)
        if (!collapsedCollections.contains(collection.id)) collection.id,
    ];
    if (added.isEmpty) {
      developer.log(
          'skip, 折叠所有集合无新增, 集合总数: ${collections.length}');
      return;
    }
    collapsedCollections.addAll(added);
    for (final id in added) {
      await db.setSetting(
          '${AppDb.collapsedCollectionKeyPrefix}$id', 'true');
    }
    notifyListeners();
    developer.log(
        'done, 折叠所有集合, 新折叠数: ${added.length}, 集合总数: ${collections.length}');
  }

  Future<void> moveCollection(String id, {required bool up}) async {
    final index = collections.indexWhere((c) => c.id == id);
    if (index < 0) {
      return;
    }
    await moveCollectionTo(id, index + (up ? -1 : 1));
  }

  Future<void> moveCollectionTo(String id, int target) async {
    final moved = await db.reorderCollection(id, target);
    if (!moved) {
      return;
    }
    final ws = workspaceId;
    if (ws != null) {
      collections = await db.collectionsOf(ws);
    }
    notifyListeners();
    unawaited(sync.requestSync('collectionReordered'));
  }

  Future<void> deleteCollection(String id) async {
    await db.deleteCollection(id);
    final ws = workspaceId;
    if (ws != null) {
      collections = await db.collectionsOf(ws);
      requests = [
        for (final collection in collections)
          ...await db.requestsOf(collection.id),
      ];
    }
    if (collectionId == id) {
      collectionId = collections.isEmpty ? null : collections.first.id;
    }
    if (requestId != null && !requests.any((r) => r.id == requestId)) {
      requestId = null;
      openRequest = null;
    }
    if (docCollectionId == id) {
      _clearDoc();
    }
    notifyListeners();
    unawaited(sync.requestSync('collectionDeleted'));
  }

  Future<void> createRequest(String collectionId, {String name = 'New Request'}) async {
    await flushPendingSave();
    final id = await db.createRequest(collectionId, name: name);
    if (collapsedCollections.remove(collectionId)) {
      await db.setSetting(
          '${AppDb.collapsedCollectionKeyPrefix}$collectionId', 'false');
      developer.log('hit, 新建接口自动展开折叠集合, collectionId: $collectionId');
    }
    final ws = workspaceId;
    if (ws != null) {
      requests = [
        for (final collection in collections)
          ...await db.requestsOf(collection.id),
      ];
    }
    selectRequest(id);
    unawaited(sync.requestSync('requestCreated'));
  }

  Future<void> moveRequest(String id, {required bool up}) async {
    final source = requests.where((r) => r.id == id).toList();
    if (source.isEmpty) {
      return;
    }
    final siblings = requests
        .where((r) => r.collectionId == source.first.collectionId)
        .toList();
    final index = siblings.indexWhere((r) => r.id == id);
    await moveRequestTo(id, index + (up ? -1 : 1));
  }

  Future<void> moveRequestTo(String id, int target) async {
    await flushPendingSave();
    final moved = await db.reorderRequest(id, target);
    if (!moved) {
      return;
    }
    final ws = workspaceId;
    if (ws != null) {
      requests = [
        for (final collection in collections)
          ...await db.requestsOf(collection.id),
      ];
    }
    if (requestId != null) {
      final current = requests.where((r) => r.id == requestId).toList();
      if (current.isNotEmpty) {
        openRequest = current.first;
      }
    }
    notifyListeners();
    unawaited(sync.requestSync('requestReordered'));
  }

  Future<void> deleteRequest(String id) async {
    await db.deleteRequest(id);
    requests.removeWhere((r) => r.id == id);
    if (requestId == id) {
      requestId = null;
      openRequest = null;
      requestDirty = false;
      lastResult = null;
    }
    if (docOpen && docIsFolder && !_docFolderExists()) {
      developer.log(
          'skip, 文件夹随请求删除消失已关闭说明页, folder: ${FolderDocs.keyOf(docFolderPath)}');
      _clearDoc();
    }
    notifyListeners();
    unawaited(sync.requestSync('requestDeleted'));
  }

  Future<void> duplicateRequest(String id) async {
    await flushPendingSave();
    final source = requests.where((r) => r.id == id).toList();
    if (source.isEmpty) {
      return;
    }
    final newId = await db.createRequest(source.first.collectionId,
        name: '${source.first.name} Copy');
    final stored = await db.requestsOf(source.first.collectionId);
    final created = stored.where((r) => r.id == newId).first;
    await db.saveRequest(created.copyWith(
      method: source.first.method,
      url: source.first.url,
      headers: source.first.headers,
      params: source.first.params,
      bodyMode: source.first.bodyMode,
      body: source.first.body,
      description: source.first.description,
      folderPath: source.first.folderPath,
      updateAt: db.clock(),
    ));
    final ws = workspaceId;
    if (ws != null) {
      requests = [
        for (final collection in collections)
          ...await db.requestsOf(collection.id),
      ];
    }
    selectRequest(newId);
    unawaited(sync.requestSync('requestDuplicated'));
  }

  Future<void> setActiveEnv(String? id) async {
    activeEnvId = id;
    final ws = workspaceId;
    if (ws != null) {
      await db.setSetting('${AppDb.activeEnvKeyPrefix}$ws', id ?? '');
    }
    notifyListeners();
    developer.log('done, 切换激活环境, activeEnvId: ${id ?? '无'}');
  }

  Future<void> saveHeaderPresets(List<HeaderPreset> presets) async {
    final ws = workspaceId;
    if (ws == null) {
      return;
    }
    headerPresets = presets;
    await db.setSetting(
        '${AppDb.headerPresetsKeyPrefix}$ws', HeaderPresets.encode(presets));
    notifyListeners();
    developer.log(
        'done, 保存 Header 预设, workspaceId: $ws, count: ${presets.length}');
  }

  void applyHeaderPreset(HeaderPreset preset) {
    final request = openRequest;
    if (request == null) {
      return;
    }
    final headers = KvEntry.listFromJson(request.headers);
    final replaced = headers.any((header) => header.key == preset.key);
    updateOpenRequest(request.copyWith(
        headers: KvEntry.listToJson(HeaderPresets.apply(headers, preset))));
    developer.log(
        'hit, 应用 Header 预设, requestId: ${request.id}, key: ${preset.key}, 覆盖同名: $replaced');
  }

  Future<void> createEnvironment(String name) async {
    final ws = workspaceId;
    if (ws == null) {
      return;
    }
    await db.createEnvironment(ws, name);
    environments = await db.environmentsOf(ws);
    notifyListeners();
    unawaited(sync.requestSync('environmentCreated'));
  }

  Future<void> saveEnvironmentVars(
      String id, String name, List<KvEntry> vars) async {
    await db.saveEnvironment(id, name, vars);
    final ws = workspaceId;
    if (ws != null) {
      environments = await db.environmentsOf(ws);
    }
    notifyListeners();
    unawaited(sync.requestSync('environmentSaved'));
  }

  Future<void> deleteEnvironment(String id) async {
    await db.deleteEnvironment(id);
    final ws = workspaceId;
    if (ws != null) {
      environments = await db.environmentsOf(ws);
    }
    if (activeEnvId == id) {
      await setActiveEnv(null);
    }
    notifyListeners();
    unawaited(sync.requestSync('environmentDeleted'));
  }

  Future<void> saveGlobals(List<KvEntry> vars) async {
    await db.saveGlobalVars(vars);
    globals = vars;
    notifyListeners();
    unawaited(sync.requestSync('globalsSaved'));
  }

  Future<void> restoreHistoryEntry(HistoryEntry entry) async {
    await flushPendingSave();
    await db.restoreHistory(entry);
    await refreshAfterSync();
    if (entry.kind == AppDb.kindRequest &&
        requests.any((r) => r.id == entry.recordId)) {
      selectRequest(entry.recordId);
    }
    showToast(entry.op == AppDb.historyOpDelete
        ? '已恢复「${entry.name}」'
        : '已回滚「${entry.name}」');
    unawaited(sync.requestSync('historyRestored'));
  }

  Map<String, String> effectiveVars() {
    final vars = <String, String>{};
    for (final entry in globals) {
      if (entry.enabled && entry.key.isNotEmpty) {
        vars[entry.key] = entry.value;
      }
    }
    final env = environments.where((e) => e.id == activeEnvId).toList();
    if (env.isNotEmpty) {
      for (final entry in KvEntry.listFromJson(env.first.vars)) {
        if (entry.enabled && entry.key.isNotEmpty) {
          vars[entry.key] = entry.value;
        }
      }
    }
    return vars;
  }

  Future<void> send() async {
    final current = openRequest;
    if (current == null || sending) {
      return;
    }
    if (autoSave) {
      await saveOpenRequestNow();
    } else {
      developer.log('skip, 手动保存模式发送不落盘, requestId: ${current.id}');
    }
    if (current.method == 'GRPC') {
      await _sendGrpc(current);
      return;
    }
    sending = true;
    _cancelRequested = false;
    lastResult = null;
    lastGrpcResult = null;
    notifyListeners();
    final timeoutSec = int.tryParse(await db.setting(
            AppDb.requestTimeoutSecKey,
            fallback: '${AppDb.defaultRequestTimeoutSec}')) ??
        AppDb.defaultRequestTimeoutSec;
    final followRedirects =
        await db.setting(AppDb.followRedirectsKey, fallback: 'true') !=
            'false';
    final prepared = RequestRunner.prepare(
      method: current.method,
      url: current.url,
      headers: _kvMaps(current.headers),
      params: _kvMaps(current.params),
      bodyMode: current.bodyMode,
      body: current.body,
      vars: effectiveVars(),
    );
    lastPrepared = prepared;
    if (prepared.unresolved.isNotEmpty) {
      showToast('未定义变量: ${prepared.unresolved.join(', ')}');
    }
    final result = await runner.run(prepared,
        timeoutSec: timeoutSec,
        followRedirects: followRedirects,
        isCancelled: () => _cancelRequested);
    lastResult = result;
    sending = false;
    notifyListeners();
  }

  Future<void> _sendGrpc(Request current) async {
    sending = true;
    _cancelRequested = false;
    lastResult = null;
    lastGrpcResult = null;
    notifyListeners();
    final timeoutSec = int.tryParse(await db.setting(
            AppDb.requestTimeoutSecKey,
            fallback: '${AppDb.defaultRequestTimeoutSec}')) ??
        AppDb.defaultRequestTimeoutSec;
    final vars = effectiveVars();
    final resolver = VarResolver(vars);
    final stored = GrpcCallConfig.fromRequestBody(current.body);
    final targetRaw =
        current.url.trim().isNotEmpty ? current.url : stored.target;
    final targetResolved = resolver.resolve(targetRaw);
    final messageResolved = resolver.resolve(stored.messageJson);
    final unresolved = {
      ...targetResolved.unresolved,
      ...messageResolved.unresolved,
    };
    if (unresolved.isNotEmpty) {
      showToast('未定义变量: ${unresolved.join(', ')}');
    }
    final config = GrpcCallConfig(
      target: targetResolved.text,
      service: stored.service,
      method: stored.method,
      inputType: stored.inputType,
      outputType: stored.outputType,
      messageJson: messageResolved.text,
      clientStreaming: stored.clientStreaming,
      serverStreaming: stored.serverStreaming,
      schemaSource: stored.schemaSource,
    );
    final metadata = <String, String>{};
    for (final entry in KvEntry.listFromJson(current.headers)) {
      if (entry.enabled && entry.key.isNotEmpty) {
        metadata[entry.key.toLowerCase()] = resolver.resolve(entry.value).text;
      }
    }
    if (config.service.isNotEmpty && config.target.trim().isNotEmpty) {
      ProtoSchema? schema;
      try {
        if (config.schemaSource == 'reflection') {
          schema = await reflectSchema(config.target,
              timeout: Duration(seconds: timeoutSec));
        } else if (workspaceId != null) {
          schema = await ProtoSetStore.parseWorkspaceSchema(db, workspaceId!);
        }
      } catch (e) {
        developer.log('fail, gRPC schema 获取失败, source: ${config.schemaSource}, err: $e');
        lastGrpcResult = GrpcResult(
          ok: false,
          error: 'schema load failed: $e',
        );
        sending = false;
        notifyListeners();
        return;
      }
      lastGrpcResult = await grpcRunner.run(
        config,
        schema,
        metadata: metadata,
        timeoutSec: timeoutSec,
        isCancelled: () => _cancelRequested,
      );
    } else {
      lastGrpcResult = await grpcRunner.run(config, null,
          timeoutSec: timeoutSec);
    }
    sending = false;
    notifyListeners();
  }

  void cancelSend() {
    if (sending) {
      _cancelRequested = true;
      developer.log('recv, 用户请求取消发送');
    }
  }

  static List<Map<String, String>> _kvMaps(String raw) => [
        for (final entry in KvEntry.listFromJson(raw))
          {
            'key': entry.key,
            'value': entry.value,
            'enabled': entry.enabled ? 'true' : 'false',
            'description': entry.description,
          },
      ];

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await db.setSetting(AppDb.themeModeKey, mode.name);
    notifyListeners();
  }

  Future<void> setSnippetOpen(bool open) async {
    snippetOpen = open;
    await db.setSetting(AppDb.snippetOpenKey, open ? 'true' : 'false');
    notifyListeners();
    developer.log('done, 代码示例栏开关已持久化, snippetOpen: $open');
  }

  Future<void> setSnippetCollapsed(bool collapsed) async {
    snippetCollapsed = collapsed;
    await db.setSetting(
        AppDb.snippetCollapsedKey, collapsed ? 'true' : 'false');
    notifyListeners();
    developer.log('done, 代码示例栏折叠已持久化, snippetCollapsed: $collapsed');
  }

  Future<void> setSnippetLang(String id) async {
    if (snippetLanguageById(id) == null) {
      developer.log('skip, 未知代码示例语言不落库, id: $id');
      return;
    }
    snippetLang = id;
    await db.setSetting(AppDb.snippetLangKey, id);
    notifyListeners();
    developer.log('done, 代码示例语言已切换, lang: $id');
  }

  void showToast(String message) {
    toast = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(seconds: 4), () {
      toast = null;
      notifyListeners();
    });
    notifyListeners();
  }

  Future<PostmanImportResult?> importPostmanJson(String raw) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (err) {
      developer.log('fail, 导入内容不是合法 JSON, err: $err');
      showToast('文件不是合法的 JSON');
      return null;
    }
    if (decoded is! Map<String, dynamic>) {
      showToast('无法识别的导入格式');
      return null;
    }
    final now = db.clock();
    final collection = PostmanCodec.importCollection(decoded, now);
    if (collection != null) {
      await db.applyRemoteWorkspace(RemoteWorkspaceFields(
        id: collection.workspace.id,
        name: collection.workspace.name,
        sortKey: collection.workspace.sortKey,
        createAt: now,
        updateAt: now,
      ));
      for (final c in collection.collections) {
        await db.applyRemoteCollection(c.id, c.workspaceId, c.name,
            c.description, c.sortKey, now, now,
            folderDocs: c.folderDocs);
      }
      for (final r in collection.requests) {
        await db.applyRemoteRequest(r);
      }
      for (final e in collection.environments) {
        await db.applyRemoteEnvironment(e.id, e.workspaceId, e.name, e.vars,
            e.sortKey, now, now);
      }
      workspaces = await db.workspacesOrdered();
      await selectWorkspace(collection.workspace.id);
      showToast(
          '已导入 ${collection.requests.length} 个请求${collection.skipped.isEmpty ? '' : '，跳过 ${collection.skipped.length} 项'}');
      unawaited(sync.requestSync('imported'));
      return collection;
    }
    final ws = workspaceId;
    if (ws != null && decoded.containsKey('values')) {
      final env = PostmanCodec.importEnvironment(decoded, ws, now);
      if (env != null) {
        await db.applyRemoteEnvironment(env.id, env.workspaceId, env.name,
            env.vars, env.sortKey, now, now);
        environments = await db.environmentsOf(ws);
        notifyListeners();
        showToast('已导入环境 ${env.name}');
        unawaited(sync.requestSync('environmentImported'));
        return null;
      }
    }
    developer.log('skip, 导入格式无法识别, keys: ${decoded.keys.take(8).toList()}');
    showToast('无法识别的导入格式');
    return null;
  }

  String exportCollectionJson(String collectionId) {
    final collection =
        collections.where((c) => c.id == collectionId).toList();
    if (collection.isEmpty) {
      return '';
    }
    final items =
        requests.where((r) => r.collectionId == collectionId).toList();
    return const JsonEncoder.withIndent('  ')
        .convert(PostmanCodec.exportCollection(collection.first, items));
  }

  String exportEnvironmentJson(String environmentId) {
    final env =
        environments.where((e) => e.id == environmentId).toList();
    if (env.isEmpty) {
      return '';
    }
    return const JsonEncoder.withIndent('  ')
        .convert(PostmanCodec.exportEnvironment(env.first));
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _toastTimer?.cancel();
    docsAutoSync.dispose();
    sync.removeListener(_onSyncChanged);
    unawaited(manageApi.stop());
    runner.close();
    super.dispose();
  }
}