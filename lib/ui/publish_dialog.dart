import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_db.dart';
import '../publish/docs_auto_sync.dart';
import '../publish/docs_client.dart';
import '../publish/docs_preview.dart';
import '../state/app_state.dart';
import '../sync/server_store.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showPublishDialog(
    BuildContext context, AppState state, Collection collection) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PublishDialog(state: state, collection: collection),
  );
}

class _PublishDialog extends StatefulWidget {
  const _PublishDialog({required this.state, required this.collection});

  final AppState state;
  final Collection collection;

  @override
  State<_PublishDialog> createState() => _PublishDialogState();
}

class _PublishDialogState extends State<_PublishDialog> {
  final _serverUrl = TextEditingController();
  final _docName = TextEditingController();
  final _docPassword = TextEditingController();
  final _username = TextEditingController();
  final _accountPassword = TextEditingController();

  Publishe? _existing;
  int _refreshHours = defaultDocRefreshHours;
  bool _needLogin = false;
  bool _passwordVisible = false;
  bool _busy = false;
  String? _error;
  String? _publishedUrl;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _docName.text = widget.collection.name;
    _load();
  }

  Future<void> _load() async {
    final docsUrl = await state.db.setting(AppDb.docsServerUrlKey);
    final syncUrl = await state.db.setting(AppDb.syncServerUrlKey);
    final token = await state.db.setting(AppDb.docsServerTokenKey);
    final existing = await state.db.publishFor(widget.collection.id);
    if (!mounted) {
      return;
    }
    setState(() {
      _serverUrl.text = docsUrl.isNotEmpty ? docsUrl : syncUrl;
      _existing = existing;
      _refreshHours = existing?.refreshHours ?? defaultDocRefreshHours;
      _docPassword.text = existing?.password ?? '';
      _needLogin = token.isEmpty;
      _publishedUrl = existing == null || _serverUrl.text.isEmpty
          ? null
          : '${DocsClient.normalizeUrl(_serverUrl.text)}/docs/${existing.docId}';
    });
  }

  @override
  void dispose() {
    _serverUrl.dispose();
    _docName.dispose();
    _docPassword.dispose();
    _username.dispose();
    _accountPassword.dispose();
    super.dispose();
  }

  Future<String> _tokenFor(DocsClient client, String baseUrl) async {
    var token = await state.db.setting(AppDb.docsServerTokenKey);
    if (token.isNotEmpty && !_needLogin) {
      return token;
    }
    final username = _username.text.trim();
    final password = _accountPassword.text;
    if (username.isEmpty || password.isEmpty) {
      throw Exception('login required: enter username and password');
    }
    token = await client.login(username, password);
    await state.db.setSetting(AppDb.docsServerTokenKey, token);
    return token;
  }

  Future<void> _publish() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final baseUrl = DocsClient.normalizeUrl(_serverUrl.text);
      final client = DocsClient(baseUrl);
      final token = await _tokenFor(client, baseUrl);
      final name = _docName.text.trim();
      if (name.isEmpty) {
        throw Exception('doc name is empty');
      }
      final collectionJson =
          state.exportCollectionJson(widget.collection.id);
      if (collectionJson.isEmpty) {
        throw Exception('collection is empty');
      }
      PublishedDoc doc;
      try {
        doc = await client.publish(
          token: token,
          docId: _existing?.docId,
          name: name,
          password: _docPassword.text,
          refreshHours: _refreshHours,
          collectionJson: collectionJson,
        );
      } on DocsHttpException catch (e) {
        if (e.status != 401) {
          rethrow;
        }
        developer.log('hit, 文档服务 token 失效, 重新登录');
        await state.db.setSetting(AppDb.docsServerTokenKey, '');
        setState(() => _needLogin = true);
        final fresh = await _tokenFor(client, baseUrl);
        doc = await client.publish(
          token: fresh,
          docId: _existing?.docId,
          name: name,
          password: _docPassword.text,
          refreshHours: _refreshHours,
          collectionJson: collectionJson,
        );
      }
      await state.db.setSetting(
          AppDb.docsServerUrlKey, ServerStore.displayAddress(baseUrl));
      await state.db.upsertPublish(
        collectionId: widget.collection.id,
        docId: doc.docId,
        password: _docPassword.text,
        refreshHours: _refreshHours,
      );
      await state.db.setSetting(
        DocsAutoSync.settingsKey(widget.collection.id),
        DocsAutoSync.fingerprintOf(
            collectionJson, name, _docPassword.text, _refreshHours),
      );
      final existing = await state.db.publishFor(widget.collection.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _existing = existing;
        _publishedUrl = doc.url;
        _needLogin = false;
        _busy = false;
      });
      state.showToast('文档已发布');
    } catch (e) {
      developer.log('fail, 发布对话框操作失败, err: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _preview() async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final collectionJson = state.exportCollectionJson(widget.collection.id);
      if (collectionJson.isEmpty) {
        throw Exception('collection is empty');
      }
      final trimmed = _docName.text.trim();
      final path = await DocsPreview.generate(
        name: trimmed.isEmpty ? widget.collection.name : trimmed,
        collectionJson: collectionJson,
        collectionId: widget.collection.id,
      );
      if (!mounted) {
        return;
      }
      await DocsPreview.openFile(path);
      if (!mounted) {
        return;
      }
      setState(() => _busy = false);
      state.showToast('预览已在浏览器打开');
    } catch (e) {
      developer.log('fail, 本地文档预览失败, err: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _unpublish() async {
    final existing = _existing;
    if (existing == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final baseUrl = DocsClient.normalizeUrl(_serverUrl.text);
      final client = DocsClient(baseUrl);
      final token = await _tokenFor(client, baseUrl);
      await client.deleteDoc(token: token, docId: existing.docId);
      await state.db.removePublish(widget.collection.id);
      await state.db.setSetting(
          DocsAutoSync.settingsKey(widget.collection.id), '');
      if (!mounted) {
        return;
      }
      setState(() {
        _existing = null;
        _publishedUrl = null;
        _busy = false;
      });
      state.showToast('文档已下线');
    } catch (e) {
      developer.log('fail, 取消发布失败, err: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return AlertDialog(
      backgroundColor: tokens.surface,
      title: Text('发布接口文档',
          style: TextStyle(fontSize: 15, color: tokens.ink)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field('服务端地址', _serverUrl, hint: 'http://localhost:8090'),
              _field('文档名称', _docName),
              _field('访问密码（留空公开）', _docPassword,
                  obscure: !_passwordVisible,
                  suffix: Semantics(
                    label: _passwordVisible ? '隐藏密码' : '显示密码',
                    child: PbIconButton(
                      icon: _passwordVisible
                          ? Icons.visibility_off
                          : Icons.visibility,
                      size: 15,
                      onPressed: () => setState(
                          () => _passwordVisible = !_passwordVisible),
                    ),
                  )),
              _refreshField(),
              if (_needLogin) ...[
                const SectionLabel('服务端账号'),
                _field('用户名', _username),
                _field('密码', _accountPassword, obscure: true),
              ],
              if (_publishedUrl != null) ...[
                const SizedBox(height: spaceSm),
                Row(
                  children: [
                    Expanded(
                      child: PublishedUrlLink(
                        url: _publishedUrl!,
                        style: TextStyle(
                            fontSize: textSmall,
                            color: tokens.accentText,
                            fontFamily: 'JetBrainsMono'),
                      ),
                    ),
                    PbIconButton(
                      icon: Icons.copy,
                      size: 15,
                      tooltip: '复制链接',
                      onPressed: () {
                        Clipboard.setData(
                            ClipboardData(text: _publishedUrl!));
                        state.showToast('链接已复制');
                      },
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: spaceXs),
                  child: Text(
                    '集合内容变化后会自动同步更新该文档；已打开的文档页按所选间隔自动刷新',
                    style:
                        TextStyle(fontSize: 11, color: tokens.inkFaint),
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: spaceSm),
                  child: Text(_error!,
                      style:
                          TextStyle(fontSize: 12, color: tokens.danger)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _preview,
          child: Text('预览文档',
              style: TextStyle(fontSize: 12.5, color: tokens.accentText)),
        ),
        if (_existing != null)
          TextButton(
            onPressed: _busy ? null : _unpublish,
            child: Text('取消发布',
                style: TextStyle(fontSize: 12.5, color: tokens.danger)),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text('关闭',
              style: TextStyle(fontSize: 12.5, color: tokens.inkMuted)),
        ),
        FilledButton(
          onPressed: _busy ? null : _publish,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: Colors.white,
          ),
          child: Text(_existing == null ? '发布' : '重新发布',
              style: const TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }

  Widget _refreshField() {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: spaceSm),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: '文档页自动刷新',
          labelStyle: TextStyle(fontSize: 12, color: tokens.inkMuted),
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusSm),
            borderSide: BorderSide(color: tokens.hairline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusSm),
            borderSide: BorderSide(color: tokens.hairline),
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            value: _refreshHours,
            isDense: true,
            isExpanded: true,
            focusColor: Colors.transparent,
            style: TextStyle(fontSize: 12.5, color: tokens.ink),
            items: [
              for (final choice in docRefreshChoices)
                DropdownMenuItem(
                  value: choice.hours,
                  child: Text(choice.label,
                      style: TextStyle(fontSize: 12.5, color: tokens.ink)),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() => _refreshHours = value);
                    final existing = _existing;
                    if (existing != null) {
                      state.db.upsertPublish(
                        collectionId: widget.collection.id,
                        docId: existing.docId,
                        password: existing.password,
                        refreshHours: value,
                      );
                    }
                  },
          ),
        ),
      ),
    );
  }

  Widget _field(String label, TextEditingController controller,
      {String hint = '', bool obscure = false, Widget? suffix}) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: spaceSm),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        style: TextStyle(fontSize: 12.5, color: tokens.ink),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: TextStyle(fontSize: 12, color: tokens.inkMuted),
          isDense: true,
          suffixIcon: suffix,
          suffixIconConstraints: suffix == null
              ? null
              : const BoxConstraints(minWidth: 32, minHeight: 32),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusSm),
            borderSide: BorderSide(color: tokens.hairline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusSm),
            borderSide: BorderSide(color: tokens.hairline),
          ),
        ),
      ),
    );
  }
}

class PublishedUrlLink extends StatefulWidget {
  const PublishedUrlLink({
    super.key,
    required this.url,
    required this.style,
    this.launcher,
  });

  final String url;
  final TextStyle style;
  final Future<void> Function(String url)? launcher;

  @override
  State<PublishedUrlLink> createState() => _PublishedUrlLinkState();
}

class _PublishedUrlLinkState extends State<PublishedUrlLink> {
  bool _openModifier = false;
  int _pointerButtons = 0;

  @override
  void initState() {
    super.initState();
    _openModifier = _linkOpenModifier();
    HardwareKeyboard.instance.addHandler(_syncModifier);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_syncModifier);
    super.dispose();
  }

  bool _linkOpenModifier() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
        return HardwareKeyboard.instance.isMetaPressed;
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        return HardwareKeyboard.instance.isControlPressed;
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.fuchsia:
        return false;
    }
  }

  bool _syncModifier(KeyEvent event) {
    final held = _linkOpenModifier();
    if (held != _openModifier) {
      setState(() => _openModifier = held);
    }
    return false;
  }

  void _onPointerUp(PointerUpEvent event) {
    final buttons = _pointerButtons;
    _pointerButtons = 0;
    if (buttons != kPrimaryButton) {
      return;
    }
    if (event.kind != PointerDeviceKind.mouse || !_linkOpenModifier()) {
      developer.log(
          'skip, 发布地址保持纯文本, 打开需桌面 Cmd/Ctrl+左键, kind: ${event.kind}, modifier: ${_linkOpenModifier()}');
      return;
    }
    _open();
  }

  Future<void> _open() async {
    developer.log('hit, Cmd/Ctrl+左键打开发布地址, url: ${widget.url}');
    try {
      final launcher = widget.launcher;
      if (launcher != null) {
        await launcher(widget.url);
        developer.log('done, 发布地址已打开, url: ${widget.url}');
      } else {
        await DocsPreview.openFile(widget.url);
      }
    } catch (e) {
      developer.log('fail, 发布地址打开浏览器失败, url: ${widget.url}, err: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: _openModifier ? SystemMouseCursors.click : MouseCursor.defer,
      child: Listener(
        onPointerDown: (event) => _pointerButtons = event.buttons,
        onPointerUp: _onPointerUp,
        child: DefaultSelectionStyle.merge(
          mouseCursor:
              _openModifier ? SystemMouseCursors.click : SystemMouseCursors.text,
          child: SelectionArea(
            child: Text(widget.url, style: widget.style),
          ),
        ),
      ),
    );
  }
}