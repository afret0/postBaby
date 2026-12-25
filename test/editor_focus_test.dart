import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/remote_store.dart';
import 'package:postbaby/sync/sync_engine.dart';
import 'package:postbaby/ui/request_editor.dart';
import 'package:postbaby/ui/theme.dart';

class FakeStore implements RemoteStore {
  final Map<String, Uint8List> files = {};

  String etagOf(String path) => '"${Object.hashAll(files[path]!)}"';

  @override
  Future<void> ensureReady() async {}

  @override
  String get describe => 'fake';

  @override
  Future<RemoteReadResult> read(String path, {String? ifNoneMatch}) async {
    final bytes = files[path];
    if (bytes == null) return RemoteReadResult.missing();
    final etag = etagOf(path);
    if (ifNoneMatch != null && ifNoneMatch == etag) {
      return const RemoteReadResult.notModified();
    }
    return RemoteReadResult.found(RemoteObject(bytes, etag));
  }

  @override
  Future<String?> write(String path, Uint8List bytes) async {
    files[path] = bytes;
    return etagOf(path);
  }

  @override
  Future<void> remove(String path) async {
    files.remove(path);
  }

  @override
  Future<List<String>> listDevices() async {
    final ids = <String>{};
    for (final key in files.keys) {
      final parts = key.split('/');
      if (parts.length >= 3 && parts[0] == 'devices') {
        ids.add(parts[1]);
      }
    }
    return ids.toList()..sort();
  }

  @override
  Future<List<String>> listKeys(String prefix) async =>
      files.keys.where((key) => key.startsWith(prefix)).toList()..sort();
}

void main() {
  var now = 1700000000000;
  late AppDb db;
  late SyncEngine engine;
  late AppState state;
  late String requestId;

  setUp(() async {
    now = 1700000000000;
    db = AppDb(NativeDatabase.memory(), clock: () => now);
    await db.setSetting(AppDb.syncAutoKey, 'false');
    engine = SyncEngine(db, storeOverride: FakeStore());
    await engine.init();
    final wsId = await db.createWorkspace('ws');
    final colId = await db.createCollection(wsId, 'col');
    requestId = await db.createRequest(colId, name: 'req', url: 'https://a');
    state = AppState(db, engine);
    state.docsAutoSync.dispose();
    await state.init();
    state.selectRequest(requestId);
  });

  tearDown(() async {
    state.dispose();
    engine.dispose();
    await db.close();
  });

  Future<void> pumpEditor(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPbTheme(Brightness.dark),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: state,
          builder: (_, _) => RequestEditor(state: state),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> saveInRealZone(WidgetTester tester) async {
    now += 1000;
    await tester.runAsync(() => state.flushPendingSave());
    await tester.pumpAndSettle();
  }

  final urlField = find.byWidgetPredicate((w) =>
      w is TextField &&
      w.decoration?.hintText == 'https://api.example.com/{{path}}');
  final monoArea =
      find.byWidgetPredicate((w) => w is TextField && w.expands == true);

  testWidgets('URL 输入落库 bump updateAt 后保持焦点与控制器', (tester) async {
    await pumpEditor(tester);
    await tester.enterText(urlField, 'https://a.test/path');
    await tester.pump();
    final field = tester.widget<TextField>(urlField);
    final focus = field.focusNode!;
    final controller = field.controller!;
    expect(focus.hasFocus, isTrue);

    await saveInRealZone(tester);

    expect(state.openRequest!.url, 'https://a.test/path');
    expect(state.openRequest!.updateAt, now);
    final after = tester.widget<TextField>(urlField);
    expect(identical(after.focusNode, focus), isTrue);
    expect(identical(after.controller, controller), isTrue);
    expect(focus.hasFocus, isTrue);
    expect(controller.text, 'https://a.test/path');
  });

  testWidgets('Body 输入落库 bump updateAt 后保持焦点', (tester) async {
    await pumpEditor(tester);
    await tester.tap(find.text('Body'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('json'));
    await tester.pumpAndSettle();
    await tester.enterText(monoArea, '{"a":1}');
    await tester.pump();
    final focus = tester.widget<TextField>(monoArea).focusNode!;
    expect(focus.hasFocus, isTrue);

    await saveInRealZone(tester);

    expect(state.openRequest!.body, '{"a":1}');
    final after = tester.widget<TextField>(monoArea);
    expect(identical(after.focusNode, focus), isTrue);
    expect(focus.hasFocus, isTrue);
    expect(after.controller!.text, '{"a":1}');
  });

  testWidgets('未聚焦时外部改动仍刷新 URL 与 Body 文本', (tester) async {
    await pumpEditor(tester);
    await tester.tap(find.text('Body'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('json'));
    await tester.pumpAndSettle();
    await tester.enterText(monoArea, '{"a":1}');
    await saveInRealZone(tester);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    now += 1000;
    await tester.runAsync(() async {
      state.updateOpenRequest(
          state.openRequest!.copyWith(url: 'https://b.test', body: '{"b":2}'));
      await state.saveOpenRequestNow();
    });
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(urlField).controller!.text,
        'https://b.test');
    expect(tester.widget<TextField>(monoArea).controller!.text, '{"b":2}');
  });
}