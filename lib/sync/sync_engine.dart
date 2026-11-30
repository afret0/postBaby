import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/app_db.dart';
import 'diff3.dart';
import 'oss_store.dart';
import 'remote_store.dart';
import 'server_store.dart';
import 'sync_manifest.dart';
import 'webdav_store.dart';

class SyncOutcome {
  const SyncOutcome({
    required this.ran,
    this.changedLocal = false,
    this.uploaded = 0,
    this.downloaded = 0,
    this.conflicts = 0,
    this.error,
  });

  final bool ran;
  final bool changedLocal;
  final int uploaded;
  final int downloaded;
  final int conflicts;
  final String? error;

  bool get ok => ran && error == null;
}

class SyncEngine extends ChangeNotifier {
  SyncEngine(this.db, {this.storeOverride});

  final AppDb db;
  final RemoteStore? storeOverride;

  static const manifestFile = 'manifest.json';
  static const _pushConcurrency = 8;

  bool syncing = false;
  bool autoSync = true;
  String? lastError;
  int? lastSyncAt;
  int pollMinutes = 0;
  Set<String> conflictIds = {};

  RemoteStore? _store;
  String? _storeFingerprint;
  Timer? _pollTimer;
  Future<SyncOutcome>? _inFlight;
  bool _disposed = false;
  _CycleStats _stats = _CycleStats();

  Future<void> init() async {
    conflictIds = await db.conflictIds();
    lastSyncAt = int.tryParse(await db.setting(AppDb.syncLastAtKey));
    await reloadConfig();
    developer.log(
        'done, 同步引擎就绪, pollMinutes: $pollMinutes, conflicts: ${conflictIds.length}');
  }

  Future<RemoteStore?> buildStore() async {
    if (storeOverride != null) {
      return storeOverride;
    }
    return _storeFromSettings(await db.settingsMap());
  }

  RemoteStore? _storeFromSettings(Map<String, String> settings) {
    final protocol = settings[AppDb.syncProtocolKey] ?? AppDb.syncProtocolOff;
    if (protocol == AppDb.syncProtocolWebdav) {
      final url = (settings[AppDb.syncWebdavUrlKey] ?? '').trim();
      final user = settings[AppDb.syncWebdavUserKey] ?? '';
      if (url.isEmpty || user.isEmpty) {
        developer.log(
            'skip, WebDAV 配置不完整不建 store, urlEmpty: ${url.isEmpty}, userEmpty: ${user.isEmpty}');
        return null;
      }
      return WebdavStore(
        baseUrl: url,
        username: user,
        password: settings[AppDb.syncWebdavPassKey] ?? '',
        rootPath:
            WebdavStore.normalizeRoot(settings[AppDb.syncWebdavPathKey] ?? ''),
      );
    }
    if (protocol == AppDb.syncProtocolServer) {
      final url = (settings[AppDb.syncServerUrlKey] ?? '').trim();
      final token = settings[AppDb.syncServerTokenKey] ?? '';
      if (url.isEmpty || token.isEmpty) {
        developer.log(
            'skip, 服务端同步配置不完整不建 store, urlEmpty: ${url.isEmpty}, tokenEmpty: ${token.isEmpty}');
        return null;
      }
      return ServerStore(
        baseUrl: ServerStore.normalizeBaseUrl(url),
        token: token,
      );
    }
    if (protocol == AppDb.syncProtocolOss) {
      final endpoint = (settings[AppDb.syncOssEndpointKey] ?? '').trim();
      final bucket = (settings[AppDb.syncOssBucketKey] ?? '').trim();
      final ak = settings[AppDb.syncOssAkKey] ?? '';
      if (endpoint.isEmpty || bucket.isEmpty || ak.isEmpty) {
        developer.log(
            'skip, OSS 配置不完整不建 store, endpointEmpty: ${endpoint.isEmpty}, bucketEmpty: ${bucket.isEmpty}, akEmpty: ${ak.isEmpty}');
        return null;
      }
      return OssStore(
        endpoint: endpoint,
        bucket: bucket,
        accessKeyId: ak,
        accessKeySecret: settings[AppDb.syncOssSkKey] ?? '',
        prefix:
            OssStore.normalizePrefix(settings[AppDb.syncOssPrefixKey] ?? ''),
      );
    }
    return null;
  }

  Future<void> reloadConfig() async {
    autoSync = await db.setting(AppDb.syncAutoKey, fallback: 'true') != 'false';
    final raw = await db.setting(AppDb.syncPollMinutesKey);
    final parsed = int.tryParse(raw) ?? 0;
    if (raw.isNotEmpty && (parsed < 0 || parsed > AppDb.syncPollMinutesMax)) {
      developer.log(
          'skip, 轮询分钟数非法回退关闭, raw: $raw, max: ${AppDb.syncPollMinutesMax}');
    }
    pollMinutes = parsed < 0 || parsed > AppDb.syncPollMinutesMax ? 0 : parsed;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (pollMinutes > 0) {
      _pollTimer = Timer.periodic(Duration(minutes: pollMinutes), (_) {
        developer.log('hit, 定时轮询触发同步, pollMinutes: $pollMinutes');
        requestSync('poll');
      });
      developer.log('done, 定时轮询已启动, pollMinutes: $pollMinutes');
    }
    _store = await buildStore();
    _storeFingerprint = await _fingerprint();
    _safeNotify();
  }

  Future<String> _fingerprint() async {
    const keys = [
      AppDb.syncProtocolKey,
      AppDb.syncAutoKey,
      AppDb.syncServerUrlKey,
      AppDb.syncServerTokenKey,
      AppDb.syncWebdavUrlKey,
      AppDb.syncWebdavUserKey,
      AppDb.syncWebdavPassKey,
      AppDb.syncWebdavPathKey,
      AppDb.syncOssEndpointKey,
      AppDb.syncOssBucketKey,
      AppDb.syncOssAkKey,
      AppDb.syncOssSkKey,
      AppDb.syncOssPrefixKey,
    ];
    final settings = await db.settingsMap();
    return [for (final key in keys) settings[key] ?? ''].join('|');
  }

  Future<SyncOutcome> requestSync(String reason) async {
    if (_disposed) {
      return const SyncOutcome(ran: false);
    }
    if (reason != 'manual' && !autoSync) {
      developer.log('skip, 自动同步已关闭跳过本次触发, reason: $reason');
      return const SyncOutcome(ran: false);
    }
    while (_inFlight != null) {
      developer.log('hit, 同步进行中等待完成后合并执行, reason: $reason');
      await _inFlight;
      if (_disposed) {
        return const SyncOutcome(ran: false);
      }
    }
    final future = _run(reason);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    }
  }

  void _ensureAlive() {
    if (_disposed) {
      throw const _SyncAborted();
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<SyncOutcome> _run(String reason) async {
    var outcome = const SyncOutcome(ran: true);
    var started = false;
    try {
      _ensureAlive();
      if (_store == null) {
        developer.log('skip, 未配置同步远端不执行, reason: $reason');
        return const SyncOutcome(ran: false);
      }
      final fingerprint = await _fingerprint();
      _ensureAlive();
      if (fingerprint != _storeFingerprint) {
        _store = await buildStore();
        _storeFingerprint = fingerprint;
      }
      final store = _store;
      if (store == null) {
        developer.log('skip, 同步配置已失效不执行, reason: $reason');
        return const SyncOutcome(ran: false);
      }
      await store.ensureReady();
      syncing = true;
      started = true;
      lastError = null;
      _stats = _CycleStats();
      _safeNotify();
      developer.log('recv, 同步开始, reason: $reason, remote: ${store.describe}');
      await db.purgeExpiredTombstones();
      _ensureAlive();
      await _syncOnce(store);
      _ensureAlive();
      lastSyncAt = db.clock();
      await db.setSetting(AppDb.syncLastAtKey, '$lastSyncAt');
      outcome = SyncOutcome(
        ran: true,
        changedLocal: _stats.changedLocal,
        uploaded: _stats.uploaded,
        downloaded: _stats.downloaded,
        conflicts: (await db.conflictIds()).length,
      );
      developer.log(
          'done, 同步完成, reason: $reason, changedLocal: ${outcome.changedLocal}, uploaded: ${outcome.uploaded}, downloaded: ${outcome.downloaded}, conflicts: ${outcome.conflicts}');
    } on _SyncAborted {
      developer.log('skip, 引擎已释放中止本轮同步, reason: $reason');
      outcome = const SyncOutcome(ran: false);
    } catch (err) {
      lastError = '$err';
      outcome = SyncOutcome(ran: true, error: '$err');
      developer.log('fail, 同步失败本地数据保持不动, reason: $reason, err: $err');
    } finally {
      if (started) {
        syncing = false;
        if (!_disposed) {
          try {
            conflictIds = await db.conflictIds();
          } catch (err) {
            developer.log('skip, 收尾读取冲突失败忽略, err: $err');
          }
        }
        _safeNotify();
      }
    }
    return outcome;
  }

  Future<void> _syncOnce(RemoteStore store) async {
    final cachedRaw = await db.setting(AppDb.syncManifestCacheKey);
    final cachedEtag = await db.setting(AppDb.syncManifestEtagKey);
    _ensureAlive();
    final read = await store.read(manifestFile,
        ifNoneMatch: cachedRaw.isNotEmpty ? cachedEtag : null);
    SyncManifest remote;
    String? remoteRaw;
    String? remoteEtag;
    if (read.missing) {
      developer.log('hit, 远端无 manifest 视为首次同步只上传不删除');
      remote = SyncManifest();
    } else if (read.notModified) {
      remote = SyncManifest.decode(cachedRaw);
      remoteRaw = cachedRaw;
      remoteEtag = cachedEtag;
      developer.log('hit, manifest 未变更走 304 零正文流量');
    } else {
      remoteRaw = utf8.decode(read.object!.bytes);
      remoteEtag = read.object!.etag;
      remote = SyncManifest.decode(remoteRaw);
    }
    await _pull(store, remote);
    final pushed = await _push(store, remote, remoteRaw);
    if (pushed != null) {
      await db.setSetting(AppDb.syncManifestCacheKey, pushed.raw);
      await db.setSetting(AppDb.syncManifestEtagKey, pushed.etag ?? '');
    } else if (remoteRaw != null) {
      await db.setSetting(AppDb.syncManifestCacheKey, remoteRaw);
      await db.setSetting(AppDb.syncManifestEtagKey, remoteEtag ?? '');
    }
  }

  Map<String, dynamic> _decode(String raw) =>
      jsonDecode(raw) as Map<String, dynamic>;

  Map<String, dynamic> _stripVolatile(Map<String, dynamic> json) =>
      Map<String, dynamic>.from(json)
        ..remove('deviceId')
        ..remove('deviceName');

  bool _samePayload(Map<String, dynamic> a, Map<String, dynamic> b) =>
      jsonEncode(_stripVolatile(a)) == jsonEncode(_stripVolatile(b));

  static const _requestPayloadKeys = [
    'headers',
    'params',
    'bodyMode',
    'body',
    'description',
    'examples',
  ];

  Map<String, dynamic> _stripPayload(Map<String, dynamic> json) {
    final out = Map<String, dynamic>.from(json);
    for (final key in _requestPayloadKeys) {
      out.remove(key);
    }
    return out;
  }

  Map<String, dynamic> _requestPayloadOf(Map<String, dynamic> json) => {
        for (final key in _requestPayloadKeys) key: json[key],
      };

  Map<String, dynamic> _canonicalRequestJson(Map<String, dynamic> json) {
    String str(String key, String fallback) {
      final value = json[key];
      return value is String
          ? value
          : (value == null ? fallback : jsonEncode(value));
    }

    return {
      'id': json['id'],
      'collectionId': json['collectionId'],
      'name': json['name'],
      'method': json['method'],
      'url': json['url'],
      'folderPath': str('folderPath', '[]'),
      if (json['sortKey'] != null) 'sortKey': json['sortKey'],
      'createAt': json['createAt'],
      'updateAt': json['updateAt'],
      'deviceId': json['deviceId'],
      'deviceName': json['deviceName'],
      'headers': str('headers', '[]'),
      'params': str('params', '[]'),
      'bodyMode': str('bodyMode', 'none'),
      'body': str('body', ''),
      'description': str('description', ''),
      'examples': str('examples', '[]'),
    };
  }

  Map<String, dynamic> _workspaceJson(
          Workspace w, String deviceId, String deviceName) =>
      {
        'id': w.id,
        'name': w.name,
        if (w.sortKey != null) 'sortKey': w.sortKey,
        'createAt': w.createAt,
        'updateAt': w.updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  Map<String, dynamic> _collectionJson(
          Collection c, String deviceId, String deviceName) =>
      {
        'id': c.id,
        'workspaceId': c.workspaceId,
        'name': c.name,
        if (c.description.isNotEmpty) 'description': c.description,
        if (c.folderDocs.isNotEmpty && c.folderDocs != '{}')
          'folderDocs': c.folderDocs,
        if (c.sortKey != null) 'sortKey': c.sortKey,
        'createAt': c.createAt,
        'updateAt': c.updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  Map<String, dynamic> _requestMetaJson(
          Request r, String deviceId, String deviceName) =>
      {
        'id': r.id,
        'collectionId': r.collectionId,
        'name': r.name,
        'method': r.method,
        'url': r.url,
        if (r.folderPath != '[]') 'folderPath': r.folderPath,
        if (r.sortKey != null) 'sortKey': r.sortKey,
        'createAt': r.createAt,
        'updateAt': r.updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  Map<String, dynamic> _requestPayloadJson(Request r) => {
        'headers': KvEntry.listFromJson(r.headers),
        'params': KvEntry.listFromJson(r.params),
        'bodyMode': r.bodyMode,
        'body': r.body,
        'description': r.description,
        'examples': RequestExample.listFromJson(r.examples),
      };

  Map<String, dynamic> _requestFullJson(
          Request r, String deviceId, String deviceName) =>
      {
        ..._requestMetaJson(r, deviceId, deviceName),
        'headers': r.headers,
        'params': r.params,
        'bodyMode': r.bodyMode,
        'body': r.body,
        'description': r.description,
        'examples': r.examples,
      };

  Map<String, dynamic> _environmentJson(
          Environment e, String deviceId, String deviceName) =>
      {
        'id': e.id,
        'workspaceId': e.workspaceId,
        'name': e.name,
        'vars': KvEntry.listFromJson(e.vars).map((v) => v.toJson()).toList(),
        if (e.sortKey != null) 'sortKey': e.sortKey,
        'createAt': e.createAt,
        'updateAt': e.updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  Map<String, dynamic> _globalsJson(
          Global g, String deviceId, String deviceName) =>
      {
        'id': g.id,
        'vars': KvEntry.listFromJson(g.vars).map((v) => v.toJson()).toList(),
        'createAt': g.createAt,
        'updateAt': g.updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  Future<String> _deviceName() async {
    final saved = await db.setting(AppDb.syncDeviceNameKey);
    if (saved.isNotEmpty) {
      return saved;
    }
    if (!kIsWeb) {
      try {
        final host = Platform.localHostname;
        if (host.isNotEmpty) {
          return host;
        }
      } catch (err) {
        developer.log('skip, 读取主机名失败用默认设备名, err: $err');
      }
    }
    return '未命名设备';
  }

  Future<void> _pull(RemoteStore store, SyncManifest remote) async {
    final states = await db.syncStateMap();
    final localWorkspaces = {
      for (final w in await db.workspacesOrdered()) w.id: w,
    };
    final localCollections = {
      for (final c in await db.allCollections()) c.id: c,
    };
    final localRequests = {for (final r in await db.allRequests()) r.id: r};
    final localEnvironments = {
      for (final e in await db.allEnvironments()) e.id: e,
    };
    final localGlobals = {for (final g in await db.allGlobals()) g.id: g};
    final localTombstones = {
      for (final t in await db.listTombstones()) t.id: t,
    };
    if (remote.isEmpty &&
        states.isNotEmpty &&
        (localWorkspaces.isNotEmpty ||
            localCollections.isNotEmpty ||
            localRequests.isNotEmpty)) {
      developer.log(
          'skip, 远端 manifest 为空但本地有数据, 保护本地绝不删除只走推送重建, workspaces: ${localWorkspaces.length}, requests: ${localRequests.length}');
      return;
    }
    final deviceId = await db.deviceId();
    final deviceName = await _deviceName();

    for (final tomb in remote.tombstones.values) {
      _ensureAlive();
      if (!AppDb.syncKinds.contains(tomb.kind)) {
        developer.log('skip, 未知墓碑类型忽略, id: ${tomb.id}, kind: ${tomb.kind}');
        continue;
      }
      final state = states[tomb.id];
      final base = state == null ? null : _decode(state.baseJson);
      bool changedSinceBase(int updateAt) =>
          base == null || updateAt > _asInt(base['updateAt']);
      var revived = false;
      switch (tomb.kind) {
        case AppDb.kindWorkspace:
          final local = localWorkspaces[tomb.id];
          if (local != null) {
            final inside = localCollections.values
                .where((c) => c.workspaceId == tomb.id)
                .length;
            if (changedSinceBase(local.updateAt) || inside > 0) {
              revived = true;
            } else {
              await db.applyRemoteHardDelete(tomb.kind, tomb.id);
              localWorkspaces.remove(tomb.id);
              _stats.changedLocal = true;
            }
          }
        case AppDb.kindCollection:
          final local = localCollections[tomb.id];
          if (local != null) {
            final inside = localRequests.values
                .where((r) => r.collectionId == tomb.id)
                .length;
            if (changedSinceBase(local.updateAt) || inside > 0) {
              revived = true;
            } else {
              await db.applyRemoteHardDelete(tomb.kind, tomb.id);
              localCollections.remove(tomb.id);
              _stats.changedLocal = true;
            }
          }
        case AppDb.kindRequest:
          final local = localRequests[tomb.id];
          if (local != null) {
            if (changedSinceBase(local.updateAt)) {
              revived = true;
            } else {
              await db.applyRemoteHardDelete(tomb.kind, tomb.id);
              localRequests.remove(tomb.id);
              _stats.changedLocal = true;
            }
          }
        case AppDb.kindEnvironment:
          final local = localEnvironments[tomb.id];
          if (local != null) {
            if (changedSinceBase(local.updateAt)) {
              revived = true;
            } else {
              await db.applyRemoteHardDelete(tomb.kind, tomb.id);
              localEnvironments.remove(tomb.id);
              _stats.changedLocal = true;
            }
          }
        case AppDb.kindGlobals:
          final local = localGlobals[tomb.id];
          if (local != null) {
            if (changedSinceBase(local.updateAt)) {
              revived = true;
            } else {
              await db.applyRemoteHardDelete(tomb.kind, tomb.id);
              localGlobals.remove(tomb.id);
              _stats.changedLocal = true;
            }
          }
      }
      if (revived) {
        developer.log(
            'hit, 远端已删但本地基线后有改动或非空按本地优先复活, id: ${tomb.id}, kind: ${tomb.kind}, remoteDeletedAt: ${tomb.deletedAt}');
        await db.removeTombstone(tomb.id);
        localTombstones.remove(tomb.id);
        continue;
      }
      final localTomb = localTombstones[tomb.id];
      if (localTomb == null || localTomb.deletedAt < tomb.deletedAt) {
        await db.addTombstoneAt(tomb.id, tomb.kind, tomb.deletedAt);
        localTombstones[tomb.id] =
            Tombstone(id: tomb.id, kind: tomb.kind, deletedAt: tomb.deletedAt);
        _stats.changedLocal = true;
      }
    }

    for (final entry in remote.workspaces.values) {
      _ensureAlive();
      if (remote.tombstones.containsKey(entry.id)) {
        continue;
      }
      final local = localWorkspaces[entry.id];
      final localTomb = localTombstones[entry.id];
      if (localTomb != null && localTomb.deletedAt >= entry.updateAt) {
        continue;
      }
      final remoteJson = entry.toJson();
      final state = states[entry.id];
      if (local == null) {
        await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: entry.id,
          name: entry.name,
          sortKey: entry.sortKey,
          createAt: entry.createAt,
          updateAt: entry.updateAt,
        ));
        await db.setSyncState(entry.id, AppDb.kindWorkspace, remoteJson);
        if (localTomb != null) {
          await db.removeTombstone(entry.id);
        }
        _stats.changedLocal = true;
        continue;
      }
      final localJson = _workspaceJson(local, deviceId, deviceName);
      if (_samePayload(localJson, remoteJson)) {
        if (state == null ||
            !_samePayload(_decode(state.baseJson), localJson)) {
          await db.setSyncState(entry.id, AppDb.kindWorkspace, localJson);
        }
        continue;
      }
      final base = state == null ? null : _decode(state.baseJson);
      final localChanged = base == null || !_samePayload(base, localJson);
      final remoteChanged = base == null || !_samePayload(base, remoteJson);
      if (localChanged && !remoteChanged) {
        continue;
      }
      if (!localChanged ||
          (remoteChanged && entry.updateAt > local.updateAt)) {
        await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: entry.id,
          name: entry.name,
          sortKey: entry.sortKey,
          createAt: entry.createAt,
          updateAt: entry.updateAt,
        ));
        await db.setSyncState(entry.id, AppDb.kindWorkspace, remoteJson);
        _stats.changedLocal = true;
        developer.log(
            'done, 工作空间拉取远端, id: ${entry.id}, localChanged: $localChanged, remoteUpdateAt: ${entry.updateAt}');
        continue;
      }
      developer.log(
          'hit, 工作空间双端改动本地更新时间不早于远端保留本地待推送, id: ${entry.id}, localUpdateAt: ${local.updateAt}, remoteUpdateAt: ${entry.updateAt}');
    }

    for (final entry in remote.collections.values) {
      _ensureAlive();
      if (remote.tombstones.containsKey(entry.id)) {
        continue;
      }
      if (!remote.workspaces.containsKey(entry.workspaceId) &&
          !localWorkspaces.containsKey(entry.workspaceId)) {
        developer.log(
            'skip, 远端集合的工作空间缺失本轮不拉取, id: ${entry.id}, workspaceId: ${entry.workspaceId}');
        continue;
      }
      final local = localCollections[entry.id];
      final localTomb = localTombstones[entry.id];
      if (localTomb != null && localTomb.deletedAt >= entry.updateAt) {
        continue;
      }
      final remoteJson = entry.toJson();
      final state = states[entry.id];
      if (local == null) {
        await db.applyRemoteCollection(
            entry.id,
            entry.workspaceId,
            entry.name,
            entry.description,
            entry.sortKey,
            entry.createAt,
            entry.updateAt,
            folderDocs: entry.folderDocs);
        await db.setSyncState(entry.id, AppDb.kindCollection, remoteJson);
        if (localTomb != null) {
          await db.removeTombstone(entry.id);
        }
        _stats.changedLocal = true;
        continue;
      }
      final localJson = _collectionJson(local, deviceId, deviceName);
      if (_samePayload(localJson, remoteJson)) {
        if (state == null ||
            !_samePayload(_decode(state.baseJson), localJson)) {
          await db.setSyncState(entry.id, AppDb.kindCollection, localJson);
        }
        continue;
      }
      final base = state == null ? null : _decode(state.baseJson);
      final localChanged = base == null || !_samePayload(base, localJson);
      final remoteChanged = base == null || !_samePayload(base, remoteJson);
      if (localChanged && !remoteChanged) {
        continue;
      }
      if (!localChanged ||
          (remoteChanged && entry.updateAt > local.updateAt)) {
        await db.applyRemoteCollection(
            entry.id,
            entry.workspaceId,
            entry.name,
            entry.description,
            entry.sortKey,
            entry.createAt,
            entry.updateAt,
            folderDocs: entry.folderDocs);
        await db.setSyncState(entry.id, AppDb.kindCollection, remoteJson);
        _stats.changedLocal = true;
        developer.log('done, 集合拉取远端, id: ${entry.id}');
        continue;
      }
      developer.log(
          'hit, 集合双端改动保留本地待推送, id: ${entry.id}, localUpdateAt: ${local.updateAt}, remoteUpdateAt: ${entry.updateAt}');
    }

    for (final entry in remote.requests.values) {
      _ensureAlive();
      if (remote.tombstones.containsKey(entry.id)) {
        continue;
      }
      if (!remote.collections.containsKey(entry.collectionId) &&
          !localCollections.containsKey(entry.collectionId)) {
        developer.log(
            'skip, 远端请求的集合缺失本轮不拉取, id: ${entry.id}, collectionId: ${entry.collectionId}');
        continue;
      }
      final local = localRequests[entry.id];
      final localTomb = localTombstones[entry.id];
      if (localTomb != null && localTomb.deletedAt >= entry.updateAt) {
        continue;
      }
      final state = states[entry.id];
      final base = state == null
          ? null
          : _canonicalRequestJson(_decode(state.baseJson));
      final remoteMeta = entry.toJson();
      if (local == null) {
        final payload = await _readRequestPayload(store, entry.id);
        final row = _requestRowFromJson(remoteMeta, payload);
        await db.applyRemoteRequest(row);
        await db.setSyncState(entry.id, AppDb.kindRequest, {
          ...remoteMeta,
          'headers': row.headers,
          'params': row.params,
          'bodyMode': row.bodyMode,
          'body': row.body,
          'description': row.description,
          'examples': row.examples,
        });
        if (localTomb != null) {
          await db.removeTombstone(entry.id);
        }
        _stats.changedLocal = true;
        _stats.downloaded++;
        continue;
      }
      final localMeta = _requestMetaJson(local, deviceId, deviceName);
      final fullLocal =
          _canonicalRequestJson(_requestFullJson(local, deviceId, deviceName));
      if (base != null &&
          _samePayload(_stripPayload(base),
              _stripPayload(_canonicalRequestJson(remoteMeta))) &&
          !_payloadChanged(base, local)) {
        continue;
      }
      final payload = await _readRequestPayload(store, entry.id);
      final remoteRow = _requestRowFromJson(remoteMeta, payload);
      final fullRemote = _canonicalRequestJson({
        ...remoteMeta,
        'headers': remoteRow.headers,
        'params': remoteRow.params,
        'bodyMode': remoteRow.bodyMode,
        'body': remoteRow.body,
        'description': remoteRow.description,
        'examples': remoteRow.examples,
      });
      if (_samePayload(fullLocal, fullRemote)) {
        await db.setSyncState(entry.id, AppDb.kindRequest, fullLocal);
        continue;
      }
      final localChanged = base == null || !_samePayload(base, fullLocal);
      final remoteChanged = base == null || !_samePayload(base, fullRemote);
      if (localChanged && !remoteChanged) {
        continue;
      }
      if (!localChanged) {
        await db.applyRemoteRequest(remoteRow);
        await db.setSyncState(entry.id, AppDb.kindRequest, fullRemote);
        _stats.changedLocal = true;
        _stats.downloaded++;
        developer.log('done, 请求拉取远端更新, id: ${entry.id}');
        continue;
      }
      final merge = diff3Merge(base?['body'] as String? ?? '', local.body,
          remoteRow.body);
      final resolvedMeta =
          entry.updateAt >= local.updateAt ? remoteMeta : localMeta;
      if (!merge.hasConflict) {
        final merged = merge.autoMerged;
        final mergedUpdateAt = db.clock();
        final resolvedRow = entry.updateAt >= local.updateAt
            ? remoteRow
            : local;
        final mergedRow = Request(
          id: entry.id,
          collectionId: resolvedMeta['collectionId'] as String,
          name: resolvedMeta['name'] as String,
          method: resolvedMeta['method'] as String,
          url: resolvedMeta['url'] as String,
          headers: resolvedRow.headers,
          params: resolvedRow.params,
          bodyMode: resolvedRow.bodyMode,
          body: merged,
          description: resolvedRow.description,
          examples: resolvedRow.examples,
          folderPath: resolvedMeta['folderPath'] as String? ?? '[]',
          sortKey: resolvedMeta['sortKey'] as int?,
          createAt: local.createAt,
          updateAt: mergedUpdateAt,
        );
        await db.applyRemoteRequest(mergedRow);
        await db.setSyncState(entry.id, AppDb.kindRequest, fullRemote);
        _stats.changedLocal = true;
        developer.log(
            'done, 请求双端改动 body diff3 自动合并成功待推送, id: ${entry.id}, mergedLength: ${merged.length}');
        continue;
      }
      await db.setConflict(entry.id, {
        'kind': AppDb.kindRequest,
        'remoteMeta': remoteMeta,
        'remotePayload': {
          'headers': remoteRow.headers,
          'params': remoteRow.params,
          'bodyMode': remoteRow.bodyMode,
          'body': remoteRow.body,
          'description': remoteRow.description,
          'examples': remoteRow.examples,
        },
        'localUpdateAt': local.updateAt,
        'segments': [
          for (final segment in merge.segments)
            segment.isConflict
                ? {
                    'conflict': true,
                    'local': segment.local,
                    'remote': segment.remote,
                  }
                : {'conflict': false, 'text': segment.text},
        ],
      });
      _stats.changedLocal = true;
      developer.log(
          'hit, 请求双端改动存在冲突块进入裁决面板, id: ${entry.id}, conflictCount: ${merge.conflictCount}');
    }

    for (final entry in remote.environments.values) {
      _ensureAlive();
      if (remote.tombstones.containsKey(entry.id)) {
        continue;
      }
      if (!remote.workspaces.containsKey(entry.workspaceId) &&
          !localWorkspaces.containsKey(entry.workspaceId)) {
        developer.log(
            'skip, 远端环境的工作空间缺失本轮不拉取, id: ${entry.id}, workspaceId: ${entry.workspaceId}');
        continue;
      }
      await _pullVarsRecord(
        kind: AppDb.kindEnvironment,
        id: entry.id,
        remoteJson: entry.toJson(),
        local: localEnvironments[entry.id],
        localJson: localEnvironments[entry.id] == null
            ? null
            : _environmentJson(
                localEnvironments[entry.id]!, deviceId, deviceName),
        localTomb: localTombstones[entry.id],
        state: states[entry.id],
        apply: (json) => db.applyRemoteEnvironment(
          entry.id,
          json['workspaceId'] as String,
          json['name'] as String,
          jsonEncode(json['vars'] ?? []),
          json['sortKey'] as int?,
          _asInt(json['createAt']),
          _asInt(json['updateAt']),
        ),
      );
    }

    for (final entry in remote.globals.values) {
      _ensureAlive();
      if (remote.tombstones.containsKey(entry.id)) {
        continue;
      }
      await _pullVarsRecord(
        kind: AppDb.kindGlobals,
        id: entry.id,
        remoteJson: entry.toJson(),
        local: localGlobals[entry.id],
        localJson: localGlobals[entry.id] == null
            ? null
            : _globalsJson(localGlobals[entry.id]!, deviceId, deviceName),
        localTomb: localTombstones[entry.id],
        state: states[entry.id],
        apply: (json) => db.applyRemoteGlobals(
          entry.id,
          jsonEncode(json['vars'] ?? []),
          _asInt(json['createAt']),
          _asInt(json['updateAt']),
        ),
      );
    }
  }

  bool _payloadChanged(Map<String, dynamic> base, Request local) =>
      (base['headers'] as String? ?? '[]') != local.headers ||
      (base['params'] as String? ?? '[]') != local.params ||
      (base['bodyMode'] as String? ?? 'none') != local.bodyMode ||
      (base['body'] as String? ?? '') != local.body ||
      (base['description'] as String? ?? '') != local.description ||
      (base['examples'] as String? ?? '[]') != local.examples;

  Request _requestRowFromJson(
      Map<String, dynamic> meta, Map<String, dynamic> payload) {
    String rawList(dynamic value) =>
        value is String ? value : jsonEncode(value ?? []);
    return Request(
      id: meta['id'] as String,
      collectionId: meta['collectionId'] as String,
      name: meta['name'] as String? ?? '',
      method: meta['method'] as String? ?? 'GET',
      url: meta['url'] as String? ?? '',
      headers: rawList(payload['headers']),
      params: rawList(payload['params']),
      bodyMode: payload['bodyMode'] as String? ?? 'none',
      body: payload['body'] as String? ?? '',
      description: payload['description'] as String? ?? '',
      examples: rawList(payload['examples']),
      folderPath: rawList(meta['folderPath']),
      sortKey: meta['sortKey'] as int?,
      createAt: _asInt(meta['createAt']),
      updateAt: _asInt(meta['updateAt']),
    );
  }

  Future<Map<String, dynamic>> _readRequestPayload(
      RemoteStore store, String requestId) async {
    final read = await store.read(requestFileOf(requestId));
    if (read.missing) {
      developer.log('fail, 远端请求 payload 文件缺失按空处理, id: $requestId');
      return {};
    }
    return jsonDecode(utf8.decode(read.object!.bytes))
        as Map<String, dynamic>;
  }

  Future<void> _pullVarsRecord({
    required String kind,
    required String id,
    required Map<String, dynamic> remoteJson,
    required Object? local,
    required Map<String, dynamic>? localJson,
    required Tombstone? localTomb,
    required SyncStateData? state,
    required Future<void> Function(Map<String, dynamic> json) apply,
  }) async {
    final remoteUpdateAt = _asInt(remoteJson['updateAt']);
    if (localTomb != null && localTomb.deletedAt >= remoteUpdateAt) {
      return;
    }
    if (local == null) {
      await apply(remoteJson);
      await db.setSyncState(id, kind, remoteJson);
      if (localTomb != null) {
        await db.removeTombstone(id);
      }
      _stats.changedLocal = true;
      return;
    }
    if (_samePayload(localJson!, remoteJson)) {
      if (state == null ||
          !_samePayload(_decode(state.baseJson), localJson)) {
        await db.setSyncState(id, kind, localJson);
      }
      return;
    }
    final base = state == null ? null : _decode(state.baseJson);
    final localChanged = base == null || !_samePayload(base, localJson);
    final remoteChanged = base == null || !_samePayload(base, remoteJson);
    if (localChanged && !remoteChanged) {
      return;
    }
    final localUpdateAt = _asInt(localJson['updateAt']);
    if (!localChanged ||
        (remoteChanged && remoteUpdateAt > localUpdateAt)) {
      await apply(remoteJson);
      await db.setSyncState(id, kind, remoteJson);
      _stats.changedLocal = true;
      developer.log('done, 变量记录拉取远端, id: $id, kind: $kind');
      return;
    }
    await db.setConflict(id, {
      'kind': kind,
      'localJson': localJson,
      'remoteJson': remoteJson,
      'localUpdateAt': localUpdateAt,
      'remoteUpdateAt': remoteUpdateAt,
    });
    _stats.changedLocal = true;
    developer.log(
        'hit, 变量记录双端改动进入整体裁决面板, id: $id, kind: $kind, localUpdateAt: $localUpdateAt, remoteUpdateAt: $remoteUpdateAt');
  }

  Future<_PushResult?> _push(
      RemoteStore store, SyncManifest remote, String? remoteRaw) async {
    final deviceId = await db.deviceId();
    final deviceName = await _deviceName();
    final states = await db.syncStateMap();
    final conflicts = await db.conflictIds();
    final merged = SyncManifest(
      updatedAt: remote.updatedAt,
      workspaces: {...remote.workspaces},
      collections: {...remote.collections},
      requests: {...remote.requests},
      environments: {...remote.environments},
      globals: {...remote.globals},
      tombstones: {...remote.tombstones},
    );

    for (final w in await db.workspacesOrdered()) {
      _ensureAlive();
      if (conflicts.contains(w.id)) {
        continue;
      }
      final state = states[w.id];
      final localJson = _workspaceJson(w, deviceId, deviceName);
      final existing = merged.workspaces[w.id];
      final baselineMatches =
          state != null && _samePayload(_decode(state.baseJson), localJson);
      if (baselineMatches &&
          existing != null &&
          _samePayload(existing.toJson(), localJson)) {
        continue;
      }
      merged.workspaces[w.id] = RemoteWorkspace.fromJson(localJson);
      merged.tombstones.remove(w.id);
      await db.setSyncState(w.id, AppDb.kindWorkspace, localJson);
    }

    for (final c in await db.allCollections()) {
      _ensureAlive();
      if (conflicts.contains(c.id)) {
        continue;
      }
      final state = states[c.id];
      final localJson = _collectionJson(c, deviceId, deviceName);
      final existing = merged.collections[c.id];
      final baselineMatches =
          state != null && _samePayload(_decode(state.baseJson), localJson);
      if (baselineMatches &&
          existing != null &&
          _samePayload(existing.toJson(), localJson)) {
        continue;
      }
      merged.collections[c.id] = RemoteCollection.fromJson(localJson);
      merged.tombstones.remove(c.id);
      await db.setSyncState(c.id, AppDb.kindCollection, localJson);
    }

    final pendingUploads = <Request>[];
    for (final r in await db.allRequests()) {
      _ensureAlive();
      if (conflicts.contains(r.id)) {
        developer.log('skip, 请求存在未裁决冲突不推送, id: ${r.id}');
        continue;
      }
      final state = states[r.id];
      final localMeta = _requestMetaJson(r, deviceId, deviceName);
      final fullLocal =
          _canonicalRequestJson(_requestFullJson(r, deviceId, deviceName));
      final existing = merged.requests[r.id];
      final remoteMetaJson = existing == null
          ? null
          : _canonicalRequestJson(existing.toJson());
      final baseJson = state == null
          ? null
          : _canonicalRequestJson(_decode(state.baseJson));
      final baselineMatches =
          baseJson != null && _samePayload(baseJson, fullLocal);
      final payloadMatches = baseJson != null &&
          _samePayload(
              _requestPayloadOf(baseJson), _requestPayloadOf(fullLocal));
      final metaMatches = remoteMetaJson != null &&
          _samePayload(remoteMetaJson, _canonicalRequestJson(localMeta));
      final baseMetaMatchesRemote = baseJson != null &&
          remoteMetaJson != null &&
          _samePayload(
              _stripPayload(baseJson), _stripPayload(remoteMetaJson));
      if (baselineMatches && metaMatches) {
        continue;
      }
      merged.requests[r.id] = RemoteRequest.fromJson(localMeta);
      merged.tombstones.remove(r.id);
      if (payloadMatches && baseMetaMatchesRemote) {
        await db.setSyncState(r.id, AppDb.kindRequest, fullLocal);
        developer.log('done, 请求仅元数据变化跳过文件重传, id: ${r.id}');
        continue;
      }
      pendingUploads.add(r);
    }
    if (pendingUploads.isNotEmpty) {
      developer.log(
          'hit, 请求文件并发推送, count: ${pendingUploads.length}, concurrency: $_pushConcurrency');
      var next = 0;
      Future<void> uploadWorker() async {
        while (true) {
          _ensureAlive();
          final index = next++;
          if (index >= pendingUploads.length) {
            return;
          }
          final r = pendingUploads[index];
          await store.write(requestFileOf(r.id),
              Uint8List.fromList(utf8.encode(jsonEncode(_requestPayloadJson(r)))));
          await db.setSyncState(r.id, AppDb.kindRequest,
              _canonicalRequestJson(_requestFullJson(r, deviceId, deviceName)));
          _stats.uploaded++;
          developer.log('done, 请求已推送, id: ${r.id}, name: ${r.name}');
        }
      }

      final workers = pendingUploads.length < _pushConcurrency
          ? pendingUploads.length
          : _pushConcurrency;
      await Future.wait(List.generate(workers, (_) => uploadWorker()));
    }

    for (final e in await db.allEnvironments()) {
      _ensureAlive();
      if (conflicts.contains(e.id)) {
        developer.log('skip, 环境存在未裁决冲突不推送, id: ${e.id}');
        continue;
      }
      final state = states[e.id];
      final localJson = _environmentJson(e, deviceId, deviceName);
      final existing = merged.environments[e.id];
      final baselineMatches =
          state != null && _samePayload(_decode(state.baseJson), localJson);
      if (baselineMatches &&
          existing != null &&
          _samePayload(existing.toJson(), localJson)) {
        continue;
      }
      merged.environments[e.id] = RemoteEnvironment.fromJson(localJson);
      merged.tombstones.remove(e.id);
      await db.setSyncState(e.id, AppDb.kindEnvironment, localJson);
      _stats.uploaded++;
    }

    for (final g in await db.allGlobals()) {
      _ensureAlive();
      if (conflicts.contains(g.id)) {
        developer.log('skip, 全局变量存在未裁决冲突不推送, id: ${g.id}');
        continue;
      }
      final state = states[g.id];
      final localJson = _globalsJson(g, deviceId, deviceName);
      final existing = merged.globals[g.id];
      final baselineMatches =
          state != null && _samePayload(_decode(state.baseJson), localJson);
      if (baselineMatches &&
          existing != null &&
          _samePayload(existing.toJson(), localJson)) {
        continue;
      }
      merged.globals[g.id] = RemoteGlobals.fromJson(localJson);
      merged.tombstones.remove(g.id);
      await db.setSyncState(g.id, AppDb.kindGlobals, localJson);
      _stats.uploaded++;
    }

    final retentionDays = int.tryParse(await db.setting(
            AppDb.tombstoneRetentionDaysKey,
            fallback: '${AppDb.defaultTombstoneRetentionDays}')) ??
        AppDb.defaultTombstoneRetentionDays;
    final tombstoneCutoff = db.clock() - retentionDays * AppDb.msPerDay;
    for (final tomb in await db.listTombstones()) {
      _ensureAlive();
      if (tomb.deletedAt < tombstoneCutoff) {
        continue;
      }
      final existing = merged.tombstones[tomb.id];
      if (existing == null || existing.deletedAt < tomb.deletedAt) {
        merged.tombstones[tomb.id] = RemoteTombstone(
            id: tomb.id, kind: tomb.kind, deletedAt: tomb.deletedAt);
      }
      merged.workspaces.remove(tomb.id);
      merged.collections.remove(tomb.id);
      merged.environments.remove(tomb.id);
      merged.globals.remove(tomb.id);
      if (merged.requests.remove(tomb.id) != null &&
          !remote.tombstones.containsKey(tomb.id)) {
        await store.remove(requestFileOf(tomb.id));
      }
    }
    for (final id in merged.tombstones.keys.toList()) {
      if (merged.workspaces.containsKey(id) ||
          merged.collections.containsKey(id) ||
          merged.requests.containsKey(id) ||
          merged.environments.containsKey(id) ||
          merged.globals.containsKey(id)) {
        merged.tombstones.remove(id);
        await db.removeTombstone(id);
        developer.log('hit, 实体已复活移除远端墓碑, id: $id');
      }
    }

    merged.updatedAt = db.clock();
    final raw = merged.encode();
    if (remoteRaw == null && merged.isEmpty) {
      developer.log('skip, 本地与远端均为空不写 manifest');
      return null;
    }
    if (remoteRaw != null) {
      final previous = SyncManifest.decode(remoteRaw);
      previous.updatedAt = merged.updatedAt;
      if (previous.encode() == raw) {
        developer.log('skip, 本地远端均无变化不写 manifest 零上传流量');
        return null;
      }
    }
    final etag = await store.write(
        manifestFile, Uint8List.fromList(utf8.encode(raw)));
    developer.log(
        'done, manifest 已推送, workspaces: ${merged.workspaces.length}, collections: ${merged.collections.length}, requests: ${merged.requests.length}, environments: ${merged.environments.length}, tombstones: ${merged.tombstones.length}');
    return _PushResult(raw: raw, etag: etag);
  }

  Future<void> resolveConflict(String id,
      {List<bool>? pickLocalBlocks, bool? pickLocal}) async {
    final payload = await db.getConflict(id);
    if (payload == null) {
      developer.log('skip, 冲突已不存在无需裁决, id: $id');
      return;
    }
    final kind = payload['kind'] as String? ?? AppDb.kindRequest;
    if (kind == AppDb.kindRequest) {
      final segments = <Diff3Segment>[];
      for (final raw in (payload['segments'] as List)) {
        final segment = raw as Map<String, dynamic>;
        if (segment['conflict'] == true) {
          segments.add(Diff3Segment.conflict(
              segment['local'] as String? ?? '',
              segment['remote'] as String? ?? ''));
        } else {
          segments.add(Diff3Segment.stable(segment['text'] as String? ?? ''));
        }
      }
      final merged = Diff3Result(segments)
          .mergedWith(pickLocalBlocks ?? List.filled(segments.length, true));
      final remoteMeta = payload['remoteMeta'] as Map<String, dynamic>;
      final remotePayload = payload['remotePayload'] as Map<String, dynamic>;
      final local = await (db.select(db.requests)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (local == null) {
        await db.removeConflict(id);
        developer.log('skip, 本地请求已删除冲突直接清除, id: $id');
        return;
      }
      final remoteUpdateAt = _asInt(remoteMeta['updateAt']);
      final useRemoteMeta = remoteUpdateAt >= local.updateAt;
      final meta = useRemoteMeta ? remoteMeta : null;
      final resolvedRow = Request(
        id: id,
        collectionId:
            useRemoteMeta ? meta!['collectionId'] as String : local.collectionId,
        name: useRemoteMeta ? meta!['name'] as String : local.name,
        method: useRemoteMeta ? meta!['method'] as String : local.method,
        url: useRemoteMeta ? meta!['url'] as String : local.url,
        headers: useRemoteMeta
            ? jsonEncode(remotePayload['headers'] ?? [])
            : local.headers,
        params: useRemoteMeta
            ? jsonEncode(remotePayload['params'] ?? [])
            : local.params,
        bodyMode: useRemoteMeta
            ? remotePayload['bodyMode'] as String? ?? 'none'
            : local.bodyMode,
        body: merged,
        description: useRemoteMeta
            ? remotePayload['description'] as String? ?? ''
            : local.description,
        examples: useRemoteMeta
            ? jsonEncode(remotePayload['examples'] ?? [])
            : local.examples,
        folderPath: useRemoteMeta
            ? meta!['folderPath'] as String? ?? '[]'
            : local.folderPath,
        sortKey: useRemoteMeta ? meta!['sortKey'] as int? : local.sortKey,
        createAt: local.createAt,
        updateAt: db.clock(),
      );
      await db.applyRemoteRequest(resolvedRow);
      final remoteRow = _requestRowFromJson(remoteMeta, remotePayload);
      await db.setSyncState(id, AppDb.kindRequest, {
        ...remoteMeta,
        'headers': remoteRow.headers,
        'params': remoteRow.params,
        'bodyMode': remoteRow.bodyMode,
        'body': remoteRow.body,
        'description': remoteRow.description,
        'examples': remoteRow.examples,
      });
      await db.removeConflict(id);
      developer.log(
          'done, 请求冲突已按块裁决合并, id: $id, mergedLength: ${merged.length}');
    } else {
      final chosen = (pickLocal ?? true)
          ? payload['localJson'] as Map<String, dynamic>
          : payload['remoteJson'] as Map<String, dynamic>;
      if (kind == AppDb.kindEnvironment) {
        await db.applyRemoteEnvironment(
          id,
          chosen['workspaceId'] as String,
          chosen['name'] as String,
          jsonEncode(chosen['vars'] ?? []),
          chosen['sortKey'] as int?,
          _asInt(chosen['createAt']),
          db.clock(),
        );
      } else {
        await db.applyRemoteGlobals(
          id,
          jsonEncode(chosen['vars'] ?? []),
          _asInt(chosen['createAt']),
          db.clock(),
        );
      }
      await db.setSyncState(
          id, kind, payload['remoteJson'] as Map<String, dynamic>);
      await db.removeConflict(id);
      developer.log(
          'done, 变量记录冲突已整体裁决, id: $id, kind: $kind, pickLocal: ${pickLocal ?? true}');
    }
    conflictIds = await db.conflictIds();
    _safeNotify();
    await requestSync('conflictResolved');
  }

  Future<SyncOutcome> rebuildFromRemote() async {
    final store = _store ?? await buildStore();
    if (store == null) {
      developer.log('fail, 未配置同步远端无法重建');
      return const SyncOutcome(ran: false, error: '未配置同步远端');
    }
    developer.log('recv, 手动触发以远端为准重建');
    syncing = true;
    lastError = null;
    _safeNotify();
    try {
      await store.ensureReady();
      final read = await store.read(manifestFile);
      if (read.missing) {
        developer.log('fail, 远端无 manifest 拒绝重建保护本地');
        return const SyncOutcome(ran: true, error: '远端没有同步数据');
      }
      final raw = utf8.decode(read.object!.bytes);
      final remote = SyncManifest.decode(raw);
      await db.wipeForRebuild();
      for (final entry in remote.workspaces.values) {
        await db.applyRemoteWorkspace(RemoteWorkspaceFields(
          id: entry.id,
          name: entry.name,
          sortKey: entry.sortKey,
          createAt: entry.createAt,
          updateAt: entry.updateAt,
        ));
        await db.setSyncState(entry.id, AppDb.kindWorkspace, entry.toJson());
      }
      for (final entry in remote.collections.values) {
        await db.applyRemoteCollection(
            entry.id,
            entry.workspaceId,
            entry.name,
            entry.description,
            entry.sortKey,
            entry.createAt,
            entry.updateAt,
            folderDocs: entry.folderDocs);
        await db.setSyncState(entry.id, AppDb.kindCollection, entry.toJson());
      }
      for (final entry in remote.requests.values) {
        final payload = await _readRequestPayload(store, entry.id);
        final row = _requestRowFromJson(entry.toJson(), payload);
        await db.applyRemoteRequest(row);
        await db.setSyncState(entry.id, AppDb.kindRequest, {
          ...entry.toJson(),
          'headers': row.headers,
          'params': row.params,
          'bodyMode': row.bodyMode,
          'body': row.body,
          'description': row.description,
          'examples': row.examples,
        });
      }
      for (final entry in remote.environments.values) {
        await db.applyRemoteEnvironment(
            entry.id,
            entry.workspaceId,
            entry.name,
            jsonEncode(entry.vars),
            entry.sortKey,
            entry.createAt,
            entry.updateAt);
        await db.setSyncState(
            entry.id, AppDb.kindEnvironment, entry.toJson());
      }
      for (final entry in remote.globals.values) {
        await db.applyRemoteGlobals(
            entry.id, jsonEncode(entry.vars), entry.createAt, entry.updateAt);
        await db.setSyncState(entry.id, AppDb.kindGlobals, entry.toJson());
      }
      for (final tomb in remote.tombstones.values) {
        await db.addTombstoneAt(tomb.id, tomb.kind, tomb.deletedAt);
      }
      await db.setSetting(AppDb.syncManifestCacheKey, raw);
      await db.setSetting(AppDb.syncManifestEtagKey, read.object!.etag ?? '');
      lastSyncAt = db.clock();
      await db.setSetting(AppDb.syncLastAtKey, '$lastSyncAt');
      developer.log(
          'done, 以远端为准重建完成, workspaces: ${remote.workspaces.length}, requests: ${remote.requests.length}');
      return SyncOutcome(
        ran: true,
        changedLocal: true,
        downloaded: remote.requests.length,
      );
    } catch (err) {
      lastError = '$err';
      developer.log('fail, 以远端为准重建失败, err: $err');
      return SyncOutcome(ran: true, error: '$err');
    } finally {
      syncing = false;
      if (!_disposed) {
        conflictIds = await db.conflictIds();
      }
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    super.dispose();
  }
}

int _asInt(dynamic value) =>
    value is int ? value : (value as num?)?.toInt() ?? 0;

class _SyncAborted implements Exception {
  const _SyncAborted();
}

class _CycleStats {
  bool changedLocal = false;
  int uploaded = 0;
  int downloaded = 0;
}

class _PushResult {
  _PushResult({required this.raw, required this.etag});

  final String raw;
  final String? etag;
}