import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

part 'app_db.g.dart';

class Workspaces extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Collections extends Table {
  TextColumn get id => text()();
  TextColumn get workspaceId => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Requests extends Table {
  TextColumn get id => text()();
  TextColumn get collectionId => text()();
  TextColumn get name => text()();
  TextColumn get method => text().withDefault(const Constant('GET'))();
  TextColumn get url => text().withDefault(const Constant(''))();
  TextColumn get headers => text().withDefault(const Constant('[]'))();
  TextColumn get params => text().withDefault(const Constant('[]'))();
  TextColumn get bodyMode => text().withDefault(const Constant('none'))();
  TextColumn get body => text().withDefault(const Constant(''))();
  TextColumn get description => text().withDefault(const Constant(''))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Environments extends Table {
  TextColumn get id => text()();
  TextColumn get workspaceId => text()();
  TextColumn get name => text()();
  TextColumn get vars => text().withDefault(const Constant('[]'))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Globals extends Table {
  TextColumn get id => text()();
  TextColumn get vars => text().withDefault(const Constant('[]'))();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Publishes extends Table {
  TextColumn get collectionId => text()();
  TextColumn get docId => text()();
  TextColumn get password => text().withDefault(const Constant(''))();
  IntColumn get updateAt => integer()();

  @override
  Set<Column> get primaryKey => {collectionId};
}

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

class SyncState extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get baseJson => text()();
  IntColumn get syncedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class SyncConflicts extends Table {
  TextColumn get recordId => text()();
  TextColumn get json => text()();
  IntColumn get createAt => integer()();

  @override
  Set<Column> get primaryKey => {recordId};
}

class Tombstones extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  IntColumn get deletedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class KvEntry {
  KvEntry({
    required this.key,
    this.value = '',
    this.enabled = true,
    this.description = '',
    this.secret = false,
  });

  factory KvEntry.fromJson(Map<String, dynamic> json) => KvEntry(
        key: json['key'] as String? ?? '',
        value: json['value'] as String? ?? '',
        enabled: json['enabled'] as bool? ?? true,
        description: json['description'] as String? ?? '',
        secret: json['secret'] as bool? ?? false,
      );

  final String key;
  final String value;
  final bool enabled;
  final String description;
  final bool secret;

  Map<String, dynamic> toJson() => {
        'key': key,
        'value': value,
        'enabled': enabled,
        'description': description,
        if (secret) 'secret': true,
      };

  static List<KvEntry> listFromJson(String raw) {
    if (raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return [];
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(KvEntry.fromJson)
        .toList();
  }

  static String listToJson(List<KvEntry> entries) =>
      jsonEncode(entries.map((e) => e.toJson()).toList());
}

@DriftDatabase(tables: [
  Workspaces,
  Collections,
  Requests,
  Environments,
  Globals,
  Publishes,
  Settings,
  SyncState,
  SyncConflicts,
  Tombstones,
])
class AppDb extends _$AppDb {
  AppDb(super.executor, {int Function()? clock})
      : clock = clock ?? _systemClock;

  final int Function() clock;

  static int _systemClock() => DateTime.now().millisecondsSinceEpoch;

  static const _uuid = Uuid();
  static const globalsId = 'globals';
  static const msPerDay = 86400000;

  static const themeModeKey = 'themeMode';
  static const lastWorkspaceKey = 'lastWorkspace';
  static const lastRequestKeyPrefix = 'lastRequest:';
  static const activeEnvKeyPrefix = 'activeEnv:';
  static const paneWidthSidebarKey = 'paneWidth:sidebar';
  static const paneWidthListKey = 'paneWidth:list';
  static const requestTimeoutSecKey = 'requestTimeoutSec';
  static const followRedirectsKey = 'followRedirects';
  static const docsServerUrlKey = 'docsServerUrl';
  static const docsServerTokenKey = 'docsServerToken';
  static const tombstoneRetentionDaysKey = 'tombstoneRetentionDays';
  static const defaultTombstoneRetentionDays = 90;
  static const defaultRequestTimeoutSec = 30;

  static const syncProtocolKey = 'syncProtocol';
  static const syncAutoKey = 'syncAuto';
  static const syncServerUrlKey = 'syncServerUrl';
  static const syncServerUserKey = 'syncServerUser';
  static const syncServerTokenKey = 'syncServerToken';
  static const syncWebdavUrlKey = 'syncWebdavUrl';
  static const syncWebdavUserKey = 'syncWebdavUser';
  static const syncWebdavPassKey = 'syncWebdavPass';
  static const syncWebdavPathKey = 'syncWebdavPath';
  static const syncOssEndpointKey = 'syncOssEndpoint';
  static const syncOssBucketKey = 'syncOssBucket';
  static const syncOssAkKey = 'syncOssAk';
  static const syncOssSkKey = 'syncOssSk';
  static const syncOssPrefixKey = 'syncOssPrefix';
  static const syncPollMinutesKey = 'syncPollMinutes';
  static const syncDeviceIdKey = 'syncDeviceId';
  static const syncDeviceNameKey = 'syncDeviceName';
  static const syncManifestCacheKey = 'syncManifestCache';
  static const syncManifestEtagKey = 'syncManifestEtag';
  static const syncLastAtKey = 'syncLastAt';
  static const syncProtocolOff = 'off';
  static const syncProtocolWebdav = 'webdav';
  static const syncProtocolOss = 'oss';
  static const syncProtocolServer = 'server';
  static const syncPollMinutesMax = 1440;
  static const syncRequestTimeout = Duration(seconds: 15);

  static const grpcProtoSetKeyPrefix = 'grpcProtoSet:';
  static const grpcTargetKeyPrefix = 'grpcTarget:';
  static const grpcReflectMethodsKey = 'grpcReflectMethods';

  static const kindWorkspace = 'workspace';
  static const kindCollection = 'collection';
  static const kindRequest = 'request';
  static const kindEnvironment = 'environment';
  static const kindGlobals = 'globals';
  static const syncKinds = [
    kindWorkspace,
    kindCollection,
    kindRequest,
    kindEnvironment,
    kindGlobals,
  ];

  static QueryExecutor openExecutor({String name = 'postbaby'}) => driftDatabase(
        name: name,
        web: DriftWebOptions(
          sqlite3Wasm: Uri.parse('sqlite3.wasm'),
          driftWorker: Uri.parse('drift_worker.js'),
        ),
      );

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<String> setting(String key, {String fallback = ''}) async {
    final row = await (select(settings)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value ?? fallback;
  }

  Future<void> setSetting(String key, String value) => into(settings)
      .insertOnConflictUpdate(SettingsCompanion(
          key: Value(key), value: Value(value)));

  Future<Map<String, String>> settingsMap() async {
    final rows = await select(settings).get();
    return {for (final r in rows) r.key: r.value};
  }

  Future<List<Workspace>> workspacesOrdered() => (select(workspaces)
        ..orderBy([
          (t) => OrderingTerm.asc(t.sortKey),
          (t) => OrderingTerm.asc(t.createAt),
        ]))
      .get();

  Future<List<Collection>> collectionsOf(String workspaceId) =>
      (select(collections)
            ..where((t) => t.workspaceId.equals(workspaceId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.sortKey),
              (t) => OrderingTerm.asc(t.createAt),
            ]))
          .get();

  Future<List<Request>> requestsOf(String collectionId) => (select(requests)
        ..where((t) => t.collectionId.equals(collectionId))
        ..orderBy([
          (t) => OrderingTerm.asc(t.sortKey),
          (t) => OrderingTerm.asc(t.createAt),
        ]))
      .get();

  Future<List<Environment>> environmentsOf(String workspaceId) =>
      (select(environments)
            ..where((t) => t.workspaceId.equals(workspaceId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.sortKey),
              (t) => OrderingTerm.asc(t.createAt),
            ]))
          .get();

  Future<List<KvEntry>> globalVars() async {
    final row = await (select(globals)..where((t) => t.id.equals(globalsId)))
        .getSingleOrNull();
    return KvEntry.listFromJson(row?.vars ?? '[]');
  }

  Future<void> saveGlobalVars(List<KvEntry> vars) async {
    final now = clock();
    final existing =
        await (select(globals)..where((t) => t.id.equals(globalsId)))
            .getSingleOrNull();
    await into(globals).insertOnConflictUpdate(GlobalsCompanion(
      id: const Value(globalsId),
      vars: Value(KvEntry.listToJson(vars)),
      createAt: Value(existing?.createAt ?? now),
      updateAt: Value(now),
    ));
  }

  Future<String> createWorkspace(String name) async {
    final id = _uuid.v4();
    final now = clock();
    await into(workspaces).insert(WorkspacesCompanion.insert(
      id: id,
      name: name,
      createAt: now,
      updateAt: now,
    ));
    return id;
  }

  Future<void> renameWorkspace(String id, String name) =>
      (update(workspaces)..where((t) => t.id.equals(id))).write(
          WorkspacesCompanion(name: Value(name), updateAt: Value(clock())));

  Future<String> createCollection(String workspaceId, String name) async {
    final id = _uuid.v4();
    final now = clock();
    await into(collections).insert(CollectionsCompanion.insert(
      id: id,
      workspaceId: workspaceId,
      name: name,
      createAt: now,
      updateAt: now,
    ));
    return id;
  }

  Future<void> updateCollectionMeta(
          String id, String name, String description) =>
      (update(collections)..where((t) => t.id.equals(id))).write(
          CollectionsCompanion(
              name: Value(name),
              description: Value(description),
              updateAt: Value(clock())));

  Future<String> createRequest(String collectionId,
      {String name = 'New Request',
      String method = 'GET',
      String url = ''}) async {
    final id = _uuid.v4();
    final now = clock();
    await into(requests).insert(RequestsCompanion.insert(
      id: id,
      collectionId: collectionId,
      name: name,
      method: Value(method),
      url: Value(url),
      createAt: now,
      updateAt: now,
    ));
    return id;
  }

  Future<void> saveRequest(Request req) =>
      (update(requests)..where((t) => t.id.equals(req.id)))
          .write(req.toCompanion(false).copyWith(updateAt: Value(clock())));

  Future<String> createEnvironment(String workspaceId, String name,
      {List<KvEntry> vars = const []}) async {
    final id = _uuid.v4();
    final now = clock();
    await into(environments).insert(EnvironmentsCompanion.insert(
      id: id,
      workspaceId: workspaceId,
      name: name,
      vars: Value(KvEntry.listToJson(vars)),
      createAt: now,
      updateAt: now,
    ));
    return id;
  }

  Future<void> saveEnvironment(
          String id, String name, List<KvEntry> vars) =>
      (update(environments)..where((t) => t.id.equals(id))).write(
          EnvironmentsCompanion(
              name: Value(name),
              vars: Value(KvEntry.listToJson(vars)),
              updateAt: Value(clock())));

  Future<void> tombstone(String kind, String id) async {
    final now = clock();
    await into(tombstones).insertOnConflictUpdate(TombstonesCompanion(
      id: Value(id),
      kind: Value(kind),
      deletedAt: Value(now),
    ));
  }

  Future<void> deleteWorkspace(String id) async {
    await tombstone(kindWorkspace, id);
    for (final c in await collectionsOf(id)) {
      await deleteCollection(c.id);
    }
    for (final e in await environmentsOf(id)) {
      await tombstone(kindEnvironment, e.id);
      await (delete(environments)..where((t) => t.id.equals(e.id))).go();
    }
    await (delete(workspaces)..where((t) => t.id.equals(id))).go();
    await (delete(settings)
          ..where((t) => t.key.equals('$activeEnvKeyPrefix$id')))
        .go();
    await (delete(settings)
          ..where((t) => t.key.equals('$lastRequestKeyPrefix$id')))
        .go();
  }

  Future<void> deleteCollection(String id) async {
    await tombstone(kindCollection, id);
    for (final r in await requestsOf(id)) {
      await tombstone(kindRequest, r.id);
    }
    await (delete(requests)..where((t) => t.collectionId.equals(id))).go();
    await (delete(collections)..where((t) => t.id.equals(id))).go();
    await (delete(publishes)..where((t) => t.collectionId.equals(id))).go();
  }

  Future<void> deleteRequest(String id) async {
    await tombstone(kindRequest, id);
    await (delete(requests)..where((t) => t.id.equals(id))).go();
  }

  Future<Publishe?> publishFor(String collectionId) =>
      (select(publishes)..where((t) => t.collectionId.equals(collectionId)))
          .getSingleOrNull();

  Future<void> upsertPublish({
    required String collectionId,
    required String docId,
    String password = '',
  }) =>
      into(publishes).insertOnConflictUpdate(Publishe(
        collectionId: collectionId,
        docId: docId,
        password: password,
        updateAt: clock(),
      ));

  Future<void> removePublish(String collectionId) =>
      (delete(publishes)..where((t) => t.collectionId.equals(collectionId)))
          .go();

  Future<void> deleteEnvironment(String id) async {
    await tombstone(kindEnvironment, id);
    await (delete(environments)..where((t) => t.id.equals(id))).go();
  }

  Future<int> purgeExpiredTombstones() async {
    final days = int.tryParse(await setting(tombstoneRetentionDaysKey,
            fallback: '$defaultTombstoneRetentionDays')) ??
        defaultTombstoneRetentionDays;
    final cutoff = clock() - days * msPerDay;
    return (delete(tombstones)..where((t) => t.deletedAt.isSmallerThanValue(cutoff)))
        .go();
  }

  Future<void> ensureDeviceIdentity() async {
    if ((await setting(syncDeviceIdKey)).isEmpty) {
      await setSetting(syncDeviceIdKey, _uuid.v4());
    }
  }

  Future<String> deviceId() async {
    await ensureDeviceIdentity();
    return setting(syncDeviceIdKey);
  }

  Future<List<Collection>> allCollections() => select(collections).get();

  Future<List<Request>> allRequests() => select(requests).get();

  Future<List<Environment>> allEnvironments() => select(environments).get();

  Future<List<Global>> allGlobals() => select(globals).get();

  Future<Map<String, SyncStateData>> syncStateMap() async => {
        for (final row in await select(syncState).get()) row.id: row,
      };

  Future<void> setSyncState(
          String id, String kind, Map<String, dynamic> json) =>
      into(syncState).insertOnConflictUpdate(SyncStateCompanion(
        id: Value(id),
        kind: Value(kind),
        baseJson: Value(jsonEncode(json)),
        syncedAt: Value(clock()),
      ));

  Future<Set<String>> conflictIds() async =>
      (await select(syncConflicts).get()).map((r) => r.recordId).toSet();

  Future<Map<String, dynamic>?> getConflict(String id) async {
    final row = await (select(syncConflicts)
          ..where((t) => t.recordId.equals(id)))
        .getSingleOrNull();
    if (row == null) {
      return null;
    }
    return jsonDecode(row.json) as Map<String, dynamic>;
  }

  Future<void> setConflict(String id, Map<String, dynamic> payload) =>
      into(syncConflicts).insertOnConflictUpdate(SyncConflictsCompanion(
        recordId: Value(id),
        json: Value(jsonEncode(payload)),
        createAt: Value(clock()),
      ));

  Future<void> removeConflict(String id) =>
      (delete(syncConflicts)..where((t) => t.recordId.equals(id))).go();

  Future<List<Tombstone>> listTombstones() => select(tombstones).get();

  Future<void> addTombstoneAt(String id, String kind, int deletedAt) =>
      into(tombstones).insertOnConflictUpdate(TombstonesCompanion(
        id: Value(id),
        kind: Value(kind),
        deletedAt: Value(deletedAt),
      ));

  Future<void> removeTombstone(String id) =>
      (delete(tombstones)..where((t) => t.id.equals(id))).go();

  Future<void> applyRemoteWorkspace(RemoteWorkspaceFields f) =>
      into(workspaces).insertOnConflictUpdate(WorkspacesCompanion(
        id: Value(f.id),
        name: Value(f.name),
        sortKey: Value(f.sortKey),
        createAt: Value(f.createAt),
        updateAt: Value(f.updateAt),
      ));

  Future<void> applyRemoteCollection(
          String id,
          String workspaceId,
          String name,
          String description,
          int? sortKey,
          int createAt,
          int updateAt) =>
      into(collections).insertOnConflictUpdate(CollectionsCompanion(
        id: Value(id),
        workspaceId: Value(workspaceId),
        name: Value(name),
        description: Value(description),
        sortKey: Value(sortKey),
        createAt: Value(createAt),
        updateAt: Value(updateAt),
      ));

  Future<void> applyRemoteRequest(Request row) =>
      into(requests).insertOnConflictUpdate(row.toCompanion(false));

  Future<void> applyRemoteEnvironment(
          String id,
          String workspaceId,
          String name,
          String varsJson,
          int? sortKey,
          int createAt,
          int updateAt) =>
      into(environments).insertOnConflictUpdate(EnvironmentsCompanion(
        id: Value(id),
        workspaceId: Value(workspaceId),
        name: Value(name),
        vars: Value(varsJson),
        sortKey: Value(sortKey),
        createAt: Value(createAt),
        updateAt: Value(updateAt),
      ));

  Future<void> applyRemoteGlobals(
          String id, String varsJson, int createAt, int updateAt) =>
      into(globals).insertOnConflictUpdate(GlobalsCompanion(
        id: Value(id),
        vars: Value(varsJson),
        createAt: Value(createAt),
        updateAt: Value(updateAt),
      ));

  Future<void> applyRemoteHardDelete(String kind, String id) async {
    switch (kind) {
      case kindWorkspace:
        await (delete(workspaces)..where((t) => t.id.equals(id))).go();
      case kindCollection:
        await (delete(collections)..where((t) => t.id.equals(id))).go();
        await (delete(publishes)..where((t) => t.collectionId.equals(id))).go();
      case kindRequest:
        await (delete(requests)..where((t) => t.id.equals(id))).go();
      case kindEnvironment:
        await (delete(environments)..where((t) => t.id.equals(id))).go();
      case kindGlobals:
        await (delete(globals)..where((t) => t.id.equals(id))).go();
    }
    await (delete(syncState)..where((t) => t.id.equals(id))).go();
    await removeConflict(id);
  }

  Future<void> wipeForRebuild() async {
    await delete(requests).go();
    await delete(collections).go();
    await delete(environments).go();
    await delete(globals).go();
    await delete(workspaces).go();
    await delete(publishes).go();
    await delete(syncState).go();
    await delete(syncConflicts).go();
    await delete(tombstones).go();
  }
}

class RemoteWorkspaceFields {
  RemoteWorkspaceFields({
    required this.id,
    required this.name,
    this.sortKey,
    required this.createAt,
    required this.updateAt,
  });

  final String id;
  final String name;
  final int? sortKey;
  final int createAt;
  final int updateAt;
}