import 'dart:convert';

int _asInt(dynamic value) => value is int ? value : (value as num).toInt();

String requestFileOf(String requestId) => 'requests/$requestId.json';

class RemoteWorkspace {
  RemoteWorkspace({
    required this.id,
    required this.name,
    this.sortKey,
    required this.createAt,
    required this.updateAt,
    required this.deviceId,
    required this.deviceName,
  });

  factory RemoteWorkspace.fromJson(Map<String, dynamic> json) =>
      RemoteWorkspace(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        sortKey: json['sortKey'] == null ? null : _asInt(json['sortKey']),
        createAt: _asInt(json['createAt'] ?? 0),
        updateAt: _asInt(json['updateAt'] ?? 0),
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );

  final String id;
  final String name;
  final int? sortKey;
  final int createAt;
  final int updateAt;
  final String deviceId;
  final String deviceName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (sortKey != null) 'sortKey': sortKey,
        'createAt': createAt,
        'updateAt': updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
}

class RemoteCollection {
  RemoteCollection({
    required this.id,
    required this.workspaceId,
    required this.name,
    this.description = '',
    this.folderDocs = '{}',
    this.sortKey,
    required this.createAt,
    required this.updateAt,
    required this.deviceId,
    required this.deviceName,
  });

  factory RemoteCollection.fromJson(Map<String, dynamic> json) =>
      RemoteCollection(
        id: json['id'] as String,
        workspaceId: json['workspaceId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        description: json['description'] as String? ?? '',
        folderDocs: json['folderDocs'] is String
            ? json['folderDocs'] as String
            : '{}',
        sortKey: json['sortKey'] == null ? null : _asInt(json['sortKey']),
        createAt: _asInt(json['createAt'] ?? 0),
        updateAt: _asInt(json['updateAt'] ?? 0),
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );

  final String id;
  final String workspaceId;
  final String name;
  final String description;
  final String folderDocs;
  final int? sortKey;
  final int createAt;
  final int updateAt;
  final String deviceId;
  final String deviceName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'name': name,
        if (description.isNotEmpty) 'description': description,
        if (folderDocs.isNotEmpty && folderDocs != '{}')
          'folderDocs': folderDocs,
        if (sortKey != null) 'sortKey': sortKey,
        'createAt': createAt,
        'updateAt': updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
}

class RemoteRequest {
  RemoteRequest({
    required this.id,
    required this.collectionId,
    required this.name,
    this.method = 'GET',
    this.url = '',
    this.folderPath = '[]',
    this.sortKey,
    required this.createAt,
    required this.updateAt,
    required this.deviceId,
    required this.deviceName,
  });

  factory RemoteRequest.fromJson(Map<String, dynamic> json) => RemoteRequest(
        id: json['id'] as String,
        collectionId: json['collectionId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        method: json['method'] as String? ?? 'GET',
        url: json['url'] as String? ?? '',
        folderPath: json['folderPath'] is String
            ? json['folderPath'] as String
            : jsonEncode(json['folderPath'] ?? []),
        sortKey: json['sortKey'] == null ? null : _asInt(json['sortKey']),
        createAt: _asInt(json['createAt'] ?? 0),
        updateAt: _asInt(json['updateAt'] ?? 0),
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );

  final String id;
  final String collectionId;
  final String name;
  final String method;
  final String url;
  final String folderPath;
  final int? sortKey;
  final int createAt;
  final int updateAt;
  final String deviceId;
  final String deviceName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'collectionId': collectionId,
        'name': name,
        'method': method,
        'url': url,
        if (folderPath != '[]') 'folderPath': folderPath,
        if (sortKey != null) 'sortKey': sortKey,
        'createAt': createAt,
        'updateAt': updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
}

class RemoteEnvironment {
  RemoteEnvironment({
    required this.id,
    required this.workspaceId,
    required this.name,
    this.vars = const [],
    this.sortKey,
    required this.createAt,
    required this.updateAt,
    required this.deviceId,
    required this.deviceName,
  });

  factory RemoteEnvironment.fromJson(Map<String, dynamic> json) =>
      RemoteEnvironment(
        id: json['id'] as String,
        workspaceId: json['workspaceId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        vars: [
          for (final item in (json['vars'] as List? ?? []))
            Map<String, dynamic>.from(item as Map),
        ],
        sortKey: json['sortKey'] == null ? null : _asInt(json['sortKey']),
        createAt: _asInt(json['createAt'] ?? 0),
        updateAt: _asInt(json['updateAt'] ?? 0),
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );

  final String id;
  final String workspaceId;
  final String name;
  final List<Map<String, dynamic>> vars;
  final int? sortKey;
  final int createAt;
  final int updateAt;
  final String deviceId;
  final String deviceName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'name': name,
        'vars': vars,
        if (sortKey != null) 'sortKey': sortKey,
        'createAt': createAt,
        'updateAt': updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
}

class RemoteGlobals {
  RemoteGlobals({
    required this.id,
    this.vars = const [],
    required this.createAt,
    required this.updateAt,
    required this.deviceId,
    required this.deviceName,
  });

  factory RemoteGlobals.fromJson(Map<String, dynamic> json) => RemoteGlobals(
        id: json['id'] as String,
        vars: [
          for (final item in (json['vars'] as List? ?? []))
            Map<String, dynamic>.from(item as Map),
        ],
        createAt: _asInt(json['createAt'] ?? 0),
        updateAt: _asInt(json['updateAt'] ?? 0),
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );

  final String id;
  final List<Map<String, dynamic>> vars;
  final int createAt;
  final int updateAt;
  final String deviceId;
  final String deviceName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'vars': vars,
        'createAt': createAt,
        'updateAt': updateAt,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
}

class RemoteTombstone {
  RemoteTombstone(
      {required this.id, required this.kind, required this.deletedAt});

  factory RemoteTombstone.fromJson(Map<String, dynamic> json) =>
      RemoteTombstone(
        id: json['id'] as String,
        kind: json['kind'] as String,
        deletedAt: _asInt(json['deletedAt'] ?? 0),
      );

  final String id;
  final String kind;
  final int deletedAt;

  Map<String, dynamic> toJson() =>
      {'id': id, 'kind': kind, 'deletedAt': deletedAt};
}

class SyncManifest {
  SyncManifest({
    this.version = 1,
    this.updatedAt = 0,
    Map<String, RemoteWorkspace>? workspaces,
    Map<String, RemoteCollection>? collections,
    Map<String, RemoteRequest>? requests,
    Map<String, RemoteEnvironment>? environments,
    Map<String, RemoteGlobals>? globals,
    Map<String, RemoteTombstone>? tombstones,
  })  : workspaces = workspaces ?? {},
        collections = collections ?? {},
        requests = requests ?? {},
        environments = environments ?? {},
        globals = globals ?? {},
        tombstones = tombstones ?? {};

  factory SyncManifest.decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return SyncManifest(
      version: _asInt(json['version'] ?? 1),
      updatedAt: _asInt(json['updatedAt'] ?? 0),
      workspaces: {
        for (final item in (json['workspaces'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteWorkspace.fromJson(item),
      },
      collections: {
        for (final item in (json['collections'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteCollection.fromJson(item),
      },
      requests: {
        for (final item in (json['requests'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteRequest.fromJson(item),
      },
      environments: {
        for (final item in (json['environments'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteEnvironment.fromJson(item),
      },
      globals: {
        for (final item in (json['globals'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteGlobals.fromJson(item),
      },
      tombstones: {
        for (final item in (json['tombstones'] as List? ?? []))
          (item as Map<String, dynamic>)['id'] as String:
              RemoteTombstone.fromJson(item),
      },
    );
  }

  final int version;
  int updatedAt;
  final Map<String, RemoteWorkspace> workspaces;
  final Map<String, RemoteCollection> collections;
  final Map<String, RemoteRequest> requests;
  final Map<String, RemoteEnvironment> environments;
  final Map<String, RemoteGlobals> globals;
  final Map<String, RemoteTombstone> tombstones;

  bool get isEmpty =>
      workspaces.isEmpty &&
      collections.isEmpty &&
      requests.isEmpty &&
      environments.isEmpty &&
      globals.isEmpty &&
      tombstones.isEmpty;

  String encode() {
    final workspaceList = workspaces.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final collectionList = collections.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final requestList = requests.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final environmentList = environments.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final globalsList = globals.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final tombstoneList = tombstones.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return jsonEncode({
      'version': version,
      'updatedAt': updatedAt,
      'workspaces': [for (final w in workspaceList) w.toJson()],
      'collections': [for (final c in collectionList) c.toJson()],
      'requests': [for (final r in requestList) r.toJson()],
      'environments': [for (final e in environmentList) e.toJson()],
      'globals': [for (final g in globalsList) g.toJson()],
      'tombstones': [for (final t in tombstoneList) t.toJson()],
    });
  }
}