import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DocsPreview {
  static const _snippetsTag =
      '<script src="/assets/docs_snippets.js"></script>';
  static const _markdownTag =
      '<script src="/assets/docs_markdown.js"></script>';
  static const _docIdLine = 'const docId = "__DOC_ID__";';
  static const _logoRef = 'src="/logo.png"';
  static const _gate = r'''function gate(message, name) {
  root.innerHTML = `<div class="gate-wrap"><div class="gate">
    <div class="brand"><img src="/logo.png" alt="">postBaby</div>
    <h1>该文档需要访问密码</h1>
    <p>${esc(name || '')}</p>
    <input type="password" id="pw" placeholder="访问密码" autofocus>
    <button id="go">查看文档</button>
    <div class="err" id="err">${esc(message || '')}</div>
  </div></div>`;
  const pw = document.getElementById('pw');
  const submit = async () => {
    const res = await fetch(`/api/docs/${docId}/unlock`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ password: pw.value }),
    });
    if (res.ok) { state.password = pw.value; render(await res.json()); return; }
    document.getElementById('err').textContent = res.status === 401 ? '密码错误' : '加载失败: ' + res.status;
  };
  document.getElementById('go').onclick = submit;
  pw.onkeydown = e => { if (e.key === 'Enter') submit(); };
}''';
  static const _refreshFns = r'''function armRefresh() {
  clearTimeout(state.refreshTimer);
  const hours = Number(state.refreshHours);
  if (!Number.isFinite(hours) || hours <= 0) return;
  state.refreshTimer = setTimeout(refreshView, hours * 3600 * 1000);
}

async function refreshView() {
  try {
    let res;
    if (state.password !== null) {
      res = await fetch(`/api/docs/${docId}/unlock`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ password: state.password }),
      });
    } else {
      res = await fetch(`/api/docs/${docId}/view`);
    }
    if (res.ok) {
      const view = await res.json();
      if (view.locked) {
        state.password = null;
        gate('密码已变更，请重新输入', view.name);
        return;
      }
      render(view);
      return;
    }
    if (res.status === 404) {
      clearTimeout(state.refreshTimer);
      root.innerHTML = '<div class="gate-wrap"><div class="empty">文档不存在或已删除</div></div>';
      return;
    }
  } catch (_) {}
  armRefresh();
}

''';
  static const _bootstrap = r'''(async () => {
  restoreSizes();
  const res = await fetch(`/api/docs/${docId}/view`);
  if (!res.ok) {
    root.innerHTML = '<div class="gate-wrap"><div class="empty">文档不存在或已删除</div></div>';
    return;
  }
  const view = await res.json();
  if (view.locked) gate('', view.name); else render(view);
})();''';

  static String buildOfflineHtml({
    required String template,
    required String snippetsJs,
    required String markdownJs,
    required String logoDataUri,
    required Map<String, dynamic> view,
  }) {
    for (final anchor in [
      _snippetsTag,
      _markdownTag,
      _docIdLine,
      _logoRef,
      _gate,
      _refreshFns,
      _bootstrap,
    ]) {
      if (!template.contains(anchor)) {
        developer.log(
            'fail, 文档模板锚点缺失无法生成离线预览, anchor: ${anchor.split('\n').first}');
        throw Exception('docs template changed: preview anchor missing');
      }
    }
    final safeJs = snippetsJs.replaceAll('</script', r'<\/script');
    final safeMarkdownJs = markdownJs.replaceAll('</script', r'<\/script');
    var html = template.replaceAll(
        _markdownTag, '<script>\n$safeMarkdownJs\n</script>');
    html = html.replaceAll(_snippetsTag, '<script>\n$safeJs\n</script>');
    html = html.replaceAll('$_gate\n\n', '');
    html = html.replaceAll(_refreshFns, '');
    html = html.replaceAll('$_docIdLine\n', '');
    html = html.replaceAll(_bootstrap, 'restoreSizes();\nrender(__PB_VIEW__);');
    html = html.replaceAll(_logoRef, 'src="$logoDataUri"');
    if (html.contains('/api/')) {
      developer.log('fail, 离线预览仍残留服务端调用');
      throw Exception('offline preview still contains server api calls');
    }
    return html.replaceFirst('__PB_VIEW__', _scriptSafeJson(view));
  }

  static String _scriptSafeJson(Object? value) => jsonEncode(value)
      .replaceAll('<', r'\u003c')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');

  static Future<String> generate({
    required String name,
    required String collectionJson,
    required String collectionId,
    int? nowMs,
    String? dirPath,
  }) async {
    final template = await rootBundle.loadString('server/web/docs.html');
    final snippetsJs =
        await rootBundle.loadString('server/web/docs_snippets.js');
    final markdownJs =
        await rootBundle.loadString('server/web/docs_markdown.js');
    final logo = await rootBundle.load('assets/logo.png');
    final logoDataUri =
        'data:image/png;base64,${base64Encode(logo.buffer.asUint8List())}';
    final html = buildOfflineHtml(
      template: template,
      snippetsJs: snippetsJs,
      markdownJs: markdownJs,
      logoDataUri: logoDataUri,
      view: {
        'name': name,
        'updateAt': nowMs ?? DateTime.now().millisecondsSinceEpoch,
        'refreshHours': 0,
        'collection': jsonDecode(collectionJson),
      },
    );
    final dir = dirPath ?? Directory.systemTemp.path;
    final file = File('$dir/postbaby_preview_$collectionId.html');
    await file.writeAsString(html, flush: true);
    developer.log(
        'done, 本地文档预览已生成, collectionId: $collectionId, path: ${file.path}, bytes: ${await file.length()}');
    return file.path;
  }

  static Future<void> openFile(String path) async {
    final ProcessResult result;
    if (!kIsWeb && Platform.isMacOS) {
      result = await Process.run('open', [path]);
    } else if (!kIsWeb && Platform.isWindows) {
      result = await Process.run('cmd', ['/c', 'start', '', path]);
    } else if (!kIsWeb && Platform.isLinux) {
      result = await Process.run('xdg-open', [path]);
    } else {
      developer.log('skip, 当前平台不支持本地文档预览, web: $kIsWeb');
      throw Exception('local preview is not supported on this platform');
    }
    if (result.exitCode != 0) {
      developer.log(
          'fail, 系统浏览器打开预览失败, path: $path, exitCode: ${result.exitCode}, stderr: ${result.stderr}');
      throw Exception('open browser failed: ${result.stderr}');
    }
    developer.log('done, 预览已交由系统浏览器打开, path: $path');
  }
}