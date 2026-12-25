import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/app_db.dart';
import 'diff3.dart';
import 'oss_store.dart';
import 'remote_store.dart';
import 'seg_record.dart';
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
        'done, 段日志同步引擎就绪, pollMinutes: $pollMinutes, conflicts: ${conflictIds.length}');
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
        requestSync('poll');
      });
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
      throw const SyncAbort();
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
      await db.purgeExpiredTombstones();
      _ensureAlive();
      await migrateIfNeeded(store);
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
    } on SyncAbort {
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
    await _pull(store);
    _ensureAlive();
    await _push(store);
    await _compactIfDue(store);
  }

  Future<SegHead?> _remoteHead(RemoteStore store, String device) async {
    final read = await store.read(SegLayout.headKey(device));
    if (read.missing || read.object == null) {
      return null;
    }
    return SegLayout.decodeHead(utf8.decode(read.object!.bytes));
  }

  Future<List<SegRecord>> _deviceRecords(
      RemoteStore store, String device, SegHead head) async {
    final records = <SegRecord>[];
    if (head.baselineSeq > 0) {
      final base =
          await store.read(SegLayout.baselineKey(device, head.baselineSeq));
      if (base.missing || base.object == null) {
        throw StateError('远端基线缺失, device: $device, seq: ${head.baselineSeq}');
      }
      records.addAll(SegLayout.decodeBaseline(utf8.decode(base.object!.bytes)));
    }
    for (var seq = head.baselineSeq + 1; seq <= head.latestSeq; seq++) {
      final read = await store.read(SegLayout.segmentKey(device, seq));
      if (read.missing || read.object == null) {
        throw StateError('远端段缺失, device: $device, seq: $seq');
      }
      records.addAll(SegLayout.decodeSegment(utf8.decode(read.object!.bytes)));
    }
    return records;
  }

  Future<void> _pull(RemoteStore store) async {
    final deviceId = await db.deviceId();
    final ids = await store.listDevices();
    final incoming = <SegRecord>[];
    final advanced = <String, int>{};
    var anyHead = false;
    if (ids.contains(deviceId)) {
      anyHead = await _remoteHead(store, deviceId) != null;
    }
    for (final id in ids) {
      if (id == deviceId) {
        continue;
      }
      _ensureAlive();
      final head = await _remoteHead(store, id);
      if (head == null) {
        continue;
      }
      anyHead = true;
      final consumedKey = '${AppDb.syncDeviceSeqPrefix}$id';
      final consumed =
          int.tryParse(await db.setting(consumedKey)) ?? 0;
      if (consumed >= head.latestSeq) {
        continue;
      }
      if (head.baselineSeq > consumed) {
        developer.log(
            'skip, 设备离线超出保留窗口转重建, device: $id, consumed: $consumed, baselineSeq: ${head.baselineSeq}, retentionDays: ${AppDb.syncSegRetentionDays}');
        await _bootstrap(store, trigger: '离线超窗');
        return;
      }
      for (var seq = consumed + 1; seq <= head.latestSeq; seq++) {
        _ensureAlive();
        final read = await store.read(SegLayout.segmentKey(id, seq));
        if (read.missing || read.object == null) {
          developer.log('skip, 段已被压实清理转重建, device: $id, seq: $seq');
          await _bootstrap(store, trigger: '段404');
          return;
        }
        incoming.addAll(SegLayout.decodeSegment(utf8.decode(read.object!.bytes)));
        advanced[consumedKey] = seq;
      }
    }
    if (incoming.isNotEmpty) {
      await _applyRecords(incoming);
      for (final entry in advanced.entries) {
        await db.setSetting(entry.key, '${entry.value}');
      }
    }
    await _importLegacyOnce(store);
    if (!anyHead) {
      await _repushIfRemoteEmpty(store);
    }
  }

  Future<void> _importLegacyOnce(RemoteStore store) async {
    if (await db.setting(AppDb.syncLegacyImportedKey) == '1') {
      return;
    }
    final read = await store.read(manifestFile);
    if (read.missing || read.object == null) {
      await db.setSetting(AppDb.syncLegacyImportedKey, '1');
      return;
    }
    final manifest = SyncManifest.decode(utf8.decode(read.object!.bytes));
    if (manifest.isEmpty) {
      await db.setSetting(AppDb.syncLegacyImportedKey, '1');
      return;
    }
    final records = <SegRecord>[];
    for (final entry in manifest.workspaces.values) {
      records.add(SegRecord(
        table: AppDb.kindWorkspace,
        id: entry.id,
        deleted: false,
        updatedAt: entry.updateAt,
        deviceId: entry.deviceId.isEmpty ? 'legacy' : entry.deviceId,
        payload: entry.toJson(),
      ));
    }
    for (final entry in manifest.collections.values) {
      records.add(SegRecord(
        table: AppDb.kindCollection,
        id: entry.id,
        deleted: false,
        updatedAt: entry.updateAt,
        deviceId: entry.deviceId.isEmpty ? 'legacy' : entry.deviceId,
        payload: entry.toJson(),
      ));
    }
    for (final entry in manifest.requests.values) {
      final payloadRead = await store.read(requestFileOf(entry.id));
      if (payloadRead.missing || payloadRead.object == null) {
        developer.log('skip, 旧 manifest 请求正文缺失不导入, id: ${entry.id}');
        continue;
      }
      final payload =
          jsonDecode(utf8.decode(payloadRead.object!.bytes)) as Map<String, dynamic>;
      final row = _requestRowFromJson({...entry.toJson(), ...payload});
      records.add(SegRecord(
        table: AppDb.kindRequest,
        id: entry.id,
        deleted: false,
        updatedAt: entry.updateAt,
        deviceId: entry.deviceId.isEmpty ? 'legacy' : entry.deviceId,
        payload: _canonicalRequestJson({
          ...entry.toJson(),
          'headers': row.headers,
          'params': row.params,
          'bodyMode': row.bodyMode,
          'body': row.body,
          'description': row.description,
          'examples': row.examples,
        }),
      ));
    }
    for (final entry in manifest.environments.values) {
      records.add(SegRecord(
        table: AppDb.kindEnvironment,
        id: entry.id,
        deleted: false,
        updatedAt: entry.updateAt,
        deviceId: entry.deviceId.isEmpty ? 'legacy' : entry.deviceId,
        payload: entry.toJson(),
      ));
    }
    for (final entry in manifest.globals.values) {
      records.add(SegRecord(
        table: AppDb.kindGlobals,
        id: entry.id,
        deleted: false,
        updatedAt: entry.updateAt,
        deviceId: entry.deviceId.isEmpty ? 'legacy' : entry.deviceId,
        payload: entry.toJson(),
      ));
    }
    for (final tomb in manifest.tombstones.values) {
      records.add(SegRecord(
        table: tomb.kind,
        id: tomb.id,
        deleted: true,
        updatedAt: tomb.deletedAt,
        deviceId: 'legacy',
        payload: const {},
      ));
    }
    await _applyRecords(records);
    await db.setSetting(AppDb.syncLegacyImportedKey, '1');
    developer.log('done, 旧 manifest 数据已一次性导入段日志, records: ${records.length}');
  }

  Future<List<SegRecord>> _localSnapshot(String deviceId) async {
    final deviceName = await _deviceName();
    final records = <SegRecord>[];
    for (final w in await db.workspacesOrdered()) {
      records.add(_workspaceRecord(w, deviceId, deviceName));
    }
    for (final c in await db.allCollections()) {
      records.add(_collectionRecord(c, deviceId, deviceName));
    }
    for (final r in await db.allRequests()) {
      records.add(_requestRecord(r, deviceId, deviceName));
    }
    for (final e in await db.allEnvironments()) {
      records.add(_environmentRecord(e, deviceId, deviceName));
    }
    for (final g in await db.allGlobals()) {
      records.add(_globalsRecord(g, deviceId, deviceName));
    }
    for (final tomb in await db.listTombstones()) {
      records.add(SegRecord(
        table: tomb.kind,
        id: tomb.id,
        deleted: true,
        updatedAt: tomb.deletedAt,
        deviceId: deviceId,
        payload: const {},
      ));
    }
    return records;
  }

  Future<void> migrateIfNeeded(RemoteStore store) async {
    if (await db.setting(AppDb.syncSegMigratedKey) == '1') {
      return;
    }
    final deviceId = await db.deviceId();
    final snapshot = await _localSnapshot(deviceId);
    final head = await _remoteHead(store, deviceId);
    if (head != null) {
      final consumedKey = '${AppDb.syncDeviceSeqPrefix}$deviceId';
      if ((await db.setting(consumedKey)).isEmpty) {
        await db.setSetting(consumedKey, '${head.latestSeq}');
        developer.log(
            'done, 远端已有本设备段日志按已消费对齐, device: $deviceId, latestSeq: ${head.latestSeq}');
      }
    } else if (snapshot.isNotEmpty) {
      await _writeBaseline(store, deviceId, snapshot, 1);
      developer.log(
          'done, 存量本地数据已迁成段日志基线, device: $deviceId, records: ${snapshot.length}');
    }
    final cursorMs = await db.maxSyncModifiedAt();
    await db.setSetting(AppDb.syncUploadCursorMsKey, '$cursorMs');
    await db.clearSyncStates();
    for (final record in snapshot) {
      await db.setSyncState(record.key, record.table, record.toJson());
    }
    await db.setSetting(AppDb.syncSegMigratedKey, '1');
  }

  Future<void> _writeBaseline(RemoteStore store, String deviceId,
      List<SegRecord> snapshot, int seq) async {
    final now = db.clock();
    await store.write(
        SegLayout.baselineKey(deviceId, seq),
        Uint8List.fromList(
            utf8.encode(SegLayout.encodeBaseline(snapshot, now))));
    await store.write(
        SegLayout.headKey(deviceId),
        Uint8List.fromList(utf8.encode(SegLayout.encodeHead(SegHead(
            latestSeq: seq, baselineSeq: seq, compactAt: now, headVer: seq)))));
  }

  Future<void> _repushIfRemoteEmpty(RemoteStore store) async {
    for (final id in await store.listDevices()) {
      if (await _remoteHead(store, id) != null) {
        return;
      }
    }
    final deviceId = await db.deviceId();
    final snapshot = await _localSnapshot(deviceId);
    if (snapshot.isEmpty) {
      return;
    }
    developer.log(
        'skip, 远端无任何设备 head 但本地有数据, 保护本地并反向重建远端基线, records: ${snapshot.length}');
    await _writeBaseline(store, deviceId, snapshot, 1);
    final cursorMs = await db.maxSyncModifiedAt();
    await db.setSetting(AppDb.syncUploadCursorMsKey, '$cursorMs');
    _stats.changedLocal = true;
  }

  Future<int> _push(RemoteStore store) async {
    if (await db.setting(AppDb.syncSegMigratedKey) != '1') {
      return 0;
    }
    final deviceId = await db.deviceId();
    var cursorMs =
        int.tryParse(await db.setting(AppDb.syncUploadCursorMsKey)) ?? 0;
    var total = 0;
    SegHead? head;
    while (true) {
      _ensureAlive();
      final items = await _collectChanges(cursorMs, deviceId);
      if (items.isEmpty) {
        break;
      }
      final batch = [for (final item in items) item.record];
      head ??= await _remoteHead(store, deviceId) ?? const SegHead(latestSeq: 0);
      final seq = head.latestSeq + 1;
      await store.write(SegLayout.segmentKey(deviceId, seq),
          Uint8List.fromList(utf8.encode(SegLayout.encodeSegment(batch))));
      head = SegHead(
        latestSeq: seq,
        baselineSeq: head.baselineSeq,
        compactAt: head.compactAt,
        headVer: seq,
      );
      await store.write(SegLayout.headKey(deviceId),
          Uint8List.fromList(utf8.encode(SegLayout.encodeHead(head))));
      for (final record in batch) {
        await db.setSyncState(record.key, record.table, record.toJson());
        if (!record.deleted) {
          _stats.uploaded++;
        }
      }
      final last = items.last;
      cursorMs = last.modifiedAt;
      await db.setSetting(AppDb.syncUploadCursorMsKey, '$cursorMs');
      total += batch.length;
      developer.log(
          'done, 段日志已推送, seq: $seq, records: ${batch.length}, cursorMs: $cursorMs');
      if (items.length < AppDb.syncPushBatchLimit) {
        break;
      }
    }
    return total;
  }

  Future<List<_PushItem>> _collectChanges(int cursorMs, String deviceId) async {
    final deviceName = await _deviceName();
    final conflicts = await db.conflictIds();
    final candidates = <_PushItem>[];
    for (final w in await db.workspacesChangedAfter(cursorMs)) {
      candidates.add(_PushItem(
          _workspaceRecord(w, deviceId, deviceName), w.syncModifiedAt ?? 0));
    }
    for (final c
        in await db.collectionsChangedAfter(cursorMs)) {
      candidates.add(_PushItem(
          _collectionRecord(c, deviceId, deviceName), c.syncModifiedAt ?? 0));
    }
    for (final r in await db.requestsChangedAfter(cursorMs)) {
      if (conflicts.contains(r.id)) {
        developer.log('skip, 请求存在未裁决冲突不推送, id: ${r.id}');
        continue;
      }
      candidates.add(_PushItem(
          _requestRecord(r, deviceId, deviceName), r.syncModifiedAt ?? 0));
    }
    for (final e
        in await db.environmentsChangedAfter(cursorMs)) {
      if (conflicts.contains(e.id)) {
        developer.log('skip, 环境存在未裁决冲突不推送, id: ${e.id}');
        continue;
      }
      candidates.add(_PushItem(
          _environmentRecord(e, deviceId, deviceName), e.syncModifiedAt ?? 0));
    }
    for (final g in await db.globalsChangedAfter(cursorMs)) {
      if (conflicts.contains(g.id)) {
        developer.log('skip, 全局变量存在未裁决冲突不推送, id: ${g.id}');
        continue;
      }
      candidates.add(_PushItem(
          _globalsRecord(g, deviceId, deviceName), g.syncModifiedAt ?? 0));
    }
    for (final tomb in await db.listTombstones()) {
      if (tomb.deletedAt >= cursorMs) {
        candidates.add(_PushItem(
            SegRecord(
              table: tomb.kind,
              id: tomb.id,
              deleted: true,
              updatedAt: tomb.deletedAt,
              deviceId: deviceId,
              payload: const {},
            ),
            tomb.deletedAt));
      }
    }
    final changed = <_PushItem>[];
    for (final item in candidates) {
      _ensureAlive();
      if (await _matchesState(item.record)) {
        continue;
      }
      changed.add(item);
    }
    changed.sort((a, b) {
      final byMs = a.modifiedAt.compareTo(b.modifiedAt);
      return byMs != 0 ? byMs : a.record.id.compareTo(b.record.id);
    });
    return changed.take(AppDb.syncPushBatchLimit).toList();
  }

  Future<bool> _matchesState(SegRecord record) async {
    final state = await db.syncStateOf(record.key);
    if (state == null) {
      return false;
    }
    final base = SegRecord.fromJson(
        (jsonDecode(state.baseJson) as Map).cast<String, dynamic>());
    if (record.table == AppDb.kindRequest) {
      return sameSegPayload(
          SegRecord(
            table: record.table,
            id: record.id,
            deleted: record.deleted,
            updatedAt: record.updatedAt,
            deviceId: record.deviceId,
            payload: _canonicalRequestJson(record.payload),
          ),
          SegRecord(
            table: base.table,
            id: base.id,
            deleted: base.deleted,
            updatedAt: base.updatedAt,
            deviceId: base.deviceId,
            payload: _canonicalRequestJson(base.payload),
          ));
    }
    return sameSegPayload(record, base);
  }

  List<SegRecord> _ordered(List<SegRecord> records) {
    final winners = <String, SegRecord>{};
    for (final record in records) {
      final existing = winners[record.key];
      if (existing == null ||
          existing.deviceId == record.deviceId ||
          record.winsOver(existing)) {
        winners[record.key] = record;
      }
    }
    final liveWorkspaces = <SegRecord>[];
    final liveCollections = <SegRecord>[];
    final liveRequests = <SegRecord>[];
    final liveVars = <SegRecord>[];
    final deadRequests = <SegRecord>[];
    final deadCollections = <SegRecord>[];
    final deadVars = <SegRecord>[];
    final deadWorkspaces = <SegRecord>[];
    for (final record in winners.values) {
      switch (record.table) {
        case AppDb.kindWorkspace:
          (record.deleted ? deadWorkspaces : liveWorkspaces).add(record);
        case AppDb.kindCollection:
          (record.deleted ? deadCollections : liveCollections).add(record);
        case AppDb.kindRequest:
          (record.deleted ? deadRequests : liveRequests).add(record);
        case AppDb.kindEnvironment:
        case AppDb.kindGlobals:
          (record.deleted ? deadVars : liveVars).add(record);
        default:
          developer.log(
              'skip, 未知段记录类型忽略, table: ${record.table}, id: ${record.id}');
      }
    }
    return [
      ...liveWorkspaces,
      ...liveCollections,
      ...liveRequests,
      ...liveVars,
      ...deadRequests,
      ...deadCollections,
      ...deadVars,
      ...deadWorkspaces,
    ];
  }

  Future<void> _applyRecords(List<SegRecord> records) async {
    final deviceId = await db.deviceId();
    final deviceName = await _deviceName();
    for (final record in _ordered(records)) {
      _ensureAlive();
      if (record.deleted) {
        await _applyDeleted(record);
        continue;
      }
      switch (record.table) {
        case AppDb.kindWorkspace:
          await _applyWorkspace(record, deviceId, deviceName);
        case AppDb.kindCollection:
          await _applyCollection(record, deviceId, deviceName);
        case AppDb.kindRequest:
          await _applyRequest(record, deviceId, deviceName);
        case AppDb.kindEnvironment:
          await _applyVars(record, deviceId, deviceName);
        case AppDb.kindGlobals:
          await _applyVars(record, deviceId, deviceName);
      }
    }
  }

  Future<Map<String, dynamic>?> _basePayload(String key) async {
    final state = await db.syncStateOf(key);
    if (state == null) {
      return null;
    }
    return SegRecord.fromJson(
            (jsonDecode(state.baseJson) as Map).cast<String, dynamic>())
        .payload;
  }

  Future<void> _applyDeleted(SegRecord record) async {
    final localTomb = await _tombstoneOf(record.id);
    final base = await _basePayload(record.key);
    final localUpdateAt = await _localUpdateAt(record.table, record.id);
    var children = 0;
    switch (record.table) {
      case AppDb.kindWorkspace:
        children = (await db.collectionsOf(record.id)).length;
      case AppDb.kindCollection:
        children = (await db.requestsOf(record.id)).length;
      case AppDb.kindRequest:
      case AppDb.kindEnvironment:
      case AppDb.kindGlobals:
        break;
      default:
        developer.log(
            'skip, 未知墓碑类型忽略, id: ${record.id}, kind: ${record.table}');
        return;
    }
    if (localUpdateAt != null) {
      final changedSinceBase =
          base == null || localUpdateAt > _asInt(base['updateAt']);
      if (changedSinceBase || children > 0) {
        developer.log(
            'skip, 远端已删但本地基线后有改动或非空按本地优先复活, id: ${record.id}, kind: ${record.table}, remoteDeletedAt: ${record.updatedAt}, children: $children');
        await db.removeTombstone(record.id);
        await db.removeSyncState(record.key);
        await db.markSyncModified(record.table, record.id);
        _stats.changedLocal = true;
        return;
      }
      await db.applyRemoteHardDelete(record.table, record.id);
      await db.removeSyncState(record.key);
      _stats.changedLocal = true;
    }
    if (localTomb == null || localTomb.deletedAt < record.updatedAt) {
      await db.addTombstoneAt(record.id, record.table, record.updatedAt);
      _stats.changedLocal = true;
    }
  }

  Future<int?> _localUpdateAt(String kind, String id) async {
    switch (kind) {
      case AppDb.kindWorkspace:
        return (await (db.select(db.workspaces)
                  ..where((t) => t.id.equals(id)))
                .getSingleOrNull())
            ?.updateAt;
      case AppDb.kindCollection:
        return (await db.collectionById(id))?.updateAt;
      case AppDb.kindRequest:
        return (await (db.select(db.requests)
                  ..where((t) => t.id.equals(id)))
                .getSingleOrNull())
            ?.updateAt;
      case AppDb.kindEnvironment:
        return (await (db.select(db.environments)
                  ..where((t) => t.id.equals(id)))
                .getSingleOrNull())
            ?.updateAt;
      case AppDb.kindGlobals:
        return (await (db.select(db.globals)..where((t) => t.id.equals(id)))
                .getSingleOrNull())
            ?.updateAt;
    }
    return null;
  }

  Future<Tombstone?> _tombstoneOf(String id) async {
    for (final tomb in await db.listTombstones()) {
      if (tomb.id == id) {
        return tomb;
      }
    }
    return null;
  }

  Future<void> _applyWorkspace(
      SegRecord record, String deviceId, String deviceName) async {
    final json = record.payload;
    final localTomb = await _tombstoneOf(record.id);
    if (localTomb != null && localTomb.deletedAt >= record.updatedAt) {
      return;
    }
    final local = await (db.select(db.workspaces)
          ..where((t) => t.id.equals(record.id)))
        .getSingleOrNull();
    Future<void> apply() async {
      await db.applyRemoteWorkspace(RemoteWorkspaceFields(
        id: record.id,
        name: json['name'] as String? ?? '',
        sortKey: json['sortKey'] as int?,
        createAt: _asInt(json['createAt']),
        updateAt: record.updatedAt,
      ));
      await db.setSyncState(record.key, record.table, record.toJson());
      if (localTomb != null) {
        await db.removeTombstone(record.id);
      }
      _stats.changedLocal = true;
    }

    if (local == null) {
      await apply();
      return;
    }
    final localJson = _workspaceJson(local, deviceId, deviceName);
    if (_sameMap(localJson, json)) {
      await db.setSyncState(record.key, record.table, record.toJson());
      return;
    }
    final base = await _basePayload(record.key);
    final localChanged = base == null || !_sameMap(base, localJson);
    final remoteChanged = base == null || !_sameMap(base, json);
    if (localChanged && !remoteChanged) {
      return;
    }
    if (!localChanged || record.updatedAt > local.updateAt) {
      await apply();
      return;
    }
    developer.log(
        'skip, 工作空间双端改动本地更新时间不早于远端保留本地待推送, id: ${record.id}, localUpdateAt: ${local.updateAt}, remoteUpdateAt: ${record.updatedAt}');
  }

  Future<void> _applyCollection(
      SegRecord record, String deviceId, String deviceName) async {
    final json = record.payload;
    final workspaceId = json['workspaceId'] as String? ?? '';
    final workspaceExists = await (db.select(db.workspaces)
          ..where((t) => t.id.equals(workspaceId)))
        .getSingleOrNull();
    if (workspaceExists == null) {
      developer.log(
          'skip, 远端集合的工作空间缺失本轮不拉取, id: ${record.id}, workspaceId: $workspaceId');
      return;
    }
    final localTomb = await _tombstoneOf(record.id);
    if (localTomb != null && localTomb.deletedAt >= record.updatedAt) {
      return;
    }
    final local = await db.collectionById(record.id);
    Future<void> apply() async {
      await db.applyRemoteCollection(
        record.id,
        workspaceId,
        json['name'] as String? ?? '',
        json['description'] as String? ?? '',
        json['sortKey'] as int?,
        _asInt(json['createAt']),
        record.updatedAt,
        folderDocs: json['folderDocs'] as String? ?? '{}',
      );
      await db.setSyncState(record.key, record.table, record.toJson());
      if (localTomb != null) {
        await db.removeTombstone(record.id);
      }
      _stats.changedLocal = true;
    }

    if (local == null) {
      await apply();
      return;
    }
    final localJson = _collectionJson(local, deviceId, deviceName);
    if (_sameMap(localJson, json)) {
      await db.setSyncState(record.key, record.table, record.toJson());
      return;
    }
    final base = await _basePayload(record.key);
    final localChanged = base == null || !_sameMap(base, localJson);
    final remoteChanged = base == null || !_sameMap(base, json);
    if (localChanged && !remoteChanged) {
      return;
    }
    if (!localChanged || record.updatedAt > local.updateAt) {
      await apply();
      return;
    }
    developer.log(
        'skip, 集合双端改动保留本地待推送, id: ${record.id}, localUpdateAt: ${local.updateAt}, remoteUpdateAt: ${record.updatedAt}');
  }

  Future<void> _applyRequest(
      SegRecord record, String deviceId, String deviceName) async {
    final remoteJson = _canonicalRequestJson(record.payload);
    final collectionId = remoteJson['collectionId'] as String? ?? '';
    final collectionExists = await db.collectionById(collectionId);
    if (collectionExists == null) {
      developer.log(
          'skip, 远端请求的集合缺失本轮不拉取, id: ${record.id}, collectionId: $collectionId');
      return;
    }
    final localTomb = await _tombstoneOf(record.id);
    if (localTomb != null && localTomb.deletedAt >= record.updatedAt) {
      return;
    }
    final remoteRow = _requestRowFromJson(remoteJson);
    final local = await (db.select(db.requests)
          ..where((t) => t.id.equals(record.id)))
        .getSingleOrNull();
    if (local == null) {
      await db.applyRemoteRequest(remoteRow);
      await db.setSyncState(record.key, record.table, record.toJson());
      if (localTomb != null) {
        await db.removeTombstone(record.id);
      }
      _stats.changedLocal = true;
      _stats.downloaded++;
      return;
    }
    final localJson =
        _canonicalRequestJson(_requestFullJson(local, deviceId, deviceName));
    if (_sameMap(localJson, remoteJson)) {
      await db.setSyncState(record.key, record.table, record.toJson());
      return;
    }
    final base = await _basePayload(record.key);
    final baseJson = base == null ? null : _canonicalRequestJson(base);
    final localChanged = baseJson == null || !_sameMap(baseJson, localJson);
    final remoteChanged = baseJson == null || !_sameMap(baseJson, remoteJson);
    if (localChanged && !remoteChanged) {
      return;
    }
    if (!localChanged) {
      await db.applyRemoteRequest(remoteRow);
      await db.setSyncState(record.key, record.table, record.toJson());
      _stats.changedLocal = true;
      _stats.downloaded++;
      return;
    }
    final merge = diff3Merge(
        baseJson?['body'] as String? ?? '', local.body, remoteRow.body);
    final useRemoteMeta = record.updatedAt >= local.updateAt;
    if (!merge.hasConflict) {
      final resolvedRow = useRemoteMeta ? remoteRow : local;
      final mergedRow = Request(
        id: record.id,
        collectionId: resolvedRow.collectionId,
        name: resolvedRow.name,
        method: resolvedRow.method,
        url: resolvedRow.url,
        headers: resolvedRow.headers,
        params: resolvedRow.params,
        bodyMode: resolvedRow.bodyMode,
        body: merge.autoMerged,
        description: resolvedRow.description,
        examples: resolvedRow.examples,
        folderPath: resolvedRow.folderPath,
        sortKey: resolvedRow.sortKey,
        createAt: local.createAt,
        updateAt: db.clock(),
      );
      await db.applyRemoteRequest(mergedRow);
      await db.markSyncModified(AppDb.kindRequest, record.id);
      await db.setSyncState(record.key, record.table, record.toJson());
      _stats.changedLocal = true;
      developer.log(
          'done, 请求双端改动 body diff3 自动合并成功待推送, id: ${record.id}, mergedLength: ${merge.autoMerged.length}');
      return;
    }
    await db.setConflict(record.id, {
      'kind': AppDb.kindRequest,
      'remoteMeta': _stripPayload(remoteJson),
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
        'skip, 请求双端改动存在冲突块进入裁决面板, id: ${record.id}, conflictCount: ${merge.conflictCount}');
  }

  Future<void> _applyVars(
      SegRecord record, String deviceId, String deviceName) async {
    final json = record.payload;
    final localTomb = await _tombstoneOf(record.id);
    if (localTomb != null && localTomb.deletedAt >= record.updatedAt) {
      return;
    }
    Map<String, dynamic>? localJson;
    if (record.table == AppDb.kindEnvironment) {
      final local = await (db.select(db.environments)
            ..where((t) => t.id.equals(record.id)))
          .getSingleOrNull();
      if (local != null) {
        localJson = _environmentJson(local, deviceId, deviceName);
      }
      final workspaceId = json['workspaceId'] as String? ?? '';
      final workspaceExists = await (db.select(db.workspaces)
            ..where((t) => t.id.equals(workspaceId)))
          .getSingleOrNull();
      if (workspaceExists == null) {
        developer.log(
            'skip, 远端环境的工作空间缺失本轮不拉取, id: ${record.id}, workspaceId: $workspaceId');
        return;
      }
    } else {
      final local = await (db.select(db.globals)
            ..where((t) => t.id.equals(record.id)))
          .getSingleOrNull();
      if (local != null) {
        localJson = _globalsJson(local, deviceId, deviceName);
      }
    }
    Future<void> apply() async {
      if (record.table == AppDb.kindEnvironment) {
        await db.applyRemoteEnvironment(
          record.id,
          json['workspaceId'] as String? ?? '',
          json['name'] as String? ?? '',
          jsonEncode(json['vars'] ?? []),
          json['sortKey'] as int?,
          _asInt(json['createAt']),
          record.updatedAt,
        );
      } else {
        await db.applyRemoteGlobals(
          record.id,
          jsonEncode(json['vars'] ?? []),
          _asInt(json['createAt']),
          record.updatedAt,
        );
      }
      await db.setSyncState(record.key, record.table, record.toJson());
      if (localTomb != null) {
        await db.removeTombstone(record.id);
      }
      _stats.changedLocal = true;
    }

    if (localJson == null) {
      await apply();
      return;
    }
    if (_sameMap(localJson, json)) {
      await db.setSyncState(record.key, record.table, record.toJson());
      return;
    }
    final base = await _basePayload(record.key);
    final localChanged = base == null || !_sameMap(base, localJson);
    final remoteChanged = base == null || !_sameMap(base, json);
    if (localChanged && !remoteChanged) {
      return;
    }
    final localUpdateAt = _asInt(localJson['updateAt']);
    if (!localChanged || record.updatedAt > localUpdateAt) {
      await apply();
      return;
    }
    await db.setConflict(record.id, {
      'kind': record.table,
      'localJson': localJson,
      'remoteJson': json,
      'localUpdateAt': localUpdateAt,
      'remoteUpdateAt': record.updatedAt,
    });
    _stats.changedLocal = true;
    developer.log(
        'skip, 变量记录双端改动进入整体裁决面板, id: ${record.id}, kind: ${record.table}, localUpdateAt: $localUpdateAt, remoteUpdateAt: ${record.updatedAt}');
  }

  Future<void> _bootstrap(RemoteStore store, {required String trigger}) async {
    final deviceId = await db.deviceId();
    final pending = await _localSnapshot(deviceId);
    final ids = await store.listDevices();
    final heads = <String, SegHead>{};
    for (final id in ids) {
      final head = await _remoteHead(store, id);
      if (head != null) {
        heads[id] = head;
      }
    }
    if (heads.isEmpty) {
      developer.log(
          'skip, 远端无任何设备 head 不重建以保护本地数据, trigger: $trigger, remoteIds: ${ids.length}');
      await _push(store);
      return;
    }
    final gathered = <String, List<SegRecord>>{};
    var remoteCount = 0;
    for (final entry in heads.entries) {
      _ensureAlive();
      final records = await _deviceRecords(store, entry.key, entry.value);
      gathered[entry.key] = records;
      remoteCount += records.length;
    }
    if (remoteCount == 0) {
      developer.log(
          'skip, 远端 head 在但记录为空不重建保留本地, trigger: $trigger, heads: ${heads.length}, localPending: ${pending.length}');
      return;
    }
    final conflicts = await db.conflictIds();
    await db.wipeForRebuild();
    var rebuilt = 0;
    final all = [for (final entry in heads.entries) ...gathered[entry.key]!];
    await _applyRecords(all);
    for (final entry in heads.entries) {
      await db.setSetting(
          '${AppDb.syncDeviceSeqPrefix}${entry.key}', '${entry.value.latestSeq}');
      rebuilt += gathered[entry.key]!.length;
    }
    final conflictsNow = await db.conflictIds();
    final kept = pending
        .where((r) => !conflicts.contains(r.id) && !conflictsNow.contains(r.id))
        .toList();
    await _applyRecords(kept);
    for (final record in kept) {
      await db.removeSyncState(record.key);
    }
    await _importLegacyOnce(store);
    await _push(store);
    developer.log(
        'done, 基线重建完成, 触发: $trigger, rebuilt: $rebuilt, pendingKept: ${kept.length}');
  }

  Future<void> _compactIfDue(RemoteStore store) async {
    final last =
        int.tryParse(await db.setting(AppDb.syncLastCompactAtKey)) ?? 0;
    final now = db.clock();
    if (now - last < AppDb.syncCompactIntervalMs) {
      return;
    }
    final deviceId = await db.deviceId();
    final head = await _remoteHead(store, deviceId);
    if (head != null && head.latestSeq > head.baselineSeq) {
      final cutoff = now - AppDb.syncSegRetentionDays * AppDb.msPerDay;
      final snapshot = (await _localSnapshot(deviceId))
          .where((r) =>
              r.deviceId == deviceId && (!r.deleted || r.updatedAt >= cutoff))
          .toList();
      final seq = head.latestSeq;
      await store.write(
          SegLayout.baselineKey(deviceId, seq),
          Uint8List.fromList(
              utf8.encode(SegLayout.encodeBaseline(snapshot, now))));
      await store.write(
          SegLayout.headKey(deviceId),
          Uint8List.fromList(utf8.encode(SegLayout.encodeHead(SegHead(
              latestSeq: seq, baselineSeq: seq, compactAt: now, headVer: seq)))));
      for (var s = head.baselineSeq + 1; s <= seq; s++) {
        await store.remove(SegLayout.segmentKey(deviceId, s));
      }
      developer.log(
          'done, 压实完成, snapshot: ${snapshot.length}, prunedSegs: ${seq - head.baselineSeq}, retentionDays: ${AppDb.syncSegRetentionDays}');
    }
    await db.setSetting(AppDb.syncLastCompactAtKey, '$now');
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
      final resolvedRow = Request(
        id: id,
        collectionId: useRemoteMeta
            ? remoteMeta['collectionId'] as String
            : local.collectionId,
        name: useRemoteMeta ? remoteMeta['name'] as String : local.name,
        method: useRemoteMeta ? remoteMeta['method'] as String : local.method,
        url: useRemoteMeta ? remoteMeta['url'] as String : local.url,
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
            ? remoteMeta['folderPath'] as String? ?? '[]'
            : local.folderPath,
        sortKey:
            useRemoteMeta ? remoteMeta['sortKey'] as int? : local.sortKey,
        createAt: local.createAt,
        updateAt: db.clock(),
      );
      await db.applyRemoteRequest(resolvedRow);
      await db.markSyncModified(kind, id);
      final remoteRecord = SegRecord(
        table: kind,
        id: id,
        deleted: false,
        updatedAt: remoteUpdateAt,
        deviceId: '',
        payload: _canonicalRequestJson({
          ...remoteMeta,
          'headers': jsonEncode(remotePayload['headers'] ?? []),
          'params': jsonEncode(remotePayload['params'] ?? []),
          'bodyMode': remotePayload['bodyMode'] ?? 'none',
          'body': remotePayload['body'] ?? '',
          'description': remotePayload['description'] ?? '',
          'examples': jsonEncode(remotePayload['examples'] ?? []),
        }),
      );
      await db.setSyncState(remoteRecord.key, kind, remoteRecord.toJson());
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
      await db.markSyncModified(kind, id);
      final remoteJson = payload['remoteJson'] as Map<String, dynamic>;
      final remoteRecord = SegRecord(
        table: kind,
        id: id,
        deleted: false,
        updatedAt: _asInt(remoteJson['updateAt']),
        deviceId: '',
        payload: remoteJson,
      );
      await db.setSyncState(remoteRecord.key, kind, remoteRecord.toJson());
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
    syncing = true;
    lastError = null;
    _safeNotify();
    try {
      await store.ensureReady();
      final ids = await store.listDevices();
      final heads = <String, SegHead>{};
      for (final id in ids) {
        final head = await _remoteHead(store, id);
        if (head != null) {
          heads[id] = head;
        }
      }
      if (heads.isEmpty) {
        developer.log('fail, 远端无任何设备 head 拒绝重建保护本地');
        return const SyncOutcome(ran: true, error: '远端没有同步数据');
      }
      final gathered = <String, List<SegRecord>>{};
      var remoteCount = 0;
      var downloaded = 0;
      for (final entry in heads.entries) {
        _ensureAlive();
        final records = await _deviceRecords(store, entry.key, entry.value);
        gathered[entry.key] = records;
        remoteCount += records.length;
        downloaded += records.where((r) => !r.deleted).length;
      }
      if (remoteCount == 0) {
        developer.log('fail, 远端记录为空拒绝重建保护本地');
        return const SyncOutcome(ran: true, error: '远端没有同步数据');
      }
      await db.wipeForRebuild();
      final all = [for (final entry in heads.entries) ...gathered[entry.key]!];
      await _applyRecords(all);
      for (final entry in heads.entries) {
        await db.setSetting('${AppDb.syncDeviceSeqPrefix}${entry.key}',
            '${entry.value.latestSeq}');
      }
      await db.setSetting(AppDb.syncUploadCursorMsKey, '0');
        await db.setSetting(AppDb.syncSegMigratedKey, '1');
      await db.setSetting(AppDb.syncLegacyImportedKey, '1');
      lastSyncAt = db.clock();
      await db.setSetting(AppDb.syncLastAtKey, '$lastSyncAt');
      developer.log('done, 以远端为准重建段日志完成, records: $remoteCount');
      return SyncOutcome(
          ran: true, changedLocal: true, downloaded: downloaded);
    } on SyncAbort {
      return const SyncOutcome(ran: false);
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

  bool _sameMap(Map<String, dynamic> a, Map<String, dynamic> b) =>
      canonicalJson(stripVolatilePayload(a)) ==
      canonicalJson(stripVolatilePayload(b));

  Map<String, dynamic> _stripPayload(Map<String, dynamic> json) {
    final out = Map<String, dynamic>.from(json);
    for (final key in _requestPayloadKeys) {
      out.remove(key);
    }
    return out;
  }

  static const _requestPayloadKeys = [
    'headers',
    'params',
    'bodyMode',
    'body',
    'description',
    'examples',
  ];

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

  Map<String, dynamic> _requestFullJson(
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

  SegRecord _workspaceRecord(Workspace w, String deviceId, String deviceName) =>
      SegRecord(
        table: AppDb.kindWorkspace,
        id: w.id,
        deleted: false,
        updatedAt: w.updateAt,
        deviceId: deviceId,
        payload: _workspaceJson(w, deviceId, deviceName),
      );

  SegRecord _collectionRecord(
          Collection c, String deviceId, String deviceName) =>
      SegRecord(
        table: AppDb.kindCollection,
        id: c.id,
        deleted: false,
        updatedAt: c.updateAt,
        deviceId: deviceId,
        payload: _collectionJson(c, deviceId, deviceName),
      );

  SegRecord _requestRecord(Request r, String deviceId, String deviceName) =>
      SegRecord(
        table: AppDb.kindRequest,
        id: r.id,
        deleted: false,
        updatedAt: r.updateAt,
        deviceId: deviceId,
        payload:
            _canonicalRequestJson(_requestFullJson(r, deviceId, deviceName)),
      );

  SegRecord _environmentRecord(
          Environment e, String deviceId, String deviceName) =>
      SegRecord(
        table: AppDb.kindEnvironment,
        id: e.id,
        deleted: false,
        updatedAt: e.updateAt,
        deviceId: deviceId,
        payload: _environmentJson(e, deviceId, deviceName),
      );

  SegRecord _globalsRecord(Global g, String deviceId, String deviceName) =>
      SegRecord(
        table: AppDb.kindGlobals,
        id: g.id,
        deleted: false,
        updatedAt: g.updateAt,
        deviceId: deviceId,
        payload: _globalsJson(g, deviceId, deviceName),
      );

  Request _requestRowFromJson(Map<String, dynamic> json) {
    String rawList(dynamic value) =>
        value is String ? value : jsonEncode(value ?? []);
    return Request(
      id: json['id'] as String,
      collectionId: json['collectionId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      method: json['method'] as String? ?? 'GET',
      url: json['url'] as String? ?? '',
      headers: rawList(json['headers']),
      params: rawList(json['params']),
      bodyMode: json['bodyMode'] as String? ?? 'none',
      body: json['body'] as String? ?? '',
      description: json['description'] as String? ?? '',
      examples: rawList(json['examples']),
      folderPath: rawList(json['folderPath']),
      sortKey: json['sortKey'] as int?,
      createAt: _asInt(json['createAt']),
      updateAt: _asInt(json['updateAt']),
    );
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

class _CycleStats {
  bool changedLocal = false;
  int uploaded = 0;
  int downloaded = 0;
}

class _PushItem {
  _PushItem(this.record, this.modifiedAt);

  final SegRecord record;
  final int modifiedAt;
}