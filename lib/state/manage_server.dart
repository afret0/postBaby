import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../data/app_db.dart';
import 'app_state.dart';

class ManageServer {
  ManageServer(this.state);

  static const maxBodyBytes = 8 << 20;
  static const _bodyModes = {
    'none',
    'json',
    'raw',
    'urlencoded',
    'formdata',
    'grpc',
  };
  static const _uuid = Uuid();

  final AppState state;
  HttpServer? _server;
  int _port = 0;
  Future<void> _queue = Future<void>.value();

  AppDb get db => state.db;
  int get port => _port;
  bool get running => _server != null;

  Future<void> reload({int? portOverride}) async {
    if (kIsWeb ||
        !(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      return;
    }
    final enabled =
        await db.setting(AppDb.manageApiEnabledKey, fallback: 'true') !=
            'false';
    if (!enabled && portOverride == null) {
      if (_server != null) {
        developer.log('done, 本地 manage API 已关闭');
      }
      await stop();
      return;
    }
    var want = portOverride ?? AppDb.defaultManageApiPort;
    if (portOverride == null) {
      final raw = await db.setting(AppDb.manageApiPortKey);
      final parsed = int.tryParse(raw) ?? 0;
      if (raw.isNotEmpty &&
          (parsed < AppDb.manageApiPortMin ||
              parsed > AppDb.manageApiPortMax)) {
        developer.log(
            'skip, manage API 端口非法回退默认, raw: $raw, fallback: ${AppDb.defaultManageApiPort}');
      } else if (parsed >= AppDb.manageApiPortMin &&
          parsed <= AppDb.manageApiPortMax) {
        want = parsed;
      }
    }
    if (_server != null && _port == want) {
      return;
    }
    await stop();
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, want);
      _server = server;
      _port = server.port;
      server.listen((req) {
        _queue = _queue.then((_) => _handle(req)).catchError((Object err) {
          developer.log('fail, manage API 请求处理异常, err: $err');
        });
      }, onError: (Object err) {
        developer.log('fail, manage API 监听异常, err: $err');
      });
      developer.log('done, 本地 manage API 已启动, port: $_port');
    } on SocketException catch (err) {
      developer.log('fail, manage API 端口绑定失败, port: $want, err: $err');
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _port = 0;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final host = (req.headers.host ?? '').split(':').first;
      if (host != '127.0.0.1' && host != 'localhost') {
        developer.log('skip, manage API 拒绝非回环 Host, host: $host');
        _writeJson(res, 403, {'error': 'loopback only'});
        return;
      }
      final path = req.uri.path;
      final method = req.method;
      if (method == 'GET' && path == '/api/manage/tree') {
        _writeJson(res, 200, await _tree());
        return;
      }
      if (method == 'GET' && path.startsWith('/api/manage/requests/')) {
        final id = path.substring('/api/manage/requests/'.length);
        final row = await _requestById(id);
        if (row == null) {
          developer.log('skip, manage API 请求不存在, id: $id');
          _writeJson(res, 404, {'error': 'request not found'});
          return;
        }
        _writeJson(res, 200, _payloadOf(row));
        return;
      }
      if (method == 'PUT' && path == '/api/manage/requests') {
        await _upsertRequest(req);
        return;
      }
      if (method == 'DELETE' && path == '/api/manage/records') {
        await _deleteRecord(req);
        return;
      }
      developer.log('skip, manage API 未知路由, method: $method, path: $path');
      _writeJson(res, 404, {'error': 'not found'});
    } on _BadRequest catch (err) {
      developer.log('skip, manage API 入参不合法, path: ${req.uri.path}, err: $err');
      _writeJson(res, 400, {'error': '$err'});
    } catch (err) {
      developer.log('fail, manage API 处理失败, path: ${req.uri.path}, err: $err');
      try {
        _writeJson(res, 500, {'error': 'internal error'});
      } on HttpException {
        developer.log('skip, 响应已写出无法回写错误');
      }
    } finally {
      await res.close();
    }
  }

  Future<Map<String, dynamic>> _tree() async {
    final workspaces = await db.workspacesOrdered();
    final collections = await db.allCollections();
    final requests = await db.allRequests();
    return {
      'version': 1,
      'workspaces': [
        for (final w in workspaces)
          {
            'id': w.id,
            'name': w.name,
            if (w.sortKey != null) 'sortKey': w.sortKey,
            'createAt': w.createAt,
            'updateAt': w.updateAt,
          },
      ],
      'collections': [
        for (final c in collections)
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
          },
      ],
      'requests': [
        for (final r in requests)
          {
            'id': r.id,
            'collectionId': r.collectionId,
            'name': r.name,
            'method': r.method,
            'url': r.url,
            if (r.folderPath != '[]') 'folderPath': r.folderPath,
            'createAt': r.createAt,
            'updateAt': r.updateAt,
          },
      ],
    };
  }

  Map<String, dynamic> _payloadOf(Request r) => {
        'headers': [
          for (final e in KvEntry.listFromJson(r.headers)) e.toJson(),
        ],
        'params': [
          for (final e in KvEntry.listFromJson(r.params)) e.toJson(),
        ],
        'bodyMode': r.bodyMode,
        'body': r.body,
        'description': r.description,
        'examples': [
          for (final e in RequestExample.listFromJson(r.examples)) e.toJson(),
        ],
      };

  Future<Request?> _requestById(String id) async {
    if (id.isEmpty) {
      return null;
    }
    final all = await db.allRequests();
    for (final r in all) {
      if (r.id == id) {
        return r;
      }
    }
    return null;
  }

  Future<void> _upsertRequest(HttpRequest req) async {
    final body = await _readJsonBody(req);
    final name = _str(body, 'name');
    if (name.isEmpty) {
      throw _BadRequest('name required');
    }
    var collectionId = _str(body, 'collectionId');
    if (collectionId.isEmpty) {
      final collectionName = _str(body, 'collectionName');
      if (collectionName.isEmpty) {
        throw _BadRequest(
            'collectionId or (collectionName + workspaceId/workspaceName) required');
      }
      var workspaceId = _str(body, 'workspaceId');
      if (workspaceId.isEmpty) {
        final workspaceName = _str(body, 'workspaceName');
        if (workspaceName.isEmpty) {
          throw _BadRequest(
              'collectionId or (collectionName + workspaceId/workspaceName) required');
        }
        for (final w in await db.workspacesOrdered()) {
          if (w.name == workspaceName) {
            workspaceId = w.id;
            break;
          }
        }
        if (workspaceId.isEmpty) {
          workspaceId = await db.createWorkspace(workspaceName);
          developer.log('hit, 按名称自动创建工作空间, name: $workspaceName, id: $workspaceId');
        }
      }
      for (final c in await db.collectionsOf(workspaceId)) {
        if (c.name == collectionName) {
          collectionId = c.id;
          break;
        }
      }
      if (collectionId.isEmpty) {
        collectionId = await db.createCollection(workspaceId, collectionName);
        developer.log('hit, 按名称自动创建集合, name: $collectionName, id: $collectionId');
      }
    }
    final folderPath = _folderPathJson(body);
    final id = _str(body, 'id');
    Request? existing;
    if (id.isNotEmpty) {
      existing = await _requestById(id);
    } else {
      for (final r in await db.requestsOf(collectionId)) {
        if (r.name == name && r.folderPath == folderPath) {
          existing = r;
          break;
        }
      }
    }
    var method = _str(body, 'method').trim().toUpperCase();
    if (method.isEmpty) {
      method = 'GET';
    }
    var bodyMode = _str(body, 'bodyMode');
    if (bodyMode.isEmpty) {
      bodyMode = 'none';
    }
    if (!_bodyModes.contains(bodyMode)) {
      throw _BadRequest('bodyMode must be none|json|raw|urlencoded|formdata|grpc');
    }
    final url = _str(body, 'url');
    final headers = _kvListJson(body, 'headers');
    final params = _kvListJson(body, 'params');
    final requestBody = _str(body, 'body');
    final description = _str(body, 'description');
    final examples = _examplesJson(body, name);
    if (existing != null &&
        existing.collectionId == collectionId &&
        existing.name == name &&
        existing.method == method &&
        existing.url == url &&
        existing.headers == headers &&
        existing.params == params &&
        existing.bodyMode == bodyMode &&
        existing.body == requestBody &&
        existing.description == description &&
        existing.examples == examples &&
        existing.folderPath == folderPath) {
      developer.log('skip, manage API 内容未变化不写入, id: ${existing.id}, name: $name');
      _writeJson(req.response, 200, {
        'id': existing.id,
        'collectionId': collectionId,
        'created': false,
        'unchanged': true,
      });
      return;
    }
    String savedId;
    if (existing != null) {
      savedId = existing.id;
      await db.saveRequest(existing.copyWith(
        collectionId: collectionId,
        name: name,
        method: method,
        url: url,
        headers: headers,
        params: params,
        bodyMode: bodyMode,
        body: requestBody,
        description: description,
        examples: examples,
        folderPath: folderPath,
      ));
    } else {
      savedId = await db.createRequest(
        collectionId,
        id: id.isEmpty ? null : id,
        name: name,
        method: method,
        url: url,
        headers: headers,
        params: params,
        bodyMode: bodyMode,
        body: requestBody,
        description: description,
        examples: examples,
        folderPath: folderPath,
      );
    }
    developer.log(
        'done, manage API 写入请求, id: $savedId, name: $name, method: $method, created: ${existing == null}');
    await state.refreshAfterSync();
    unawaited(state.sync.requestSync('manageApi'));
    _writeJson(req.response, 200, {
      'id': savedId,
      'collectionId': collectionId,
      'created': existing == null,
    });
  }

  Future<void> _deleteRecord(HttpRequest req) async {
    final body = await _readJsonBody(req);
    final kind = _str(body, 'kind');
    final id = _str(body, 'id');
    if (id.isEmpty) {
      throw _BadRequest('id required');
    }
    switch (kind) {
      case 'request':
        await db.deleteRequest(id);
      case 'collection':
        await db.deleteCollection(id);
      case 'workspace':
        await db.deleteWorkspace(id);
      default:
        throw _BadRequest('kind must be workspace|collection|request');
    }
    developer.log('done, manage API 删除记录, kind: $kind, id: $id');
    await state.refreshAfterSync();
    unawaited(state.sync.requestSync('manageApi'));
    _writeJson(req.response, 200, {'ok': true});
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final builder = BytesBuilder();
    await for (final chunk in req) {
      builder.add(chunk);
      if (builder.length > maxBodyBytes) {
        throw _BadRequest('body too large');
      }
    }
    if (builder.isEmpty) {
      throw _BadRequest('empty body');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(builder.takeBytes()));
    } on FormatException {
      throw _BadRequest('invalid json body');
    }
    if (decoded is! Map<String, dynamic>) {
      throw _BadRequest('body must be a json object');
    }
    return decoded;
  }

  String _str(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value == null) {
      return '';
    }
    if (value is String) {
      return value;
    }
    throw _BadRequest('$key must be a string');
  }

  String _kvListJson(Map<String, dynamic> body, String key) {
    final raw = body[key];
    if (raw == null) {
      return '[]';
    }
    if (raw is! List) {
      throw _BadRequest('$key must be a list');
    }
    final entries = <KvEntry>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) {
        throw _BadRequest('$key items must be objects');
      }
      entries.add(KvEntry.fromJson(item));
    }
    return KvEntry.listToJson(entries);
  }

  String _folderPathJson(Map<String, dynamic> body) {
    final raw = body['folderPath'];
    if (raw == null) {
      return '[]';
    }
    if (raw is! List) {
      throw _BadRequest('folderPath must be a list');
    }
    final segments = <String>[];
    for (final item in raw) {
      if (item is! String || item.isEmpty) {
        throw _BadRequest('folderPath segments must be non-empty strings');
      }
      segments.add(item);
    }
    return jsonEncode(segments);
  }

  String _examplesJson(Map<String, dynamic> body, String fallbackName) {
    final raw = body['examples'];
    if (raw == null) {
      return '[]';
    }
    if (raw is! List) {
      throw _BadRequest('examples must be a list');
    }
    if (raw.length > RequestExample.maxPerRequest) {
      developer.log(
          'skip, 示例超过上限拒绝写入, count: ${raw.length}, max: ${RequestExample.maxPerRequest}');
      throw _BadRequest(
          'at most ${RequestExample.maxPerRequest} examples per request');
    }
    final now = db.clock();
    final out = <RequestExample>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) {
        throw _BadRequest('examples items must be objects');
      }
      final parsed = RequestExample.fromJson(item);
      out.add(RequestExample(
        id: parsed.id.isEmpty ? _uuid.v4() : parsed.id,
        name: parsed.name.isEmpty ? fallbackName : parsed.name,
        status: parsed.status,
        statusText: parsed.statusText,
        headers: parsed.headers,
        body: parsed.body,
        createAt: parsed.createAt == 0 ? now : parsed.createAt,
        updateAt: parsed.updateAt == 0 ? now : parsed.updateAt,
      ));
    }
    return RequestExample.listToJson(out);
  }

  void _writeJson(HttpResponse res, int status, Object body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }
}

class _BadRequest implements Exception {
  _BadRequest(this.message);

  final String message;

  @override
  String toString() => message;
}