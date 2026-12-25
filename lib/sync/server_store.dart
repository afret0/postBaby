import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/app_db.dart';
import 'remote_store.dart';
import 'seg_record.dart';

const _redirectCodes = {301, 302, 303, 307, 308};

final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

String _completeScheme(String hostPort) {
  final bracketed = hostPort.startsWith('[') && hostPort.contains(']');
  final host = bracketed
      ? hostPort.substring(1, hostPort.indexOf(']'))
      : hostPort.split(':').first;
  final portPart = bracketed
      ? hostPort.substring(hostPort.indexOf(']') + 1)
      : hostPort.substring(host.length);
  final hasPort = portPart.startsWith(':');
  final bare = host == 'localhost' ||
      host.endsWith('.local') ||
      _ipv4.hasMatch(host) ||
      host.contains(':') ||
      hostPort.contains('::');
  final https = !bare && (!hasPort || portPart == ':443');
  return '${https ? 'https' : 'http'}://$hostPort';
}

Future<http.Response> _send(
  http.Client client,
  String method,
  Uri uri, {
  Map<String, String> headers = const {},
  List<int>? body,
}) async {
  final request = http.Request(method, uri)
    ..followRedirects = false
    ..headers.addAll(headers);
  if (body != null) {
    request.bodyBytes = body;
  }
  final streamed =
      await client.send(request).timeout(AppDb.syncRequestTimeout);
  final response = await http.Response.fromStream(streamed)
      .timeout(AppDb.syncRequestTimeout);
  if (_redirectCodes.contains(response.statusCode)) {
    final location = response.headers['location'] ?? '';
    developer.log(
        'fail, 服务端地址重定向需改填最终地址, method: $method, status: ${response.statusCode}, location: $location');
    throw Exception('server redirects to $location, change server url');
  }
  return response;
}

class ServerStore implements RemoteStore {
  ServerStore({
    required String baseUrl,
    required this.token,
    http.Client? client,
  })  : baseUrl = normalizeBaseUrl(baseUrl),
        _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _client;

  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isNotEmpty && !hasScheme(url)) {
      final completed = _completeScheme(url);
      developer.log('hit, 服务端地址缺 scheme 自动补全, raw: $url, completed: $completed');
      url = completed;
    }
    return url;
  }

  static String displayAddress(String raw) {
    var url = raw.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isEmpty || !hasScheme(url)) {
      return url;
    }
    final bare = url.substring(url.indexOf('://') + 3);
    return normalizeBaseUrl(bare) == url ? bare : url;
  }

  static bool hasScheme(String url) =>
      url.startsWith('http://') || url.startsWith('https://');

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Map<String, String> get _auth => {'Authorization': 'Bearer $token'};

  @override
  String get describe => 'server $baseUrl';

  @override
  Future<void> ensureReady() async {
    final response =
        await _send(_client, 'GET', _uri('/api/me'), headers: _auth);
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
    final response = await _send(_client, 'GET', uri, headers: headers);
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
    final response = await _send(_client, 'PUT', uri, headers: {
      ..._auth,
      'Content-Type': path.endsWith('.jsonl')
          ? 'application/x-ndjson; charset=utf-8'
          : 'application/json; charset=utf-8',
    }, body: bytes);
    if (response.statusCode != 200) {
      developer.log(
          'fail, 服务端写入失败, path: $path, status: ${response.statusCode}');
      throw Exception('server write $path status ${response.statusCode}');
    }
    return response.headers['etag'];
  }

  @override
  Future<void> remove(String path) async {
    final response = await _send(
        _client, 'DELETE', _uri('/api/sync/file', {'path': path}),
        headers: _auth);
    if (response.statusCode != 200 && response.statusCode != 404) {
      developer.log(
          'fail, 服务端删除失败, path: $path, status: ${response.statusCode}');
      throw Exception('server remove $path status ${response.statusCode}');
    }
  }

  @override
  Future<List<String>> listDevices() async {
    final keys = await listKeys('${SegLayout.devicesRoot}/');
    final ids = <String>{};
    for (final key in keys) {
      final parts = key.split('/');
      if (parts.length >= 2) {
        ids.add(parts[1]);
      }
    }
    return ids.toList()..sort();
  }

  @override
  Future<List<String>> listKeys(String prefix) async {
    final response = await _send(
        _client, 'GET', _uri('/api/sync/list', {'prefix': prefix}),
        headers: _auth);
    if (response.statusCode == 404) {
      return [];
    }
    if (response.statusCode != 200) {
      developer.log(
          'fail, 服务端列举失败, prefix: $prefix, status: ${response.statusCode}');
      throw Exception('server list $prefix status ${response.statusCode}');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final keys = [
      for (final key in (json['keys'] as List? ?? [])) '$key',
    ]..sort();
    return keys;
  }
}

class ServerAuthClient {
  ServerAuthClient(String baseUrl, {http.Client? client})
      : baseUrl = ServerStore.normalizeBaseUrl(baseUrl),
        _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  Future<String> login(String username, String password) async {
    final response = await _send(
      _client,
      'POST',
      Uri.parse('$baseUrl/api/login'),
      headers: {'Content-Type': 'application/json; charset=utf-8'},
      body: utf8.encode(jsonEncode({'username': username, 'password': password})),
    );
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