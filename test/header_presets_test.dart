import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';

class _UnusedStore implements RemoteStore {
  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'unused';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async =>
      RemoteReadResult.missing();

  @override
  Future<String?> write(String path, Uint8List bytes) async => null;

  @override
  Future<void> remove(String path) async {}

  @override
  Future<List<String>> listDevices() async => [];

  @override
  Future<List<String>> listKeys(String prefix) async => [];
}

void main() {
  group('HeaderPresets.apply', () {
    test('同名覆盖值并启用，保留描述与 secret', () {
      final headers = [
        KvEntry(
            key: '_uid',
            value: '1',
            enabled: false,
            description: 'd',
            secret: true),
        KvEntry(key: 'token', value: 'old'),
      ];
      final next =
          HeaderPresets.apply(headers, HeaderPreset(key: '_uid', value: '2'));
      expect(next.length, 2);
      expect(next[0].value, '2');
      expect(next[0].enabled, isTrue);
      expect(next[0].description, 'd');
      expect(next[0].secret, isTrue);
      expect(next[1].value, 'old');
    });

    test('无同名新增一行且默认启用', () {
      final next = HeaderPresets.apply([KvEntry(key: 'token', value: 'x')],
          HeaderPreset(key: '_uid', value: '2'));
      expect(next.length, 2);
      expect(next.last.key, '_uid');
      expect(next.last.value, '2');
      expect(next.last.enabled, isTrue);
      expect(next.last.description, '');
      expect(next.last.secret, isFalse);
    });

    test('键大小写不同视为不同名，新增而非覆盖', () {
      final next = HeaderPresets.apply([KvEntry(key: 'Token', value: 'x')],
          HeaderPreset(key: 'token', value: 'y'));
      expect(next.length, 2);
      expect(next.first.value, 'x');
      expect(next.last.key, 'token');
    });

    test('多行同名只覆盖第一行', () {
      final next = HeaderPresets.apply([
        KvEntry(key: '_uid', value: '1'),
        KvEntry(key: '_uid', value: '2'),
      ], HeaderPreset(key: '_uid', value: '9'));
      expect(next.length, 2);
      expect(next[0].value, '9');
      expect(next[1].value, '2');
    });

    test('空值预设与空 headers', () {
      final next = HeaderPresets.apply([], HeaderPreset(key: 'opId'));
      expect(next.single.key, 'opId');
      expect(next.single.value, '');
      expect(next.single.enabled, isTrue);
    });

    test('value 的 {{var}} 占位符原样保留，发送时才解析', () {
      final next = HeaderPresets.apply(
          [], HeaderPreset(key: 'Authorization', value: 'Bearer {{token}}'));
      expect(next.single.value, 'Bearer {{token}}');
    });
  });

  group('HeaderPresets 编解码', () {
    test('roundtrip 保留展示名、空值与顺序', () {
      final presets = [
        HeaderPreset(name: '用户1', key: '_uid', value: '1'),
        HeaderPreset(key: 'token', value: '23456789'),
        HeaderPreset(key: 'opId'),
      ];
      final decoded = HeaderPresets.decode(HeaderPresets.encode(presets));
      expect([for (final p in decoded) p.name], ['用户1', '', '']);
      expect([for (final p in decoded) p.key], ['_uid', 'token', 'opId']);
      expect([for (final p in decoded) p.value], ['1', '23456789', '']);
    });

    test('encode 空展示名不写 name 字段', () {
      final raw = HeaderPresets.encode([
        HeaderPreset(key: '_uid', value: '1'),
        HeaderPreset(name: '用户2', key: '_uid', value: '2'),
      ]);
      expect(jsonDecode(raw), [
        {'key': '_uid', 'value': '1'},
        {'name': '用户2', 'key': '_uid', 'value': '2'},
      ]);
    });

    test('decode 旧格式无 name 字段回退空展示名', () {
      final decoded = HeaderPresets.decode('[{"key":"_uid","value":"1"}]');
      expect(decoded.single.name, '');
      expect(decoded.single.menuLabel, '_uid: 1');
    });

    test('decode 空串与非列表返回空', () {
      expect(HeaderPresets.decode(''), isEmpty);
      expect(HeaderPresets.decode('{}'), isEmpty);
    });
  });

  group('menuLabel 显示口径', () {
    test('展示名非空只显示展示名', () {
      expect(HeaderPreset(name: '用户1', key: '_uid', value: '1').menuLabel,
          '用户1');
    });

    test('展示名空维持 key: value，value 空只显示 key', () {
      expect(HeaderPreset(key: '_uid', value: '1').menuLabel, '_uid: 1');
      expect(HeaderPreset(key: 'opId').menuLabel, 'opId');
    });
  });

  group('按工作空间存储', () {
    late AppDb db;
    late AppState state;
    late String ws1;
    late String ws2;

    setUp(() async {
      db = AppDb(NativeDatabase.memory());
      await db.setSetting(AppDb.syncAutoKey, 'false');
      ws1 = await db.createWorkspace('A');
      ws2 = await db.createWorkspace('B');
      state = AppState(db, SyncEngine(db, storeOverride: _UnusedStore()));
      await state.init();
    });

    tearDown(() => db.close());

    test('各工作空间各一份预设且随库持久化', () async {
      await state.selectWorkspace(ws1);
      await state.saveHeaderPresets([HeaderPreset(key: '_uid', value: '1')]);
      await state.selectWorkspace(ws2);
      expect(state.headerPresets, isEmpty);
      await state.saveHeaderPresets([HeaderPreset(key: 'token', value: 't2')]);
      await state.selectWorkspace(ws1);
      expect(state.headerPresets.single.key, '_uid');
      expect(state.headerPresets.single.value, '1');
      final raw = await db.setting('${AppDb.headerPresetsKeyPrefix}$ws1');
      expect(jsonDecode(raw), [
        {'key': '_uid', 'value': '1'}
      ]);
    });

    test('应用预设写入当前请求 headers 并落库', () async {
      await state.selectWorkspace(ws1);
      final colId = await db.createCollection(ws1, 'C');
      final reqId = await db.createRequest(colId, name: 'R');
      await state.refreshAfterSync();
      state.selectRequest(reqId);
      await state.saveHeaderPresets(
          [HeaderPreset(name: '用户1', key: '_uid', value: '1')]);
      state.applyHeaderPreset(state.headerPresets.first);
      await state.flushPendingSave();
      final row = await (db.select(db.requests)
            ..where((t) => t.id.equals(reqId)))
          .getSingle();
      final headers = KvEntry.listFromJson(row.headers);
      expect(headers.single.key, '_uid');
      expect(headers.single.value, '1');
      expect(headers.single.enabled, isTrue);
    });

    test('删除工作空间清理其预设', () async {
      await state.selectWorkspace(ws2);
      await state.saveHeaderPresets([HeaderPreset(key: 'token', value: 'x')]);
      await state.deleteWorkspace(ws2);
      expect(await db.setting('${AppDb.headerPresetsKeyPrefix}$ws2'), '');
    });
  });
}