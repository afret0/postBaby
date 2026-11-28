import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/http/request_runner.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';

Future<AppState> _readyState(AppDb db) async {
  final state = AppState(db, SyncEngine(db));
  await state.init();
  await state.createRequest(state.collections.first.id);
  return state;
}

HttpResult _okResult() => HttpResult(
      ok: true,
      status: 200,
      bodyBytes: Uint8List.fromList(utf8.encode('{"a":1}')),
      contentType: 'application/json',
    );

PreparedRequest _prepared() => PreparedRequest(
      method: 'GET',
      url: 'https://example.com',
      headers: const [],
      bodyMode: 'none',
      body: '',
      unresolved: const [],
    );

void main() {
  test('发送后的响应在同一请求的同步刷新后保留', () async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final id = state.requestId!;
    state.lastResult = _okResult();
    state.lastPrepared = _prepared();

    await state.refreshAfterSync();

    expect(state.requestId, id);
    expect(state.lastResult, isNotNull);
    expect(state.lastResult!.status, 200);
    expect(state.lastPrepared, isNotNull);

    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  test('打开中的请求被远端更新后响应仍保留', () async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final id = state.requestId!;
    state.lastResult = _okResult();
    final stored = state.openRequest!;
    await db.saveRequest(stored.copyWith(
        name: 'renamed remotely', updateAt: stored.updateAt + 1000));

    await state.refreshAfterSync();

    expect(state.requestId, id);
    expect(state.openRequest!.name, 'renamed remotely');
    expect(state.lastResult, isNotNull);
    expect(state.lastResult!.status, 200);

    state.dispose();
    state.sync.dispose();
    await db.close();
  });

  test('打开中的请求被远端删除后响应清空', () async {
    final db = AppDb(NativeDatabase.memory());
    final state = await _readyState(db);
    final id = state.requestId!;
    state.lastResult = _okResult();
    state.lastPrepared = _prepared();
    await db.deleteRequest(id);

    await state.refreshAfterSync();

    expect(state.requestId, isNull);
    expect(state.openRequest, isNull);
    expect(state.lastResult, isNull);
    expect(state.lastPrepared, isNull);

    state.dispose();
    state.sync.dispose();
    await db.close();
  });
}