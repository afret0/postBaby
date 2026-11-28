import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/http/request_runner.dart';
import 'package:postbaby/postman/postman_codec.dart';

void main() {
  test('导出：URL 已带同名 query 时参数表合并不崩溃且保留多值', () async {
    final db = AppDb(NativeDatabase.memory());
    addTearDown(db.close);
    final ws = await db.createWorkspace('W');
    final col = await db.createCollection(ws, 'C');
    final id = await db.createRequest(col,
        name: 'r', url: 'https://api.test/users?uid=1&tag=a');
    final req = (await db.requestsOf(col)).firstWhere((r) => r.id == id);
    await db.saveRequest(req.copyWith(params: jsonEncode([
      {'key': 'uid', 'value': '2', 'enabled': true},
      {'key': 'tag', 'value': 'b', 'enabled': true},
      {'key': 'extra', 'value': 'x', 'enabled': true},
      {'key': 'off', 'value': 'no', 'enabled': false},
    ])));
    final collection = await db.collectionById(col);
    final exported = PostmanCodec.exportCollection(
        collection!, await db.requestsOf(col));
    final request =
        (exported['item'] as List).first['request'] as Map<String, dynamic>;
    final query = (request['url'] as Map)['query'] as List;
    expect(query.map((q) => q['key']), ['uid', 'tag', 'extra']);
    final raw = (request['url'] as Map)['raw'] as String;
    final rawQuery = Uri.parse(raw).queryParametersAll;
    expect(rawQuery['uid'], ['1', '2']);
    expect(rawQuery['tag'], ['a', 'b']);
    expect(rawQuery['extra'], ['x']);
    expect(rawQuery.containsKey('off'), isFalse);
  });

  test('发送：prepare 合并 URL 同名 query 不崩溃且保留多值', () {
    final prepared = RequestRunner.prepare(
      method: 'GET',
      url: 'https://api.test/users?uid=1',
      headers: [],
      params: [
        {'key': 'uid', 'value': '2', 'enabled': 'true'},
        {'key': 'x', 'value': '3'},
      ],
      bodyMode: 'none',
      body: '',
      vars: {},
    );
    final query = Uri.parse(prepared.url).queryParametersAll;
    expect(query['uid'], ['1', '2']);
    expect(query['x'], ['3']);
  });
}