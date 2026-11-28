import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/ui/request_search.dart';

Request _request(String id, String name, String url) => Request(
  id: id,
  collectionId: 'c1',
  name: name,
  method: 'GET',
  url: url,
  headers: '[]',
  params: '[]',
  bodyMode: 'none',
  body: '',
  description: '',
  examples: '[]',
  folderPath: '[]',
  createAt: 0,
  updateAt: 0,
);

void main() {
  final requests = [
    _request('r1', '发送验证码', 'https://api.example.com/sms/sendCode'),
    _request('r2', 'Login', 'https://api.example.com/user/login'),
    _request('r3', '房间详情', 'https://{{host}}/room/detail'),
  ];

  test('空查询与纯空白查询返回全部', () {
    expect(filterRequestsByQuery(requests, ''), requests);
    expect(filterRequestsByQuery(requests, '   '), requests);
  });

  test('名称匹配不区分大小写且忽略首尾空白', () {
    expect(filterRequestsByQuery(requests, ' login ').map((r) => r.id), ['r2']);
    expect(filterRequestsByQuery(requests, '验证码').map((r) => r.id), ['r1']);
  });

  test('URL 匹配不区分大小写，{{var}} 保留原文可搜', () {
    expect(filterRequestsByQuery(requests, 'SENDCODE').map((r) => r.id), [
      'r1',
    ]);
    expect(filterRequestsByQuery(requests, '{{host}}').map((r) => r.id), [
      'r3',
    ]);
    expect(filterRequestsByQuery(requests, 'room/').map((r) => r.id), ['r3']);
  });

  test('名称与 URL 任一命中即保留，顺序不变', () {
    expect(filterRequestsByQuery(requests, 'login').map((r) => r.id), ['r2']);
    expect(filterRequestsByQuery(requests, 'o').map((r) => r.id), [
      'r1',
      'r2',
      'r3',
    ]);
  });

  test('无命中返回空列表', () {
    expect(filterRequestsByQuery(requests, '不存在'), isEmpty);
    expect(normalizeRequestQuery('  AbC '), 'abc');
  });
}
