import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/data/app_db.dart';
import 'package:postbaby/snippet/snippet_gen.dart';
import 'package:postbaby/state/app_state.dart';
import 'package:postbaby/sync/sync_engine.dart';

Request _request({
  String method = 'POST',
  String url = 'http://127.0.0.1:10005/gift/brush',
  List<KvEntry> headers = const [],
  List<KvEntry> params = const [],
  String bodyMode = 'json',
  String body = '',
}) =>
    Request(
      id: 'r1',
      collectionId: 'c1',
      name: 'brush',
      method: method,
      url: url,
      headers: KvEntry.listToJson(headers),
      params: KvEntry.listToJson(params),
      bodyMode: bodyMode,
      body: body,
      description: '',
      examples: '[]',
      folderPath: '[]',
      createAt: 0,
      updateAt: 0,
    );

void main() {
  group('SnippetInput', () {
    test('preserves {{var}} raw and appends enabled params', () {
      final input = SnippetInput.fromRequest(_request(
        url: 'http://127.0.0.1:10005/gift/brush',
        headers: [KvEntry(key: 'token', value: '{{token_uid_1}}')],
        params: [
          KvEntry(key: 'a', value: '1'),
          KvEntry(key: 'off', value: 'x', enabled: false),
          KvEntry(key: 'b', value: '{{v}}'),
        ],
        body: '{"giftId": "{{gift_id}}"}',
      ));
      expect(input.url, 'http://127.0.0.1:10005/gift/brush?a=1&b={{v}}');
      expect(input.headers.first.value, '{{token_uid_1}}');
      expect(input.bodyText.contains('"{{gift_id}}"'), true);
      expect(input.bodyIsJson, true);
      expect(input.headerValue('content-type'), 'application/json');
    });

    test('existing ? merges with & and existing content-type wins', () {
      final input = SnippetInput.fromRequest(_request(
        url: 'https://api.example.com/x?keep=1',
        headers: [KvEntry(key: 'Content-Type', value: 'application/vnd+json')],
        params: [KvEntry(key: 'a', value: '2')],
        body: '{}',
      ));
      expect(input.url, 'https://api.example.com/x?keep=1&a=2');
      expect(input.headerValue('Content-Type'), 'application/vnd+json');
      expect(input.headers.length, 1);
    });

    test('invalid json body kept verbatim, raw mode gets text/plain', () {
      final broken = SnippetInput.fromRequest(_request(body: '{oops'));
      expect(broken.bodyText, '{oops');
      expect(broken.bodyIsJson, false);
      final raw = SnippetInput.fromRequest(
          _request(bodyMode: 'raw', body: 'hello'));
      expect(raw.headerValue('content-type'), 'text/plain; charset=utf-8');
    });

    test('kv modes keep enabled entries only', () {
      final input = SnippetInput.fromRequest(_request(
        bodyMode: 'urlencoded',
        body: KvEntry.listToJson([
          KvEntry(key: 'k', value: 'v'),
          KvEntry(key: 'gone', value: 'x', enabled: false),
        ]),
      ));
      expect(input.form.length, 1);
      expect(input.formEncoded, 'k=v');
      expect(input.headerValue('content-type'),
          'application/x-www-form-urlencoded');
    });

    test('vars resolve url, header key/value, params and json body', () {
      final input = SnippetInput.fromRequest(
        _request(
          url: '{{http://}}{{host}}:{{game-port}}/x',
          headers: [KvEntry(key: '{{token_1}}', value: '{{token_1_value}}')],
          params: [KvEntry(key: '{{pkey}}', value: '{{pval}}')],
          body: '{"uid": "{{uid}}"}',
        ),
        vars: {
          'http://': 'http://',
          'host': '127.0.0.1',
          'game-port': '10005',
          'token_1': 'authorization',
          'token_1_value': 'Bearer abc',
          'pkey': 'a',
          'pval': '1',
          'uid': '42',
        },
      );
      expect(input.url, 'http://127.0.0.1:10005/x?a=1');
      expect(input.headers.first.key, 'authorization');
      expect(input.headers.first.value, 'Bearer abc');
      expect(input.bodyText.contains('"42"'), true);
      expect(input.bodyIsJson, true);
      final out = snippetLanguageById('curl')!.generate(input);
      expect(out.contains("'authorization: Bearer abc'"), true);
      expect(out.contains('{{'), false);
    });

    test('undefined vars stay raw when vars given', () {
      final input = SnippetInput.fromRequest(
        _request(
          url: '{{host}}/x',
          headers: [KvEntry(key: '{{nope}}', value: '{{missing}}')],
        ),
        vars: {'other': 'x'},
      );
      expect(input.url, '{{host}}/x');
      expect(input.headers.first.key, '{{nope}}');
      expect(input.headers.first.value, '{{missing}}');
    });

    test('resolved content-type key suppresses auto add', () {
      final input = SnippetInput.fromRequest(
        _request(
          headers: [KvEntry(key: '{{ct}}', value: 'application/vnd+json')],
          body: '{}',
        ),
        vars: {'ct': 'Content-Type'},
      );
      expect(input.headers.length, 1);
      expect(input.headerValue('content-type'), 'application/vnd+json');
    });

    test('kv body vars resolve', () {
      final input = SnippetInput.fromRequest(
        _request(
          bodyMode: 'urlencoded',
          body: KvEntry.listToJson([KvEntry(key: '{{k}}', value: '{{v}}')]),
        ),
        vars: {'k': 'uid', 'v': '42'},
      );
      expect(input.formEncoded, 'uid=42');
    });
  });

  group('curl', () {
    final curl = snippetLanguageById('curl')!;

    test('GET minimal has no --request and no body', () {
      final out = curl.generate(SnippetInput.fromRequest(
          _request(method: 'GET', bodyMode: 'none')));
      expect(out,
          "curl --location 'http://127.0.0.1:10005/gift/brush'");
    });

    test('POST json matches Postman shape with pretty body', () {
      final out = curl.generate(SnippetInput.fromRequest(_request(
        headers: [
          KvEntry(key: 'token', value: '{{token_uid_1}}'),
        ],
        body: '{"roomId":"3293869","giftId":"{{gift_id}}","num":1}',
      )));
      expect(out, [
        "curl --location 'http://127.0.0.1:10005/gift/brush' \\",
        "--header 'token: {{token_uid_1}}' \\",
        "--header 'Content-Type: application/json' \\",
        "--data '{",
        '  "roomId": "3293869",',
        '  "giftId": "{{gift_id}}",',
        '  "num": 1',
        "}'",
      ].join('\n'));
    });

    test('method flags: PUT explicit, HEAD --head, GET with body explicit',
        () {
      final put = curl.generate(
          SnippetInput.fromRequest(_request(method: 'PUT', body: '{}')));
      expect(put.contains('--request PUT'), true);
      final head = curl.generate(SnippetInput.fromRequest(
          _request(method: 'HEAD', bodyMode: 'none')));
      expect(head.contains('--head'), true);
      expect(head.contains('--request'), false);
      final getBody = curl
          .generate(SnippetInput.fromRequest(_request(method: 'GET', body: '{}')));
      expect(getBody.contains('--request GET'), true);
      final emptyPost = curl.generate(
          SnippetInput.fromRequest(_request(bodyMode: 'none')));
      expect(emptyPost.contains('--request POST'), true);
    });

    test('single quotes escaped shell-safe', () {
      final out = curl.generate(SnippetInput.fromRequest(_request(
        headers: [KvEntry(key: 'x', value: "it's")],
        body: '{}',
      )));
      expect(out.contains(r"--header 'x: it'\''s'"), true);
    });

    test('urlencoded uses --data-urlencode, formdata uses --form', () {
      final urlencoded = curl.generate(SnippetInput.fromRequest(_request(
        bodyMode: 'urlencoded',
        body: KvEntry.listToJson([KvEntry(key: 'k', value: 'a b')]),
      )));
      expect(urlencoded.contains("--data-urlencode 'k=a b'"), true);
      final formdata = curl.generate(SnippetInput.fromRequest(_request(
        bodyMode: 'formdata',
        body: KvEntry.listToJson([KvEntry(key: 'k', value: 'v')]),
      )));
      expect(formdata.contains("--form 'k=\"v\"'"), true);
    });

    test('raw text uses --data-raw', () {
      final out = curl.generate(SnippetInput.fromRequest(
          _request(bodyMode: 'raw', body: 'plain')));
      expect(out.contains("--data-raw 'plain'"), true);
    });
  });

  group('other languages', () {
    test('HTTP raw shows request line, derived Host and body', () {
      final out = snippetLanguageById('http')!.generate(
          SnippetInput.fromRequest(_request(body: '{"a":1}')));
      expect(out.startsWith('POST /gift/brush HTTP/1.1\n'), true);
      expect(out.contains('Host: 127.0.0.1:10005\n'), true);
      expect(out.contains('"a": 1'), true);
    });

    test('python requests escapes multiline payload into one literal', () {
      final out = snippetLanguageById('python-requests')!
          .generate(SnippetInput.fromRequest(_request(body: '{"a":1}')));
      expect(out.contains(r'payload = "{\n  \"a\": 1\n}"'), true);
      expect(out.contains('requests.request("POST", url, headers=headers, data=payload)'), true);
    });

    test('fetch uses JSON.stringify for valid json and skips empty sections',
        () {
      final language = snippetLanguageById('js-fetch')!;
      final post = language
          .generate(SnippetInput.fromRequest(_request(body: '{"a":1}')));
      expect(post.contains('const raw = JSON.stringify({'), true);
      final get = language.generate(SnippetInput.fromRequest(_request(
          method: 'GET', bodyMode: 'none', url: 'https://api.example.com/x')));
      expect(get.contains('myHeaders'), false);
      expect(get.contains('body:'), false);
      expect(get.contains('\n\n  redirect'), false);
    });

    test('node native splits host, port and path', () {
      final out = snippetLanguageById('node-native')!
          .generate(SnippetInput.fromRequest(_request(body: '{}')));
      expect(out.contains("var http = require('follow-redirects').http;"), true);
      expect(out.contains("hostname: '127.0.0.1',"), true);
      expect(out.contains('port: 10005,'), true);
      expect(out.contains("path: '/gift/brush',"), true);
    });

    test('every language generates for every body shape', () {
      final inputs = [
        SnippetInput.fromRequest(_request(
            method: 'GET',
            bodyMode: 'none',
            url: 'https://api.example.com/plain')),
        SnippetInput.fromRequest(
            _request(url: 'https://api.example.com/plain', body: '{"a":1}')),
        SnippetInput.fromRequest(_request(
            url: 'https://api.example.com/plain',
            bodyMode: 'urlencoded',
            body: KvEntry.listToJson([KvEntry(key: 'k', value: 'v')]))),
        SnippetInput.fromRequest(_request(
            url: 'https://api.example.com/plain',
            bodyMode: 'formdata',
            body: KvEntry.listToJson([KvEntry(key: 'k', value: 'v')]))),
      ];
      for (final language in snippetLanguages) {
        for (final input in inputs) {
          final out = language.generate(input);
          expect(out.trim(), isNotEmpty,
              reason: '${language.id} produced empty snippet');
          expect(out.contains('api.example.com'), true,
              reason: '${language.id} lost the host');
        }
      }
    });
  });

  group('splitSnippetUrl', () {
    test('keeps {{var}} host intact and defaults scheme https', () {
      final parts = splitSnippetUrl('{{host}}/api');
      expect(parts.scheme, 'https');
      expect(parts.host, '{{host}}');
      expect(parts.port, '');
      expect(parts.pathAndQuery, '/api');
    });

    test('variable port stays attached to host', () {
      final parts = splitSnippetUrl('http://127.0.0.1:{{port}}/x');
      expect(parts.host, '127.0.0.1:{{port}}');
      expect(parts.port, '');
    });
  });

  group('AppState persistence', () {
    test('close persists and next startup stays closed', () async {
      final db = AppDb(NativeDatabase.memory());
      final sync = SyncEngine(db);
      final state = AppState(db, sync);
      await state.init();
      expect(state.snippetOpen, true);
      expect(state.snippetLang, 'curl');
      await state.setSnippetOpen(false);
      expect(await db.setting(AppDb.snippetOpenKey), 'false');
      await sync.requestSync('manual');
      state.dispose();
      sync.dispose();

      final sync2 = SyncEngine(db);
      final reborn = AppState(db, sync2);
      await reborn.init();
      expect(reborn.snippetOpen, false);
      await sync2.requestSync('manual');
      reborn.dispose();
      sync2.dispose();
      await db.close();
    });

    test('language persists and unknown stored value falls back to curl',
        () async {
      final db = AppDb(NativeDatabase.memory());
      await db.setSetting(AppDb.snippetLangKey, 'nope');
      final sync = SyncEngine(db);
      final state = AppState(db, sync);
      await state.init();
      expect(state.snippetLang, 'curl');
      await state.setSnippetLang('go');
      expect(await db.setting(AppDb.snippetLangKey), 'go');
      await state.setSnippetLang('bogus');
      expect(state.snippetLang, 'go');
      await sync.requestSync('manual');
      state.dispose();
      sync.dispose();
      await db.close();
    });
  });
}