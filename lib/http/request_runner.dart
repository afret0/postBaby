import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'variable_resolver.dart';

class PreparedRequest {
  PreparedRequest({
    required this.method,
    required this.url,
    required this.headers,
    required this.bodyMode,
    required this.body,
    required this.unresolved,
  });

  final String method;
  final String url;
  final List<MapEntry<String, String>> headers;
  final String bodyMode;
  final String body;
  final List<String> unresolved;
}

class HttpResult {
  HttpResult({
    required this.ok,
    this.status = 0,
    this.statusText = '',
    this.headers = const [],
    this._bodyBytes,
    this.contentType = '',
    this.elapsedMs = 0,
    this.redirects = 0,
    this.finalUrl = '',
    this.error,
  });

  final bool ok;
  final int status;
  final String statusText;
  final List<MapEntry<String, String>> headers;
  final String contentType;
  final int elapsedMs;
  final int redirects;
  final String finalUrl;
  final String? error;

  Uint8List? _bodyBytes;
  String? _bodyTextCache;
  String? _prettyBodyCache;
  bool _prettyBodyComputed = false;

  Uint8List? get bodyBytes => _bodyBytes;

  set bodyBytes(Uint8List? value) {
    _bodyBytes = value;
    _bodyTextCache = null;
    _prettyBodyCache = null;
    _prettyBodyComputed = false;
  }

  int get sizeBytes => _bodyBytes?.length ?? 0;

  String get bodyText {
    final cached = _bodyTextCache;
    if (cached != null) {
      return cached;
    }
    final bytes = _bodyBytes;
    var text = '';
    if (bytes != null && bytes.isNotEmpty) {
      try {
        text = utf8.decode(bytes, allowMalformed: false);
      } catch (_) {
        text = latin1.decode(bytes);
      }
    }
    _bodyTextCache = text;
    return text;
  }

  String? get prettyBody {
    if (!_prettyBodyComputed) {
      _prettyBodyComputed = true;
      if (contentType.contains('json')) {
        try {
          _prettyBodyCache =
              const JsonEncoder.withIndent('  ').convert(jsonDecode(bodyText));
        } catch (_) {
          _prettyBodyCache = null;
        }
      }
    }
    return _prettyBodyCache;
  }
}

class RunCancelled implements Exception {
  const RunCancelled();
}

class RequestRunner {
  RequestRunner({HttpClient? client, this.maxBodyBytes = 20 * 1024 * 1024})
      : _client = client ??
            (HttpClient()
              ..connectionTimeout = const Duration(seconds: 15)
              ..autoUncompress = true);

  final HttpClient _client;
  final int maxBodyBytes;

  static const methods = [
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
    'HEAD',
    'OPTIONS',
    'GRPC',
  ];

  static PreparedRequest prepare({
    required String method,
    required String url,
    required List<Map<String, String>> headers,
    required List<Map<String, String>> params,
    required String bodyMode,
    required String body,
    required Map<String, String> vars,
  }) {
    final resolver = VarResolver(vars);
    final unresolved = <String>{};
    String sub(String input) {
      final result = resolver.resolve(input);
      unresolved.addAll(result.unresolved);
      return result.text;
    }

    var resolvedUrl = sub(url.trim());
    final queryPairs = <MapEntry<String, String>>[];
    for (final param in params) {
      if ((param['enabled'] ?? 'true') != 'true') {
        continue;
      }
      final key = sub(param['key'] ?? '');
      if (key.isEmpty) {
        continue;
      }
      queryPairs.add(MapEntry(key, sub(param['value'] ?? '')));
    }
    if (queryPairs.isNotEmpty) {
      final base = Uri.tryParse(resolvedUrl);
      if (base != null) {
        final merged = <String, List<String>>{
          for (final e in base.queryParametersAll.entries) e.key: [...e.value],
        };
        for (final pair in queryPairs) {
          merged.putIfAbsent(pair.key, () => []).add(pair.value);
        }
        resolvedUrl = base
            .replace(
                queryParameters: merged.isEmpty ? null : merged)
            .toString();
      }
    }
    final resolvedHeaders = <MapEntry<String, String>>[];
    for (final header in headers) {
      if ((header['enabled'] ?? 'true') != 'true') {
        continue;
      }
      final key = sub(header['key'] ?? '').trim();
      if (key.isEmpty) {
        continue;
      }
      resolvedHeaders.add(MapEntry(key, sub(header['value'] ?? '')));
    }
    final resolvedBody = sub(body);
    if (resolvedBody.isNotEmpty &&
        (bodyMode == 'json' || bodyMode == 'raw') &&
        !resolvedHeaders
            .any((h) => h.key.toLowerCase() == 'content-type')) {
      resolvedHeaders.add(MapEntry(
          'Content-Type',
          bodyMode == 'json'
              ? 'application/json'
              : 'text/plain; charset=utf-8'));
    }
    return PreparedRequest(
      method: method.toUpperCase(),
      url: resolvedUrl,
      headers: resolvedHeaders,
      bodyMode: bodyMode,
      body: resolvedBody,
      unresolved: unresolved.toList(),
    );
  }

  Future<HttpResult> run(
    PreparedRequest prepared, {
    int timeoutSec = 30,
    bool followRedirects = true,
    bool Function()? isCancelled,
  }) async {
    final started = DateTime.now().millisecondsSinceEpoch;
    HttpClientRequest? openRequest;
    void checkCancelled() {
      if (isCancelled != null && isCancelled()) {
        throw const RunCancelled();
      }
    }

    try {
      checkCancelled();
      final uri = Uri.tryParse(prepared.url);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        developer.log('skip, URL 非法不发送, url: ${prepared.url}');
        return HttpResult(
            ok: false, error: 'invalid url', elapsedMs: 0);
      }
      if (uri.scheme != 'http' && uri.scheme != 'https') {
        return HttpResult(
            ok: false, error: 'unsupported scheme ${uri.scheme}');
      }
      final timedOut = HttpResult(
        ok: false,
        error: 'request timed out after ${timeoutSec}s',
        elapsedMs: DateTime.now().millisecondsSinceEpoch - started,
      );
      var deadlineHit = false;
      Future<HttpResult> attempt() async {
        var current = uri;
        var redirects = 0;
        while (true) {
          checkCancelled();
          final request =
              await _client.openUrl(prepared.method, current);
          openRequest = request;
          request.followRedirects = false;
          request.persistentConnection = false;
          for (final header in prepared.headers) {
            if (header.key.toLowerCase() == 'host') {
              continue;
            }
            request.headers.add(header.key, header.value);
          }
          if (prepared.body.isNotEmpty && prepared.bodyMode != 'none') {
            final bytes = utf8.encode(prepared.body);
            request.headers.contentLength = bytes.length;
            request.add(bytes);
          }
          final response = await request.close();
          checkCancelled();
          if (followRedirects &&
              response.isRedirect &&
              response.headers.value('location') != null &&
              redirects < 10) {
            final location = response.headers.value('location')!;
            final next = current.resolveUri(Uri.parse(location));
            await response.drain<void>();
            redirects++;
            developer.log(
                'hit, 跟随重定向, from: $current, to: $next, redirects: $redirects');
            current = next;
            if (redirects >= 3 &&
                (response.statusCode == 301 || response.statusCode == 302)) {
              prepared = PreparedRequest(
                method: prepared.method == 'HEAD' ? 'HEAD' : 'GET',
                url: prepared.url,
                headers: prepared.headers,
                bodyMode: 'none',
                body: '',
                unresolved: prepared.unresolved,
              );
            }
            continue;
          }
          final builder = BytesBuilder(copy: false);
          var truncated = false;
          await for (final chunk in response) {
            checkCancelled();
            if (deadlineHit) {
              break;
            }
            builder.add(chunk);
            if (builder.length > maxBodyBytes) {
              truncated = true;
              openRequest?.abort();
              break;
            }
          }
          var bytes = builder.takeBytes();
          if (truncated) {
            bytes = Uint8List.sublistView(bytes, 0, maxBodyBytes);
            developer.log(
                'hit, 响应体超过上限已截断, maxBodyBytes: $maxBodyBytes, url: $current');
          }
          final responseHeaders = <MapEntry<String, String>>[];
          response.headers.forEach((name, values) {
            responseHeaders.add(MapEntry(name, values.join(', ')));
          });
          final elapsed = DateTime.now().millisecondsSinceEpoch - started;
          final contentType =
              response.headers.contentType?.toString() ?? '';
          developer.log(
              'done, 请求完成, method: ${prepared.method}, url: $current, status: ${response.statusCode}, elapsedMs: $elapsed, sizeBytes: ${bytes.length}, redirects: $redirects');
          return HttpResult(
            ok: true,
            status: response.statusCode,
            statusText: response.reasonPhrase,
            headers: responseHeaders,
            bodyBytes: bytes,
            contentType: contentType,
            elapsedMs: elapsed,
            redirects: redirects,
            finalUrl: current.toString(),
          );
        }
      }

      return await attempt().timeout(Duration(seconds: timeoutSec),
          onTimeout: () {
        deadlineHit = true;
        openRequest?.abort();
        developer.log(
            'fail, 请求超时已中止, timeoutSec: $timeoutSec, url: ${prepared.url}');
        return timedOut;
      });
    } on RunCancelled {
      openRequest?.abort();
      developer.log('skip, 请求被用户取消, url: ${prepared.url}');
      return HttpResult(
        ok: false,
        error: 'cancelled',
        elapsedMs: DateTime.now().millisecondsSinceEpoch - started,
      );
    } on HandshakeException catch (err) {
      developer.log(
          'fail, TLS 握手失败, url: ${prepared.url}, err: ${err.message}');
      return HttpResult(
        ok: false,
        error: 'TLS handshake failed: ${err.message}',
        elapsedMs: DateTime.now().millisecondsSinceEpoch - started,
      );
    } on SocketException catch (err) {
      developer.log(
          'fail, 网络错误, url: ${prepared.url}, err: ${err.message}');
      return HttpResult(
        ok: false,
        error: err.message,
        elapsedMs: DateTime.now().millisecondsSinceEpoch - started,
      );
    } catch (err) {
      developer.log('fail, 请求执行异常, url: ${prepared.url}, err: $err');
      return HttpResult(
        ok: false,
        error: '$err',
        elapsedMs: DateTime.now().millisecondsSinceEpoch - started,
      );
    }
  }

  void close() {
    if (!kIsWeb) {
      _client.close(force: true);
    }
  }
}