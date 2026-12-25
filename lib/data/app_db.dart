import 'dart:convert';
import 'dart:developer' as developer;

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import 'db_path_stub.dart' if (dart.library.io) 'db_path_io.dart';

part 'app_db.g.dart';

class Workspaces extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();
  IntColumn get syncModifiedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_collections_workspace', columns: {#workspaceId})
class Collections extends Table {
  TextColumn get id => text()();
  TextColumn get workspaceId => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get folderDocs => text().withDefault(const Constant('{}'))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();
  IntColumn get syncModifiedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_requests_collection', columns: {#collectionId})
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
  TextColumn get examples => text().withDefault(const Constant('[]'))();
  TextColumn get folderPath => text().withDefault(const Constant('[]'))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();
  IntColumn get syncModifiedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@TableIndex(name: 'idx_environments_workspace', columns: {#workspaceId})
class Environments extends Table {
  TextColumn get id => text()();
  TextColumn get workspaceId => text()();
  TextColumn get name => text()();
  TextColumn get vars => text().withDefault(const Constant('[]'))();
  IntColumn get sortKey => integer().nullable()();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();
  IntColumn get syncModifiedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Globals extends Table {
  TextColumn get id => text()();
  TextColumn get vars => text().withDefault(const Constant('[]'))();
  IntColumn get createAt => integer()();
  IntColumn get updateAt => integer()();
  IntColumn get syncModifiedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Publishes extends Table {
  TextColumn get collectionId => text()();
  TextColumn get docId => text()();
  TextColumn get password => text().withDefault(const Constant(''))();
  IntColumn get updateAt => integer()();
  IntColumn get refreshHours =>
      integer().withDefault(const Constant(defaultDocRefreshHours))();

  @override
  Set<Column> get primaryKey => {collectionId};
}

const defaultDocRefreshHours = 3;

const docRefreshChoices = [
  (hours: defaultDocRefreshHours, label: '每 3 小时'),
  (hours: 1, label: '每 1 小时'),
  (hours: 6, label: '每 6 小时'),
  (hours: 12, label: '每 12 小时'),
  (hours: 24, label: '每 24 小时'),
  (hours: 0, label: '关闭'),
];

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

@TableIndex(name: 'idx_history_record', columns: {#recordId, #createAt})
@TableIndex(name: 'idx_history_create', columns: {#createAt})
class HistoryEntries extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get recordId => text()();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get op => text()();
  TextColumn get json => text()();
  IntColumn get size => integer()();
  IntColumn get createAt => integer()();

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

  static List<String> decodeFolderPath(String raw) {
    if (raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return [];
    }
    return [for (final segment in decoded) '$segment'];
  }

  static String listToJson(List<KvEntry> entries) =>
      jsonEncode(entries.map((e) => e.toJson()).toList());
}

class FolderDocs {
  static String keyOf(List<String> path) => path.join('/');

  static Map<String, String> decode(String raw) {
    if (raw.isEmpty) {
      return {};
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return {};
    }
    if (decoded is! Map) {
      return {};
    }
    return {
      for (final entry in decoded.entries)
        if ('${entry.key}'.isNotEmpty && entry.value is String)
          '${entry.key}': entry.value as String,
    };
  }

  static String encode(Map<String, String> docs) {
    final keys = docs.keys.where((k) => k.isNotEmpty).toList()..sort();
    if (keys.isEmpty) {
      return '{}';
    }
    return jsonEncode({
      for (final key in keys)
        if (docs[key]!.isNotEmpty) key: docs[key],
    });
  }
}

class RequestExample {
  RequestExample({
    required this.id,
    required this.name,
    this.status = 0,
    this.statusText = '',
    this.headers = const [],
    this.body = '',
    required this.createAt,
    required this.updateAt,
  });

  factory RequestExample.fromJson(Map<String, dynamic> json) => RequestExample(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        status: (json['status'] as num?)?.toInt() ?? 0,
        statusText: json['statusText'] as String? ?? '',
        headers: [
          for (final h in (json['headers'] as List? ?? []).whereType<Map>())
            {'key': '${h['key'] ?? ''}', 'value': '${h['value'] ?? ''}'},
        ],
        body: json['body'] as String? ?? '',
        createAt: (json['createAt'] as num?)?.toInt() ?? 0,
        updateAt: (json['updateAt'] as num?)?.toInt() ?? 0,
      );

  static const maxPerRequest = 20;

  final String id;
  final String name;
  final int status;
  final String statusText;
  final List<Map<String, String>> headers;
  final String body;
  final int createAt;
  final int updateAt;

  RequestExample copyWith({String? name, String? body, int? updateAt}) =>
      RequestExample(
        id: id,
        name: name ?? this.name,
        status: status,
        statusText: statusText,
        headers: headers,
        body: body ?? this.body,
        createAt: createAt,
        updateAt: updateAt ?? this.updateAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'status': status,
        if (statusText.isNotEmpty) 'statusText': statusText,
        'headers': headers,
        'body': body,
        'createAt': createAt,
        'updateAt': updateAt,
      };

  static List<RequestExample> listFromJson(String raw) {
    if (raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return [];
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(RequestExample.fromJson)
        .toList();
  }

  static String listToJson(List<RequestExample> examples) =>
      jsonEncode(examples.map((e) => e.toJson()).toList());
}

class HeaderPreset {
  HeaderPreset({this.name = '', required this.key, this.value = ''});

  factory HeaderPreset.fromJson(Map<String, dynamic> json) => HeaderPreset(
        name: json['name'] as String? ?? '',
        key: json['key'] as String? ?? '',
        value: json['value'] as String? ?? '',
      );

  final String name;
  final String key;
  final String value;

  String get menuLabel {
    if (name.isNotEmpty) {
      return name;
    }
    return value.isEmpty ? key : '$key: $value';
  }

  Map<String, dynamic> toJson() => {
        if (name.isNotEmpty) 'name': name,
        'key': key,
        'value': value,
      };
}

class HeaderPresets {
  static List<HeaderPreset> decode(String raw) {
    if (raw.isEmpty) {
      return [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return [];
    }
    return [
      for (final item in decoded.whereType<Map<String, dynamic>>())
        HeaderPreset.fromJson(item),
    ];
  }

  static String encode(List<HeaderPreset> presets) =>
      jsonEncode(presets.map((preset) => preset.toJson()).toList());

  static List<KvEntry> apply(List<KvEntry> headers, HeaderPreset preset) {
    final index = headers.indexWhere((header) => header.key == preset.key);
    if (index < 0) {
      return [...headers, KvEntry(key: preset.key, value: preset.value)];
    }
    final existing = headers[index];
    return [
      for (var i = 0; i < headers.length; i++)
        if (i == index)
          KvEntry(
            key: existing.key,
            value: preset.value,
            enabled: true,
            description: existing.description,
            secret: existing.secret,
          )
        else
          headers[i],
    ];
  }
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
  HistoryEntries,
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
  static const headerPresetsKeyPrefix = 'headerPresets:';
  static const collapsedCollectionKeyPrefix = 'collectionCollapsed:';
  static const collapsedFolderKeyPrefix = 'folderCollapsed:';
  static const paneWidthListKey = 'paneWidth:list';
  static const snippetOpenKey = 'snippetOpen';
  static const snippetCollapsedKey = 'snippetCollapsed';
  static const snippetLangKey = 'snippetLang';
  static const snippetWidthKey = 'paneWidth:snippet';
  static const paneRatioEditorKey = 'paneRatio:editor';
  static const windowBoundsKey = 'window:bounds';
  static const windowMaximizedKey = 'window:maximized';
  static const requestTimeoutSecKey = 'requestTimeoutSec';
  static const followRedirectsKey = 'followRedirects';
  static const autoSaveKey = 'autoSave';
  static const manageApiEnabledKey = 'manageApiEnabled';
  static const manageApiPortKey = 'manageApiPort';
  static const defaultManageApiPort = 8788;
  static const manageApiPortMin = 1024;
  static const manageApiPortMax = 65535;
  static const docsServerUrlKey = 'docsServerUrl';
  static const docsServerTokenKey = 'docsServerToken';
  static const docsPublishKeyPrefix = 'docsPublish:';
  static const tombstoneRetentionDaysKey = 'tombstoneRetentionDays';
  static const defaultTombstoneRetentionDays = 90;
  static const defaultRequestTimeoutSec = 30;

  static const historyRetentionDaysKey = 'historyRetentionDays';
  static const historyMaxMbKey = 'historyMaxMb';
  static const defaultHistoryRetentionDays = 90;
  static const defaultHistoryMaxMb = 200;
  static const historyRetentionDaysMax = 3650;
  static const historyMaxMbMax = 2048;
  static const historyPageSize = 200;
  static const historyOpCreate = 'create';
  static const historyOpSave = 'save';
  static const historyOpDelete = 'delete';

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
  static const syncSegMigratedKey = 'syncSegMigrated';
  static const syncLegacyImportedKey = 'syncLegacyImported';
  static const syncUploadCursorMsKey = 'syncUploadCursorMs';
  static const syncDeviceSeqPrefix = 'syncDeviceSeq:';
  static const syncLastCompactAtKey = 'syncLastCompactAt';
  static const syncSegRetentionDays = 90;
  static const syncPushBatchLimit = 500;
  static const syncCompactIntervalMs = 24 * 3600 * 1000;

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

  static void nativeSetup(CommonDatabase db) {
    db.execute('PRAGMA busy_timeout = 5000');
    final rows = db.select('PRAGMA journal_mode = WAL');
    final mode = rows.isEmpty ? '' : '${rows.first['journal_mode']}';
    if (mode != 'wal') {
      developer.log('fail, WAL 开启失败仍用回滚日志, mode: $mode');
    }
  }

  static QueryExecutor openExecutor({String name = 'postbaby'}) => driftDatabase(
        name: name,
        native: DriftNativeOptions(
          databasePath: () => resolveNativeDatabasePath(name),
          setup: nativeSetup,
        ),
        web: DriftWebOptions(
          sqlite3Wasm: Uri.parse('sqlite3.wasm'),
          driftWorker: Uri.parse('drift_worker.js'),
        ),
      );

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
        onUpgrade: (m, from, to) async {
          if (from < 2 && !await _tableExists('history_entries')) {
            await m.createTable(historyEntries);
          }
          if (from < 3 && !await _columnExists('requests', 'folder_path')) {
            await m.addColumn(requests, requests.folderPath);
          }
          if (from < 4 && !await _columnExists('requests', 'examples')) {
            await m.addColumn(requests, requests.examples);
          }
          if (from < 7 && !await _columnExists('collections', 'folder_docs')) {
            await m.addColumn(collections, collections.folderDocs);
          }
          if (!await _columnExists('publishes', 'refresh_hours')) {
            await m.addColumn(publishes, publishes.refreshHours);
          }
          if (from < 8) {
            for (final table in [
              'workspaces',
              'collections',
              'requests',
              'environments',
              'globals',
            ]) {
              if (!await _columnExists(table, 'sync_modified_at')) {
                await customStatement(
                    'ALTER TABLE $table ADD COLUMN sync_modified_at INTEGER');
              }
              await customStatement(
                  'UPDATE $table SET sync_modified_at = update_at WHERE sync_modified_at IS NULL');
            }
            await customStatement(
                'UPDATE workspaces SET sync_modified_at = MAX(sync_modified_at, COALESCE((SELECT MAX(deleted_at) FROM tombstones WHERE tombstones.id = workspaces.id), 0))');
            await customStatement(
                'UPDATE collections SET sync_modified_at = MAX(sync_modified_at, COALESCE((SELECT MAX(deleted_at) FROM tombstones WHERE tombstones.id = collections.id), 0))');
            await customStatement(
                'UPDATE requests SET sync_modified_at = MAX(sync_modified_at, COALESCE((SELECT MAX(deleted_at) FROM tombstones WHERE tombstones.id = requests.id), 0))');
            await customStatement(
                'UPDATE environments SET sync_modified_at = MAX(sync_modified_at, COALESCE((SELECT MAX(deleted_at) FROM tombstones WHERE tombstones.id = environments.id), 0))');
            await customStatement(
                'UPDATE globals SET sync_modified_at = MAX(sync_modified_at, COALESCE((SELECT MAX(deleted_at) FROM tombstones WHERE tombstones.id = globals.id), 0))');
          }
          if (from < 5) {
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_collections_workspace ON collections (workspace_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_requests_collection ON requests (collection_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_environments_workspace ON environments (workspace_id)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_history_record ON history_entries (record_id, create_at)');
            await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_history_create ON history_entries (create_at)');
          }
        },
      );

  Future<bool> _tableExists(String table) async {
    final rows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      variables: [Variable<String>(table)],
    ).get();
    return rows.isNotEmpty;
  }

  Future<bool> _columnExists(String table, String column) async {
    final rows = await customSelect('PRAGMA table_info($table)').get();
    return rows.any((r) => r.data['name'] == column);
  }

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
    final varsJson = KvEntry.listToJson(vars);
    await into(globals).insertOnConflictUpdate(GlobalsCompanion(
      id: const Value(globalsId),
      vars: Value(varsJson),
      createAt: Value(existing?.createAt ?? now),
      updateAt: Value(now),
      syncModifiedAt: Value(now),
    ));
    await _recordSave(
        kindGlobals,
        globalsId,
        'Globals',
        existing == null
            ? null
            : _globalsContent(existing.id, existing.vars, existing.createAt),
        _globalsContent(globalsId, varsJson, existing?.createAt ?? now));
  }

  Future<String> createWorkspace(String name) async {
    final id = _uuid.v4();
    final now = clock();
    await into(workspaces).insert(WorkspacesCompanion.insert(
      id: id,
      name: name,
      createAt: now,
      updateAt: now,
      syncModifiedAt: Value(now),
    ));
    await _recordHistory(
        kindWorkspace, id, name, historyOpCreate, _wsContent(id, name, null, now));
    return id;
  }

  Future<void> renameWorkspace(String id, String name) async {
    final existing =
        await (select(workspaces)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    await (update(workspaces)..where((t) => t.id.equals(id))).write(
        WorkspacesCompanion(
            name: Value(name),
            updateAt: Value(clock()),
            syncModifiedAt: Value(clock())));
    if (existing != null) {
      await _recordSave(
          kindWorkspace,
          id,
          name,
          _wsContent(existing.id, existing.name, existing.sortKey,
              existing.createAt),
          _wsContent(id, name, existing.sortKey, existing.createAt));
    }
  }

  Future<String> createCollection(String workspaceId, String name) async {
    final id = _uuid.v4();
    final now = clock();
    await into(collections).insert(CollectionsCompanion.insert(
      id: id,
      workspaceId: workspaceId,
      name: name,
      createAt: now,
      updateAt: now,
      syncModifiedAt: Value(now),
    ));
    await _recordHistory(kindCollection, id, name, historyOpCreate,
        _colContent(id, workspaceId, name, '', null, now));
    return id;
  }

  Future<void> updateCollectionMeta(
      String id, String name, String description) async {
    final existing =
        await (select(collections)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    await (update(collections)..where((t) => t.id.equals(id))).write(
        CollectionsCompanion(
            name: Value(name),
            description: Value(description),
            updateAt: Value(clock()),
            syncModifiedAt: Value(clock())));
    if (existing != null) {
      await _recordSave(
          kindCollection,
          id,
          name,
          _colContent(
              existing.id,
              existing.workspaceId,
              existing.name,
              existing.description,
              existing.sortKey,
              existing.createAt,
              existing.folderDocs),
          _colContent(id, existing.workspaceId, name, description,
              existing.sortKey, existing.createAt, existing.folderDocs));
    }
  }

  Future<void> updateFolderDoc(
      String collectionId, List<String> path, String description) async {
    final existing = await collectionById(collectionId);
    if (existing == null) {
      developer.log('skip, 集合不存在无法写文件夹说明, collectionId: $collectionId');
      return;
    }
    final docs = FolderDocs.decode(existing.folderDocs);
    final key = FolderDocs.keyOf(path);
    if (description.isEmpty) {
      docs.remove(key);
    } else {
      docs[key] = description;
    }
    final encoded = FolderDocs.encode(docs);
    if (encoded == FolderDocs.encode(FolderDocs.decode(existing.folderDocs))) {
      developer.log('skip, 文件夹说明未变化不写库, collectionId: $collectionId, key: $key');
      return;
    }
    await (update(collections)..where((t) => t.id.equals(collectionId))).write(
        CollectionsCompanion(
            folderDocs: Value(encoded),
            updateAt: Value(clock()),
            syncModifiedAt: Value(clock())));
    await _recordSave(
        kindCollection,
        collectionId,
        existing.name,
        _colContent(
            existing.id,
            existing.workspaceId,
            existing.name,
            existing.description,
            existing.sortKey,
            existing.createAt,
            existing.folderDocs),
        _colContent(
            existing.id,
            existing.workspaceId,
            existing.name,
            existing.description,
            existing.sortKey,
            existing.createAt,
            encoded));
    developer.log(
        'done, 文件夹说明已保存, collectionId: $collectionId, key: $key, length: ${description.length}');
  }

  Future<bool> renameFolder(
      String collectionId, List<String> path, String newName) async {
    final trimmed = newName.trim();
    final invalid = trimmed.isEmpty ||
        trimmed.contains('/') ||
        trimmed.contains('\r') ||
        trimmed.contains('\n');
    if (path.isEmpty || invalid) {
      developer.log(
          'skip, 文件夹改名参数非法, collectionId: $collectionId, path: $path, newName: $newName');
      return false;
    }
    final existing = await collectionById(collectionId);
    if (existing == null) {
      developer.log(
          'skip, 集合不存在无法文件夹改名, collectionId: $collectionId');
      return false;
    }
    if (trimmed == path.last) {
      developer.log('skip, 文件夹新旧名相同不写库, key: ${FolderDocs.keyOf(path)}');
      return false;
    }
    final items = await requestsOf(collectionId);
    final paths = {
      for (final r in items)
        FolderDocs.keyOf(KvEntry.decodeFolderPath(r.folderPath)),
    };
    final parentKey = FolderDocs.keyOf(path.sublist(0, path.length - 1));
    final siblingKeys = <String>{
      for (final key in paths)
        if (key.isNotEmpty &&
            (key.contains('/')
                    ? key.substring(0, key.lastIndexOf('/'))
                    : '') ==
                parentKey)
          key,
    };
    final target = [...path.sublist(0, path.length - 1), trimmed];
    final targetKey = FolderDocs.keyOf(target);
    bool clash = siblingKeys.contains(targetKey);
    if (!clash) {
      for (final key in paths) {
        if (key.startsWith('$targetKey/')) {
          clash = true;
          break;
        }
      }
    }
    if (clash) {
      developer.log(
          'skip, 目标名与既有文件夹冲突, collectionId: $collectionId, targetKey: $targetKey');
      return false;
    }
    final oldKey = FolderDocs.keyOf(path);
    var moved = 0;
    for (final r in items) {
      final requestPath = KvEntry.decodeFolderPath(r.folderPath);
      if (requestPath.length < path.length ||
          FolderDocs.keyOf(requestPath.sublist(0, path.length)) != oldKey) {
        continue;
      }
      final rewritten = [...target, ...requestPath.sublist(path.length)];
      await saveRequest(
          r.copyWith(folderPath: jsonEncode(rewritten)));
      moved++;
    }
    final docs = FolderDocs.decode(existing.folderDocs);
    final migrated = <String, String>{};
    for (final entry in docs.entries) {
      if (entry.key == oldKey) {
        migrated[targetKey] = entry.value;
      } else if (entry.key.startsWith('$oldKey/')) {
        migrated['$targetKey${entry.key.substring(oldKey.length)}'] =
            entry.value;
      } else {
        migrated[entry.key] = entry.value;
      }
    }
    final encoded = FolderDocs.encode(migrated);
    if (moved > 0 || encoded != existing.folderDocs) {
      await (update(collections)..where((t) => t.id.equals(collectionId)))
          .write(CollectionsCompanion(
              folderDocs: Value(encoded),
              updateAt: Value(clock()),
              syncModifiedAt: Value(clock())));
      await _recordSave(
          kindCollection,
          collectionId,
          existing.name,
          _colContent(
              existing.id,
              existing.workspaceId,
              existing.name,
              existing.description,
              existing.sortKey,
              existing.createAt,
              existing.folderDocs),
          _colContent(
              existing.id,
              existing.workspaceId,
              existing.name,
              existing.description,
              existing.sortKey,
              existing.createAt,
              encoded));
    }
    final settings = await settingsMap();
    final prefix = '$collapsedFolderKeyPrefix$collectionId/';
    for (final entry in settings.entries) {
      if (!entry.key.startsWith(prefix)) {
        continue;
      }
      final folderKey = entry.key.substring(prefix.length);
      if (folderKey != oldKey && !folderKey.startsWith('$oldKey/')) {
        continue;
      }
      final migratedKey =
          '$targetKey${folderKey.substring(oldKey.length)}';
      await (delete(this.settings)
            ..where((t) => t.key.equals(entry.key)))
          .go();
      await setSetting('$prefix$migratedKey', entry.value);
    }
    developer.log(
        'done, 文件夹改名, collectionId: $collectionId, oldKey: $oldKey, newKey: $targetKey, movedRequests: $moved');
    return true;
  }

  Future<bool> reorderCollection(String id, int target) async {
    final row = await (select(collections)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) {
      developer.log('skip, 集合不存在无法排序, id: $id');
      return false;
    }
    final siblings = await collectionsOf(row.workspaceId);
    final index = siblings.indexWhere((c) => c.id == id);
    if (target < 0 || target >= siblings.length || target == index) {
      developer.log(
          'skip, 集合排序目标无效, id: $id, index: $index, target: $target, total: ${siblings.length}');
      return false;
    }
    final reordered = [...siblings];
    reordered.removeAt(index);
    reordered.insert(target, row);
    for (var i = 0; i < reordered.length; i++) {
      final c = reordered[i];
      if (c.sortKey == i) {
        continue;
      }
      await (update(collections)..where((t) => t.id.equals(c.id))).write(
          CollectionsCompanion(
              sortKey: Value(i),
              updateAt: Value(clock()),
              syncModifiedAt: Value(clock())));
      await _recordSave(
          kindCollection,
          c.id,
          c.name,
          _colContent(c.id, c.workspaceId, c.name, c.description, c.sortKey,
              c.createAt, c.folderDocs),
          _colContent(c.id, c.workspaceId, c.name, c.description, i,
              c.createAt, c.folderDocs));
    }
    developer.log('done, 集合排序, id: $id, index: $index -> $target');
    return true;
  }

  Future<String> createRequest(String collectionId,
      {String? id,
      String name = 'New Request',
      String method = 'GET',
      String url = '',
      String headers = '[]',
      String params = '[]',
      String bodyMode = 'none',
      String body = '',
      String description = '',
      String examples = '[]',
      String folderPath = '[]'}) async {
    final requestId = id ?? _uuid.v4();
    final now = clock();
    await into(requests).insert(RequestsCompanion.insert(
      id: requestId,
      collectionId: collectionId,
      name: name,
      method: Value(method),
      url: Value(url),
      headers: Value(headers),
      params: Value(params),
      bodyMode: Value(bodyMode),
      body: Value(body),
      description: Value(description),
      examples: Value(examples),
      folderPath: Value(folderPath),
      createAt: now,
      updateAt: now,
      syncModifiedAt: Value(now),
    ));
    final created = await (select(requests)
          ..where((t) => t.id.equals(requestId)))
        .getSingle();
    await _recordHistory(
        kindRequest, requestId, name, historyOpCreate, _reqContent(created));
    return requestId;
  }

  Future<void> saveRequest(Request req) async {
    final existing =
        await (select(requests)..where((t) => t.id.equals(req.id)))
            .getSingleOrNull();
    await (update(requests)..where((t) => t.id.equals(req.id)))
        .write(req.toCompanion(false).copyWith(
            updateAt: Value(clock()), syncModifiedAt: Value(clock())));
    await _recordSave(kindRequest, req.id, req.name,
        existing == null ? null : _reqContent(existing), _reqContent(req));
  }

  Future<bool> reorderRequest(String id, int target) async {
    final row = await (select(requests)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) {
      developer.log('skip, 请求不存在无法排序, id: $id');
      return false;
    }
    final siblings = await requestsOf(row.collectionId);
    final index = siblings.indexWhere((r) => r.id == id);
    if (target < 0 || target >= siblings.length || target == index) {
      developer.log(
          'skip, 请求排序目标无效, id: $id, index: $index, target: $target, total: ${siblings.length}');
      return false;
    }
    final reordered = [...siblings];
    reordered.removeAt(index);
    reordered.insert(target, row);
    for (var i = 0; i < reordered.length; i++) {
      final r = reordered[i];
      if (r.sortKey == i) {
        continue;
      }
      await (update(requests)..where((t) => t.id.equals(r.id))).write(
          RequestsCompanion(
              sortKey: Value(i),
              updateAt: Value(clock()),
              syncModifiedAt: Value(clock())));
      await _recordSave(kindRequest, r.id, r.name, _reqContent(r),
          _reqContent(r.copyWith(sortKey: Value(i))));
    }
    developer.log('done, 请求排序, id: $id, index: $index -> $target');
    return true;
  }

  Future<String> createEnvironment(String workspaceId, String name,
      {List<KvEntry> vars = const []}) async {
    final id = _uuid.v4();
    final now = clock();
    final varsJson = KvEntry.listToJson(vars);
    await into(environments).insert(EnvironmentsCompanion.insert(
      id: id,
      workspaceId: workspaceId,
      name: name,
      vars: Value(varsJson),
      createAt: now,
      updateAt: now,
      syncModifiedAt: Value(now),
    ));
    await _recordHistory(kindEnvironment, id, name, historyOpCreate,
        _envContent(id, workspaceId, name, varsJson, null, now));
    return id;
  }

  Future<void> saveEnvironment(
      String id, String name, List<KvEntry> vars) async {
    final existing =
        await (select(environments)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    final varsJson = KvEntry.listToJson(vars);
    await (update(environments)..where((t) => t.id.equals(id))).write(
        EnvironmentsCompanion(
            name: Value(name),
            vars: Value(varsJson),
            updateAt: Value(clock()),
            syncModifiedAt: Value(clock())));
    if (existing != null) {
      await _recordSave(
          kindEnvironment,
          id,
          name,
          _envContent(existing.id, existing.workspaceId, existing.name,
              existing.vars, existing.sortKey, existing.createAt),
          _envContent(id, existing.workspaceId, name, varsJson,
              existing.sortKey, existing.createAt));
    }
  }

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
    final ws = await (select(workspaces)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (ws != null) {
      await _recordHistory(kindWorkspace, id, ws.name, historyOpDelete,
          _wsContent(ws.id, ws.name, ws.sortKey, ws.createAt));
    }
    for (final c in await collectionsOf(id)) {
      await deleteCollection(c.id);
    }
    for (final e in await environmentsOf(id)) {
      await tombstone(kindEnvironment, e.id);
      await _recordHistory(kindEnvironment, e.id, e.name, historyOpDelete,
          _envContent(e.id, e.workspaceId, e.name, e.vars, e.sortKey,
              e.createAt));
      await (delete(environments)..where((t) => t.id.equals(e.id))).go();
    }
    await (delete(workspaces)..where((t) => t.id.equals(id))).go();
    await (delete(settings)
          ..where((t) => t.key.equals('$activeEnvKeyPrefix$id')))
        .go();
    await (delete(settings)
          ..where((t) => t.key.equals('$lastRequestKeyPrefix$id')))
        .go();
    await (delete(settings)
          ..where((t) => t.key.equals('$headerPresetsKeyPrefix$id')))
        .go();
  }

  Future<void> deleteCollection(String id) async {
    await tombstone(kindCollection, id);
    final col = await (select(collections)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (col != null) {
      await _recordHistory(kindCollection, id, col.name, historyOpDelete,
          _colContent(col.id, col.workspaceId, col.name, col.description,
              col.sortKey, col.createAt, col.folderDocs));
    }
    for (final r in await requestsOf(id)) {
      await tombstone(kindRequest, r.id);
      await _recordHistory(
          kindRequest, r.id, r.name, historyOpDelete, _reqContent(r));
    }
    await (delete(requests)..where((t) => t.collectionId.equals(id))).go();
    await (delete(collections)..where((t) => t.id.equals(id))).go();
    await (delete(publishes)..where((t) => t.collectionId.equals(id))).go();
    await (delete(settings)
          ..where((t) =>
              t.key.equals('$collapsedCollectionKeyPrefix$id') |
              t.key.like('$collapsedFolderKeyPrefix$id/%') |
              t.key.equals('$docsPublishKeyPrefix$id')))
        .go();
  }

  Future<Collection?> collectionById(String id) =>
      (select(collections)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> deleteRequest(String id) async {
    await tombstone(kindRequest, id);
    final req = await (select(requests)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (req != null) {
      await _recordHistory(
          kindRequest, id, req.name, historyOpDelete, _reqContent(req));
    }
    await (delete(requests)..where((t) => t.id.equals(id))).go();
  }

  Future<Publishe?> publishFor(String collectionId) =>
      (select(publishes)..where((t) => t.collectionId.equals(collectionId)))
          .getSingleOrNull();

  Future<List<Publishe>> allPublishes() => select(publishes).get();

  Future<void> upsertPublish({
    required String collectionId,
    required String docId,
    String password = '',
    int refreshHours = defaultDocRefreshHours,
  }) =>
      into(publishes).insertOnConflictUpdate(Publishe(
        collectionId: collectionId,
        docId: docId,
        password: password,
        updateAt: clock(),
        refreshHours: refreshHours,
      ));

  Future<void> removePublish(String collectionId) =>
      (delete(publishes)..where((t) => t.collectionId.equals(collectionId)))
          .go();

  Future<void> deleteEnvironment(String id) async {
    await tombstone(kindEnvironment, id);
    final env = await (select(environments)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (env != null) {
      await _recordHistory(kindEnvironment, id, env.name, historyOpDelete,
          _envContent(env.id, env.workspaceId, env.name, env.vars,
              env.sortKey, env.createAt));
    }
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

  Map<String, dynamic> _wsContent(
          String id, String name, int? sortKey, int createAt) =>
      {'id': id, 'name': name, 'sortKey': sortKey, 'createAt': createAt};

  Map<String, dynamic> _colContent(String id, String workspaceId, String name,
          String description, int? sortKey, int createAt,
          [String folderDocs = '{}']) =>
      {
        'id': id,
        'workspaceId': workspaceId,
        'name': name,
        'description': description,
        'folderDocs': folderDocs,
        'sortKey': sortKey,
        'createAt': createAt,
      };

  Map<String, dynamic> _reqContent(Request r) => {
        'id': r.id,
        'collectionId': r.collectionId,
        'name': r.name,
        'method': r.method,
        'url': r.url,
        'headers': r.headers,
        'params': r.params,
        'bodyMode': r.bodyMode,
        'body': r.body,
        'description': r.description,
        'examples': r.examples,
        'folderPath': r.folderPath,
        'sortKey': r.sortKey,
        'createAt': r.createAt,
      };

  Map<String, dynamic> _envContent(String id, String workspaceId, String name,
          String vars, int? sortKey, int createAt) =>
      {
        'id': id,
        'workspaceId': workspaceId,
        'name': name,
        'vars': vars,
        'sortKey': sortKey,
        'createAt': createAt,
      };

  Map<String, dynamic> _globalsContent(String id, String vars, int createAt) =>
      {'id': id, 'vars': vars, 'createAt': createAt};

  Future<void> _recordHistory(String kind, String recordId, String name,
      String op, Map<String, dynamic> content) async {
    final json = jsonEncode(content);
    await into(historyEntries).insert(HistoryEntriesCompanion.insert(
      id: _uuid.v4(),
      kind: kind,
      recordId: recordId,
      name: Value(name),
      op: op,
      json: json,
      size: utf8.encode(json).length,
      createAt: clock(),
    ));
    await purgeHistory();
  }

  Future<void> _recordSave(
      String kind,
      String recordId,
      String name,
      Map<String, dynamic>? oldContent,
      Map<String, dynamic> newContent) async {
    if (oldContent != null &&
        jsonEncode(oldContent) == jsonEncode(newContent)) {
      return;
    }
    await _recordHistory(
        kind,
        recordId,
        name,
        oldContent == null ? historyOpCreate : historyOpSave,
        newContent);
  }

  Future<int> purgeHistory() async {
    final days = int.tryParse(await setting(historyRetentionDaysKey,
            fallback: '$defaultHistoryRetentionDays')) ??
        defaultHistoryRetentionDays;
    final maxMb = int.tryParse(
            await setting(historyMaxMbKey, fallback: '$defaultHistoryMaxMb')) ??
        defaultHistoryMaxMb;
    final cutoff = clock() - days * msPerDay;
    var removed = await (delete(historyEntries)
          ..where((t) => t.createAt.isSmallerThanValue(cutoff)))
        .go();
    final maxBytes = maxMb * 1024 * 1024;
    var total = await _historyTotalBytes();
    if (total > maxBytes) {
      final oldest = await (selectOnly(historyEntries)
            ..addColumns([historyEntries.id, historyEntries.size])
            ..orderBy([OrderingTerm.asc(historyEntries.createAt)]))
          .map((row) => (
                id: row.read(historyEntries.id)!,
                size: row.read(historyEntries.size)!,
              ))
          .get();
      final dropIds = <String>[];
      for (final row in oldest) {
        if (total <= maxBytes) {
          break;
        }
        dropIds.add(row.id);
        total -= row.size;
      }
      if (dropIds.isNotEmpty) {
        removed += await (delete(historyEntries)
              ..where((t) => t.id.isIn(dropIds)))
            .go();
      }
    }
    if (removed > 0) {
      developer.log('done, 历史清理, removed: $removed, remainBytes: $total');
    }
    return removed;
  }

  Future<int> _historyTotalBytes() async {
    final sum = await customSelect(
            'SELECT COALESCE(SUM(size), 0) AS total FROM history_entries')
        .getSingle();
    return sum.read<int>('total');
  }

  Future<int> historyTotalBytes() => _historyTotalBytes();

  Future<List<HistoryEntry>> historyPage(
      {String? kind, String? recordId, int? before, int limit = historyPageSize}) {
    final query = select(historyEntries);
    if (kind != null) {
      query.where((t) => t.kind.equals(kind));
    }
    if (recordId != null) {
      query.where((t) => t.recordId.equals(recordId));
    }
    if (before != null) {
      query.where((t) => t.createAt.isSmallerThanValue(before));
    }
    query
      ..orderBy([(t) => OrderingTerm.desc(t.createAt)])
      ..limit(limit);
    return query.get();
  }

  Future<HistoryEntry?> latestHistoryOf(String recordId) async {
    final rows = await (select(historyEntries)
          ..where((t) => t.recordId.equals(recordId))
          ..orderBy([(t) => OrderingTerm.desc(t.createAt)])
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> restoreHistory(HistoryEntry entry) async {
    final content = jsonDecode(entry.json) as Map<String, dynamic>;
    await _restoreAncestors(entry.kind, content);
    final existing = await _existingContent(entry.kind, entry.recordId);
    if (existing != null) {
      final latest = await latestHistoryOf(entry.recordId);
      if (latest == null || latest.json != jsonEncode(existing)) {
        await _recordHistory(entry.kind, entry.recordId,
            existing['name'] as String? ?? '', historyOpSave, existing);
      }
    }
    await _writeContent(entry.kind, entry.recordId, content);
    await removeTombstone(entry.recordId);
    if (existing == null ||
        jsonEncode(existing) != jsonEncode(content)) {
      await _recordHistory(entry.kind, entry.recordId,
          content['name'] as String? ?? '', historyOpSave, content);
    }
    developer.log(
        'done, 历史回滚, kind: ${entry.kind}, recordId: ${entry.recordId}, op: ${entry.op}');
  }

  Future<Map<String, dynamic>?> _existingContent(
      String kind, String recordId) async {
    switch (kind) {
      case kindWorkspace:
        final r = await (select(workspaces)
              ..where((t) => t.id.equals(recordId)))
            .getSingleOrNull();
        return r == null ? null : _wsContent(r.id, r.name, r.sortKey, r.createAt);
      case kindCollection:
        final r = await (select(collections)
              ..where((t) => t.id.equals(recordId)))
            .getSingleOrNull();
        return r == null
            ? null
            : _colContent(r.id, r.workspaceId, r.name, r.description,
                r.sortKey, r.createAt, r.folderDocs);
      case kindRequest:
        final r = await (select(requests)..where((t) => t.id.equals(recordId)))
            .getSingleOrNull();
        return r == null ? null : _reqContent(r);
      case kindEnvironment:
        final r = await (select(environments)
              ..where((t) => t.id.equals(recordId)))
            .getSingleOrNull();
        return r == null
            ? null
            : _envContent(r.id, r.workspaceId, r.name, r.vars, r.sortKey,
                r.createAt);
      case kindGlobals:
        final r = await (select(globals)..where((t) => t.id.equals(recordId)))
            .getSingleOrNull();
        return r == null ? null : _globalsContent(r.id, r.vars, r.createAt);
    }
    return null;
  }

  Future<void> _restoreAncestors(
      String kind, Map<String, dynamic> content) async {
    String? parentId;
    String? parentKind;
    if (kind == kindRequest) {
      parentId = content['collectionId'] as String?;
      parentKind = kindCollection;
    } else if (kind == kindCollection || kind == kindEnvironment) {
      parentId = content['workspaceId'] as String?;
      parentKind = kindWorkspace;
    }
    if (parentId == null || parentKind == null) {
      return;
    }
    final parentExists = await _existingContent(parentKind, parentId);
    if (parentExists != null) {
      return;
    }
    final parentEntry = await latestHistoryOf(parentId);
    if (parentEntry == null) {
      developer.log(
          'skip, 上级对象无历史无法自动恢复, parentKind: $parentKind, parentId: $parentId');
      return;
    }
    await restoreHistory(parentEntry);
  }

  Future<void> _writeContent(
      String kind, String recordId, Map<String, dynamic> content) async {
    final now = clock();
    switch (kind) {
      case kindWorkspace:
        await into(workspaces).insertOnConflictUpdate(WorkspacesCompanion(
          id: Value(recordId),
          name: Value(content['name'] as String),
          sortKey: Value(content['sortKey'] as int?),
          createAt: Value(content['createAt'] as int),
          updateAt: Value(now),
          syncModifiedAt: Value(now),
        ));
      case kindCollection:
        await into(collections).insertOnConflictUpdate(CollectionsCompanion(
          id: Value(recordId),
          workspaceId: Value(content['workspaceId'] as String),
          name: Value(content['name'] as String),
          description: Value(content['description'] as String? ?? ''),
          folderDocs: Value(content['folderDocs'] as String? ?? '{}'),
          sortKey: Value(content['sortKey'] as int?),
          createAt: Value(content['createAt'] as int),
          updateAt: Value(now),
          syncModifiedAt: Value(now),
        ));
      case kindRequest:
        await into(requests).insertOnConflictUpdate(RequestsCompanion(
          id: Value(recordId),
          collectionId: Value(content['collectionId'] as String),
          name: Value(content['name'] as String),
          method: Value(content['method'] as String? ?? 'GET'),
          url: Value(content['url'] as String? ?? ''),
          headers: Value(content['headers'] as String? ?? '[]'),
          params: Value(content['params'] as String? ?? '[]'),
          bodyMode: Value(content['bodyMode'] as String? ?? 'none'),
          body: Value(content['body'] as String? ?? ''),
          description: Value(content['description'] as String? ?? ''),
          examples: Value(content['examples'] as String? ?? '[]'),
          sortKey: Value(content['sortKey'] as int?),
          createAt: Value(content['createAt'] as int),
          updateAt: Value(now),
          syncModifiedAt: Value(now),
        ));
      case kindEnvironment:
        await into(environments).insertOnConflictUpdate(EnvironmentsCompanion(
          id: Value(recordId),
          workspaceId: Value(content['workspaceId'] as String),
          name: Value(content['name'] as String),
          vars: Value(content['vars'] as String? ?? '[]'),
          sortKey: Value(content['sortKey'] as int?),
          createAt: Value(content['createAt'] as int),
          updateAt: Value(now),
          syncModifiedAt: Value(now),
        ));
      case kindGlobals:
        await into(globals).insertOnConflictUpdate(GlobalsCompanion(
          id: Value(recordId),
          vars: Value(content['vars'] as String? ?? '[]'),
          createAt: Value(content['createAt'] as int),
          updateAt: Value(now),
          syncModifiedAt: Value(now),
        ));
    }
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

  Future<SyncStateData?> syncStateOf(String id) =>
      (select(syncState)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> removeSyncState(String id) =>
      (delete(syncState)..where((t) => t.id.equals(id))).go();

  Future<void> clearSyncStates() => delete(syncState).go();

  Future<List<Workspace>> workspacesChangedAfter(int afterMs) =>
      (select(workspaces)
            ..where((t) => t.syncModifiedAt.isBiggerOrEqualValue(afterMs))
            ..orderBy([(t) => OrderingTerm.asc(t.syncModifiedAt)]))
          .get();

  Future<List<Collection>> collectionsChangedAfter(int afterMs) =>
      (select(collections)
            ..where((t) => t.syncModifiedAt.isBiggerOrEqualValue(afterMs))
            ..orderBy([(t) => OrderingTerm.asc(t.syncModifiedAt)]))
          .get();

  Future<List<Request>> requestsChangedAfter(int afterMs) =>
      (select(requests)
            ..where((t) => t.syncModifiedAt.isBiggerOrEqualValue(afterMs))
            ..orderBy([(t) => OrderingTerm.asc(t.syncModifiedAt)]))
          .get();

  Future<List<Environment>> environmentsChangedAfter(int afterMs) =>
      (select(environments)
            ..where((t) => t.syncModifiedAt.isBiggerOrEqualValue(afterMs))
            ..orderBy([(t) => OrderingTerm.asc(t.syncModifiedAt)]))
          .get();

  Future<List<Global>> globalsChangedAfter(int afterMs) =>
      (select(globals)
            ..where((t) => t.syncModifiedAt.isBiggerOrEqualValue(afterMs))
            ..orderBy([(t) => OrderingTerm.asc(t.syncModifiedAt)]))
          .get();

  Future<int> maxSyncModifiedAt() async {
    final rows = await customSelect(
      'SELECT MAX(v) AS m FROM ('
      'SELECT MAX(sync_modified_at) AS v FROM workspaces '
      'UNION ALL SELECT MAX(sync_modified_at) FROM collections '
      'UNION ALL SELECT MAX(sync_modified_at) FROM requests '
      'UNION ALL SELECT MAX(sync_modified_at) FROM environments '
      'UNION ALL SELECT MAX(sync_modified_at) FROM globals '
      'UNION ALL SELECT MAX(deleted_at) FROM tombstones)',
    ).get();
    return rows.first.readNullable<int>('m') ?? 0;
  }

  Future<void> markSyncModified(String kind, String id) async {
    final now = Value(clock());
    switch (kind) {
      case kindWorkspace:
        await (update(workspaces)..where((t) => t.id.equals(id)))
            .write(WorkspacesCompanion(syncModifiedAt: now));
      case kindCollection:
        await (update(collections)..where((t) => t.id.equals(id)))
            .write(CollectionsCompanion(syncModifiedAt: now));
      case kindRequest:
        await (update(requests)..where((t) => t.id.equals(id)))
            .write(RequestsCompanion(syncModifiedAt: now));
      case kindEnvironment:
        await (update(environments)..where((t) => t.id.equals(id)))
            .write(EnvironmentsCompanion(syncModifiedAt: now));
      case kindGlobals:
        await (update(globals)..where((t) => t.id.equals(id)))
            .write(GlobalsCompanion(syncModifiedAt: now));
    }
  }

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

  Future<void> applyRemoteWorkspace(RemoteWorkspaceFields f) async {
    final existing =
        await (select(workspaces)..where((t) => t.id.equals(f.id)))
            .getSingleOrNull();
    await into(workspaces).insertOnConflictUpdate(WorkspacesCompanion(
      id: Value(f.id),
      name: Value(f.name),
      sortKey: Value(f.sortKey),
      createAt: Value(f.createAt),
      updateAt: Value(f.updateAt),
      syncModifiedAt: const Value(null),
    ));
    await _recordSave(
        kindWorkspace,
        f.id,
        f.name,
        existing == null
            ? null
            : _wsContent(existing.id, existing.name, existing.sortKey,
                existing.createAt),
        _wsContent(f.id, f.name, f.sortKey, f.createAt));
  }

  Future<void> applyRemoteCollection(
      String id,
      String workspaceId,
      String name,
      String description,
      int? sortKey,
      int createAt,
      int updateAt,
      {String folderDocs = '{}'}) async {
    final existing =
        await (select(collections)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    await into(collections).insertOnConflictUpdate(CollectionsCompanion(
      id: Value(id),
      workspaceId: Value(workspaceId),
      name: Value(name),
      description: Value(description),
      folderDocs: Value(folderDocs),
      sortKey: Value(sortKey),
      createAt: Value(createAt),
      updateAt: Value(updateAt),
      syncModifiedAt: const Value(null),
    ));
    await _recordSave(
        kindCollection,
        id,
        name,
        existing == null
            ? null
            : _colContent(
                existing.id,
                existing.workspaceId,
                existing.name,
                existing.description,
                existing.sortKey,
                existing.createAt,
                existing.folderDocs),
        _colContent(id, workspaceId, name, description, sortKey, createAt,
            folderDocs));
  }

  Future<void> applyRemoteRequest(Request row) async {
    final existing =
        await (select(requests)..where((t) => t.id.equals(row.id)))
            .getSingleOrNull();
    await into(requests).insertOnConflictUpdate(
        row.toCompanion(false).copyWith(syncModifiedAt: const Value(null)));
    await _recordSave(kindRequest, row.id, row.name,
        existing == null ? null : _reqContent(existing), _reqContent(row));
  }

  Future<void> applyRemoteEnvironment(
      String id,
      String workspaceId,
      String name,
      String varsJson,
      int? sortKey,
      int createAt,
      int updateAt) async {
    final existing =
        await (select(environments)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    await into(environments).insertOnConflictUpdate(EnvironmentsCompanion(
      id: Value(id),
      workspaceId: Value(workspaceId),
      name: Value(name),
      vars: Value(varsJson),
      sortKey: Value(sortKey),
      createAt: Value(createAt),
      updateAt: Value(updateAt),
      syncModifiedAt: const Value(null),
    ));
    await _recordSave(
        kindEnvironment,
        id,
        name,
        existing == null
            ? null
            : _envContent(existing.id, existing.workspaceId, existing.name,
                existing.vars, existing.sortKey, existing.createAt),
        _envContent(id, workspaceId, name, varsJson, sortKey, createAt));
  }

  Future<void> applyRemoteGlobals(
      String id, String varsJson, int createAt, int updateAt) async {
    final existing =
        await (select(globals)..where((t) => t.id.equals(id)))
            .getSingleOrNull();
    await into(globals).insertOnConflictUpdate(GlobalsCompanion(
      id: Value(id),
      vars: Value(varsJson),
      createAt: Value(createAt),
      updateAt: Value(updateAt),
      syncModifiedAt: const Value(null),
    ));
    await _recordSave(
        kindGlobals,
        id,
        'Globals',
        existing == null
            ? null
            : _globalsContent(existing.id, existing.vars, existing.createAt),
        _globalsContent(id, varsJson, createAt));
  }

  Future<void> applyRemoteHardDelete(String kind, String id) async {
    final existing = await _existingContent(kind, id);
    if (existing != null) {
      await _recordHistory(kind, id, existing['name'] as String? ?? '',
          historyOpDelete, existing);
    }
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