import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../data/app_db.dart';
import '../postman/postman_codec.dart';
import 'docs_client.dart';

class DocsAutoSync {
  DocsAutoSync(
    this.db, {
    this._httpClient,
    this.debounce = const Duration(seconds: 5),
  });

  final AppDb db;
  final Duration debounce;
  final http.Client? _httpClient;

  Timer? _timer;
  Future<void>? _running;
  String? _pendingReason;
  bool _disposed = false;

  static String fingerprintOf(String collectionJson, String name,
          String password, int refreshHours) =>
      sha256
          .convert(
              utf8.encode('$collectionJson\n$name\n$password\n$refreshHours'))
          .toString();

  static String settingsKey(String collectionId) =>
      '${AppDb.docsPublishKeyPrefix}$collectionId';

  void schedule(String reason, {bool immediate = false}) {
    if (_disposed) {
      return;
    }
    unawaited(_arm(reason, immediate));
  }

  Future<void> _arm(String reason, bool immediate) async {
    try {
      final publishes = await db.allPublishes();
      if (_disposed || publishes.isEmpty) {
        return;
      }
      if (immediate) {
        _timer?.cancel();
        _timer = null;
        await runNow(reason);
        return;
      }
      _timer?.cancel();
      _timer = Timer(debounce, () => unawaited(runNow(reason)));
    } catch (e) {
      developer.log('fail, 文档自动更新调度失败, reason: $reason, err: $e');
    }
  }

  Future<void> runNow(String reason) async {
    if (_disposed) {
      return;
    }
    if (_running != null) {
      _pendingReason = reason;
      return;
    }
    final future = _run(reason);
    _running = future;
    try {
      await future;
    } finally {
      _running = null;
      final pending = _pendingReason;
      _pendingReason = null;
      if (pending != null && !_disposed) {
        await runNow(pending);
      }
    }
  }

  Future<void> _run(String reason) async {
    try {
      final publishes = await db.allPublishes();
      if (publishes.isEmpty) {
        return;
      }
      final settings = await db.settingsMap();
      final rawUrl = (settings[AppDb.docsServerUrlKey] ?? '').isNotEmpty
          ? settings[AppDb.docsServerUrlKey]!
          : settings[AppDb.syncServerUrlKey] ?? '';
      if (rawUrl.trim().isEmpty) {
        developer.log('skip, 未配置文档服务端不自动更新, reason: $reason');
        return;
      }
      final token = settings[AppDb.docsServerTokenKey] ?? '';
      if (token.isEmpty) {
        developer.log('skip, 文档服务端未登录不自动更新, reason: $reason');
        return;
      }
      final baseUrl = DocsClient.normalizeUrl(rawUrl);
      final client = DocsClient(baseUrl, client: _httpClient);
      var updated = 0;
      var unchanged = 0;
      for (final publish in publishes) {
        if (_disposed) {
          return;
        }
        final collection = await db.collectionById(publish.collectionId);
        if (collection == null) {
          await db.removePublish(publish.collectionId);
          developer.log(
              'skip, 发布记录对应集合已不存在清理, collectionId: ${publish.collectionId}');
          continue;
        }
        final requests = await db.requestsOf(collection.id);
        final collectionJson = const JsonEncoder.withIndent('  ')
            .convert(PostmanCodec.exportCollection(collection, requests));
        final fingerprint = fingerprintOf(collectionJson, collection.name,
            publish.password, publish.refreshHours);
        final stored = await db.setting(settingsKey(collection.id));
        if (stored == fingerprint) {
          unchanged++;
          continue;
        }
        try {
          await client.publish(
            token: token,
            docId: publish.docId,
            name: collection.name,
            password: publish.password,
            refreshHours: publish.refreshHours,
            collectionJson: collectionJson,
          );
        } on DocsHttpException catch (e) {
          if (e.status == 401) {
            await db.setSetting(AppDb.docsServerTokenKey, '');
            developer.log(
                'fail, 文档自动更新 token 失效已清除待重新登录, docId: ${publish.docId}, err: $e');
            return;
          }
          developer.log(
              'fail, 文档自动更新失败下次变化重试, docId: ${publish.docId}, status: ${e.status}, err: $e');
          continue;
        }
        await db.setSetting(settingsKey(collection.id), fingerprint);
        await db.upsertPublish(
          collectionId: collection.id,
          docId: publish.docId,
          password: publish.password,
          refreshHours: publish.refreshHours,
        );
        updated++;
        developer.log(
            'done, 已发布文档自动更新, collectionId: ${collection.id}, docId: ${publish.docId}, requests: ${requests.length}');
      }
      developer.log(
          'done, 文档自动更新检查完成, reason: $reason, updated: $updated, unchanged: $unchanged');
    } catch (e) {
      developer.log('fail, 文档自动更新执行失败, reason: $reason, err: $e');
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}