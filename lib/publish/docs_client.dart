import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import '../data/app_db.dart';
import '../sync/server_store.dart';

class PublishedDoc {
  PublishedDoc({required this.docId, required this.url});

  final String docId;
  final String url;
}

class DocsClient {
  DocsClient(this.baseUrl, {http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  static String normalizeUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) {
      throw Exception('server url is empty');
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Future<String> login(String username, String password) =>
      ServerAuthClient(baseUrl, client: _client).login(username, password);

  Future<PublishedDoc> publish({
    required String token,
    String? docId,
    required String name,
    String password = '',
    required String collectionJson,
  }) async {
    final payload = <String, dynamic>{
      'name': name,
      'password': password,
      'collection': jsonDecode(collectionJson),
      if (docId != null && docId.isNotEmpty) 'id': docId,
    };
    final response = await _client
        .post(
          Uri.parse('$baseUrl/api/docs'),
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      final message = _errorMessage(response.body);
      developer.log(
          'fail, 文档发布失败, status: ${response.statusCode}, message: $message');
      throw DocsHttpException(response.statusCode, message);
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final id = json['id'] as String? ?? '';
    if (id.isEmpty) {
      throw Exception('server returned empty doc id');
    }
    developer.log('done, 文档发布成功, docId: $id');
    return PublishedDoc(docId: id, url: '$baseUrl/docs/$id');
  }

  Future<void> deleteDoc({required String token, required String docId}) async {
    final response = await _client.delete(
      Uri.parse('$baseUrl/api/docs/$docId'),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(AppDb.syncRequestTimeout);
    if (response.statusCode != 200 && response.statusCode != 404) {
      final message = _errorMessage(response.body);
      developer.log(
          'fail, 文档删除失败, docId: $docId, status: ${response.statusCode}, message: $message');
      throw DocsHttpException(response.statusCode, message);
    }
    developer.log('done, 文档已下线, docId: $docId');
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

class DocsHttpException implements Exception {
  DocsHttpException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => message;
}