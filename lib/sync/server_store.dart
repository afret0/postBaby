import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/app_db.dart';
import 'remote_store.dart';

class ServerStore implements RemoteStore {
  ServerStore({
    required this.baseUrl,
    required this.token,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _client;

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://')) {
      url = 'http://$url';
    }
    return url;
  }

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Map<String, String> get _auth => {'Authorization': 'Bearer $token'};

  @override
  String get describe => 'server $baseUrl';

  @override
  Future<void> ensureReady() async {
    final response = await _client
        .get(_uri('/api/me'), headers: _auth)
        .timeout(AppDb.syncRequestTimeout);
    if (response.statusCode == 401) {
      developer.log('fail, 服务端令牌无效需重新登录, baseUrl: $baseUrl');
      throw Exception('server token invalid, login again');
    }
    if (response.statusCode != 200) {
      developer.log(
          'fail, 服务端探活失败, baseUrl: $baseUrl, status: ${response.statusCode}');
      throw Exception('server status ${response.statusCode}');
    }
  }

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    final isManifest = path == 'manifest.json';
    final uri = isManifest
        ? _uri('/api/sync/manifest')
        : _uri('/api/sync/file', {'path': path});
    final headers = {..._auth};
    if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
      headers['If-None-Match'] = ifNoneMatch;
    }
    final response = await _client
        .get(uri, headers: headers)
        .timeout(AppDb.syncRequestTimeout);
    if (response.statusCode == 304) {
      return const RemoteReadResult.notModified();
    }
    if (response.statusCode == 404) {
      return const RemoteReadResult.missing();
    }
    if (response.statusCode != 200) {
      developer.log(
          'fail, 服务端读取失败, path: $path, status: ${response.statusCode}');
      throw Exception('server read $path status ${response.statusCode}');
    }
    return RemoteReadResult.found(RemoteObject(
      response.bodyBytes,
      response.headers['etag'],
    ));
  }

  @override
  Future<String?> write(String path, Uint8List bytes) async {
    final isManifest = path == 'manifest.json';
    final uri = isManifest
        ? _uri('/api/sync/manifest')
        : _uri('/api/sync/file', {'path': path});
    final response = await _client
        .put(uri,
            headers: {
              ..._auth,
              'Content-Type': 'application/json; charset=utf-8',
            },
            body: bytes)
        .timeout(AppDb.syncRequestTimeout);
    if (response.statusCode != 200) {
      developer.log(
          'fail, 服务端写入失败, path: $path, status: ${response.statusCode}');
      throw Exception('server write $path status ${response.statusCode}');
    }
    return response.headers['etag'];
  }

  @override
  Future<void> remove(String path) async {
    final response = await _client
        .delete(_uri('/api/sync/file', {'path': path}), headers: _auth)
        .timeout(AppDb.syncRequestTimeout);
    if (response.statusCode != 200 && response.statusCode != 404) {
      developer.log(
          'fail, 服务端删除失败, path: $path, status: ${response.statusCode}');
      throw Exception('server remove $path status ${response.statusCode}');
    }
  }
}

class ServerAuthClient {
  ServerAuthClient(this.baseUrl, {http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  Future<String> login(String username, String password) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl/api/login'),
          headers: {'Content-Type': 'application/json; charset=utf-8'},
          body: jsonEncode({'username': username, 'password': password}),
        )
        .timeout(AppDb.syncRequestTimeout);
    if (response.statusCode != 200) {
      final message = _errorMessage(response.body);
      developer.log(
          'fail, 服务端登录失败, username: $username, status: ${response.statusCode}, message: $message');
      throw Exception(message);
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final token = json['token'] as String? ?? '';
    if (token.isEmpty) {
      throw Exception('server returned empty token');
    }
    developer.log('done, 服务端登录成功, username: $username');
    return token;
  }

  static String _errorMessage(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return json['error'] as String? ?? body;
    } catch (_) {
      return body.isEmpty ? 'request failed' : body;
    }
  }
}