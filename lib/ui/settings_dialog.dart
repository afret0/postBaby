import 'dart:developer' as developer;

import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../data/bg_theme.dart';
import '../state/app_state.dart';
import '../state/bg_state.dart';
import '../sync/server_store.dart';
import '../sync/sync_engine.dart';
import '../update/app_version.dart';
import '../update/update_flow.dart';
import 'shell_background.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showSettings(BuildContext context, AppState state,
    {BgState? bg, RouteSettings? routeSettings}) {
  return showDialog<void>(
    context: context,
    routeSettings: routeSettings,
    builder: (context) => _SettingsDialog(state: state, bg: bg),
  );
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.state, this.bg});

  final AppState state;
  final BgState? bg;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  Map<String, String>? _settings;
  String _appVersion = '';
  bool _saving = false;
  final Map<String, TextEditingController> _controllers = {};

  AppState get state => widget.state;
  AppDb get db => state.db;
  SyncEngine get sync => state.sync;
  BgState? get bg => widget.bg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = await db.settingsMap();
    for (final key in [
      AppDb.syncServerUrlKey,
      AppDb.docsServerUrlKey,
    ]) {
      final raw = settings[key] ?? '';
      final bare = ServerStore.displayAddress(raw);
      if (bare.isNotEmpty && bare != raw) {
        await db.setSetting(key, bare);
        settings[key] = bare;
        developer.log('done, 服务端地址去掉可推断的 scheme 只留主机, key: $key, bare: $bare');
      }
    }
    if (!mounted) {
      return;
    }
    setState(() => _settings = settings);
    final version = await loadAppVersion();
    if (mounted && version.isNotEmpty) {
      setState(() => _appVersion = version);
    }
  }

  TextEditingController _controller(String key, String fallback) {
    return _controllers.putIfAbsent(
        key,
        () => TextEditingController(
            text: _settings?[key]?.isNotEmpty == true
                ? _settings![key]!
                : fallback));
  }

  Future<void> _save(String key, String value) async {
    setState(() => _saving = true);
    await db.setSetting(key, value);
    _settings = await db.settingsMap();
    if (key.startsWith('sync')) {
      await sync.reloadConfig();
    }
    if (key == AppDb.manageApiEnabledKey ||
        key == AppDb.manageApiPortKey) {
      await state.manageApi.reload();
    }
    if (key == AppDb.historyRetentionDaysKey ||
        key == AppDb.historyMaxMbKey) {
      await db.purgeHistory();
    }
    if (mounted) {
      setState(() => _saving = false);
    }
    developer.log('done, 设置已保存, key: $key');
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final settings = _settings;
    return Dialog(
      backgroundColor: tokens.surface,
      insetPadding: const EdgeInsets.all(spaceXl),
      child: SizedBox(
        width: 640,
        height: 620,
        child: settings == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        spaceMd, spaceSm, spaceSm, spaceSm),
                    child: Row(
                      children: [
                        Text('设置',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: tokens.ink)),
                        const Spacer(),
                        if (_saving)
                          Padding(
                            padding:
                                const EdgeInsets.only(right: spaceSm),
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: tokens.accent),
                            ),
                          ),
                        PbIconButton(
                          icon: Icons.close,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  const HairlineDivider(),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: spaceLg),
                      children: [
                        const SectionLabel('外观'),
                        _themeRow(tokens),
                        if (bg != null) ...[
                          _bgPickerRow(tokens,
                              label: '背景主题',
                              value: bg!.theme?.name ?? '不使用',
                              onTap: _pickBgTheme),
                          _bgPickerRow(tokens,
                              label: '背景范围',
                              value: _bgScopeLabel(),
                              onTap: _pickBgScope),
                          _bgPickerRow(tokens,
                              label: '图案形状',
                              value: _bgShapesLabel(),
                              onTap: _pickBgShapes),
                        ],
                        const SectionLabel('请求'),
                        _switchRow(
                          label: '自动保存',
                          value: state.autoSave,
                          onChanged: (value) {
                            state.setAutoSave(value);
                            setState(() {});
                          },
                        ),
                        _fieldRow(
                          label: '超时（秒）',
                          controller: _controller(
                              AppDb.requestTimeoutSecKey,
                              '${AppDb.defaultRequestTimeoutSec}'),
                          onSubmitted: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed == null ||
                                parsed < 1 ||
                                parsed > 300) {
                              state.showToast('超时需要是 1-300 的整数');
                              return;
                            }
                            _save(AppDb.requestTimeoutSecKey, '$parsed');
                          },
                        ),
                        _switchRow(
                          label: '跟随重定向',
                          value: settings[AppDb.followRedirectsKey] !=
                              'false',
                          onChanged: (value) => _save(
                              AppDb.followRedirectsKey,
                              value ? 'true' : 'false'),
                        ),
                        const SectionLabel('同步'),
                        _switchRow(
                          label: '自动同步',
                          value:
                              settings[AppDb.syncAutoKey] != 'false',
                          onChanged: (value) => _save(
                              AppDb.syncAutoKey,
                              value ? 'true' : 'false'),
                        ),
                        _protocolRow(tokens, settings),
                        if (settings[AppDb.syncProtocolKey] ==
                            AppDb.syncProtocolWebdav) ...[
                          _fieldRow(
                            label: 'WebDAV 地址',
                            controller: _controller(
                                AppDb.syncWebdavUrlKey, ''),
                            hint: 'https://dav.example.com',
                            onSubmitted: (value) =>
                                _save(AppDb.syncWebdavUrlKey, value.trim()),
                          ),
                          _fieldRow(
                            label: '用户名',
                            controller: _controller(
                                AppDb.syncWebdavUserKey, ''),
                            onSubmitted: (value) =>
                                _save(AppDb.syncWebdavUserKey, value.trim()),
                          ),
                          _fieldRow(
                            label: '密码',
                            controller: _controller(
                                AppDb.syncWebdavPassKey, ''),
                            obscure: true,
                            onSubmitted: (value) =>
                                _save(AppDb.syncWebdavPassKey, value),
                          ),
                          _fieldRow(
                            label: '远端目录',
                            controller: _controller(
                                AppDb.syncWebdavPathKey, '/postbaby'),
                            onSubmitted: (value) => _save(
                                AppDb.syncWebdavPathKey, value.trim()),
                          ),
                        ],
                        if (settings[AppDb.syncProtocolKey] ==
                            AppDb.syncProtocolOss) ...[
                          _fieldRow(
                            label: 'Endpoint',
                            controller: _controller(
                                AppDb.syncOssEndpointKey, ''),
                            hint: 'oss-cn-hangzhou.aliyuncs.com',
                            onSubmitted: (value) => _save(
                                AppDb.syncOssEndpointKey, value.trim()),
                          ),
                          _fieldRow(
                            label: 'Bucket',
                            controller: _controller(
                                AppDb.syncOssBucketKey, ''),
                            onSubmitted: (value) => _save(
                                AppDb.syncOssBucketKey, value.trim()),
                          ),
                          _fieldRow(
                            label: 'AccessKey ID',
                            controller: _controller(
                                AppDb.syncOssAkKey, ''),
                            onSubmitted: (value) =>
                                _save(AppDb.syncOssAkKey, value.trim()),
                          ),
                          _fieldRow(
                            label: 'AccessKey Secret',
                            controller: _controller(
                                AppDb.syncOssSkKey, ''),
                            obscure: true,
                            onSubmitted: (value) =>
                                _save(AppDb.syncOssSkKey, value),
                          ),
                          _fieldRow(
                            label: '前缀',
                            controller: _controller(
                                AppDb.syncOssPrefixKey, 'postbaby'),
                            onSubmitted: (value) => _save(
                                AppDb.syncOssPrefixKey, value.trim()),
                          ),
                        ],
                        if (settings[AppDb.syncProtocolKey] ==
                            AppDb.syncProtocolServer) ...[
                          _fieldRow(
                            label: '服务端地址',
                            controller: _controller(
                                AppDb.syncServerUrlKey, ''),
                            hint: 'ip:port 或域名，连接时自动补 http(s)://',
                            onSubmitted: (value) => _save(
                                AppDb.syncServerUrlKey, value.trim()),
                          ),
                          _serverLoginRow(tokens, settings),
                        ],
                        _fieldRow(
                          label: '设备名称',
                          controller: _controller(
                              AppDb.syncDeviceNameKey, ''),
                          hint: '留空使用主机名',
                          onSubmitted: (value) =>
                              _save(AppDb.syncDeviceNameKey, value.trim()),
                        ),
                        _fieldRow(
                          label: '定时轮询（分钟, 0=关闭）',
                          controller: _controller(
                              AppDb.syncPollMinutesKey, '0'),
                          onSubmitted: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed == null ||
                                parsed < 0 ||
                                parsed > AppDb.syncPollMinutesMax) {
                              state.showToast('轮询需要是 0-1440 的整数');
                              return;
                            }
                            _save(AppDb.syncPollMinutesKey, '$parsed');
                          },
                        ),
                        _syncActionsRow(tokens),
                        const SectionLabel('本地接口'),
                        _switchRow(
                          label: 'manage API（供插件写入）',
                          value: settings[AppDb.manageApiEnabledKey] !=
                              'false',
                          onChanged: (value) => _save(
                              AppDb.manageApiEnabledKey,
                              value ? 'true' : 'false'),
                        ),
                        _fieldRow(
                          label: '监听端口（仅 127.0.0.1）',
                          controller: _controller(AppDb.manageApiPortKey,
                              '${AppDb.defaultManageApiPort}'),
                          onSubmitted: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed == null ||
                                parsed < AppDb.manageApiPortMin ||
                                parsed > AppDb.manageApiPortMax) {
                              state.showToast(
                                  '端口需要是 ${AppDb.manageApiPortMin}-${AppDb.manageApiPortMax} 的整数');
                              return;
                            }
                            _save(AppDb.manageApiPortKey, '$parsed');
                          },
                        ),
                        const SectionLabel('文档服务'),
                        _fieldRow(
                          label: '服务端地址',
                          controller: _controller(
                              AppDb.docsServerUrlKey, ''),
                          hint: 'ip:port 或域名，连接时自动补 http(s)://',
                          onSubmitted: (value) => _save(
                              AppDb.docsServerUrlKey, value.trim()),
                        ),
                        const SectionLabel('历史版本'),
                        _fieldRow(
                          label: '保留天数',
                          controller: _controller(
                              AppDb.historyRetentionDaysKey,
                              '${AppDb.defaultHistoryRetentionDays}'),
                          onSubmitted: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed == null ||
                                parsed < 1 ||
                                parsed > AppDb.historyRetentionDaysMax) {
                              state.showToast(
                                  '保留天数需要是 1-${AppDb.historyRetentionDaysMax} 的整数');
                              return;
                            }
                            _save(AppDb.historyRetentionDaysKey, '$parsed');
                          },
                        ),
                        _fieldRow(
                          label: '体积上限（MB）',
                          controller: _controller(AppDb.historyMaxMbKey,
                              '${AppDb.defaultHistoryMaxMb}'),
                          onSubmitted: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed == null ||
                                parsed < 1 ||
                                parsed > AppDb.historyMaxMbMax) {
                              state.showToast(
                                  '体积上限需要是 1-${AppDb.historyMaxMbMax} 的整数');
                              return;
                            }
                            _save(AppDb.historyMaxMbKey, '$parsed');
                          },
                        ),
                        const SectionLabel('关于'),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: spaceMd, vertical: spaceSm),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 180,
                                child: Text('版本',
                                    style: TextStyle(
                                        fontSize: 13, color: tokens.ink)),
                              ),
                              Text(_appVersion,
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      fontFamily: monoFamily,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.accentText)),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: spaceMd, vertical: spaceSm),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 180,
                                child: Text('检查更新',
                                    style: TextStyle(
                                        fontSize: 13, color: tokens.ink)),
                              ),
                              Text('从 GitHub Release 获取新版本',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      color: tokens.inkMuted)),
                              const SizedBox(width: spaceMd),
                              OutlinedButton(
                                onPressed: () =>
                                    checkUpdateManually(context, state),
                                child: const Text('检查…',
                                    style: TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _themeRow(PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text('主题',
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                  value: ThemeMode.system, label: Text('跟随系统')),
              ButtonSegment(
                  value: ThemeMode.light, label: Text('浅色')),
              ButtonSegment(
                  value: ThemeMode.dark, label: Text('深色')),
            ],
            selected: {state.themeMode},
            showSelectedIcon: false,
            style: ButtonStyle(
              textStyle: WidgetStatePropertyAll(
                  TextStyle(fontSize: 12.5, color: tokens.ink)),
            ),
            onSelectionChanged: (selection) {
              state.setThemeMode(selection.first);
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  String _bgScopeLabel() {
    switch (bg!.scope) {
      case BgState.bgScopeFull:
        return '全部区域';
      case BgState.bgScopeEmpty:
        return '仅空态';
      default:
        return '集合栏';
    }
  }

  String _bgShapesLabel() {
    if (bg!.shapes.isEmpty) {
      return '不使用';
    }
    if (bg!.shapes.length == shellBgShapeKinds.length) {
      return '全部';
    }
    return '${bg!.shapes.length} 种';
  }

  Widget _bgPickerRow(PbTokens tokens,
      {required String label,
      required String value,
      required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          Text(value,
              style:
                  TextStyle(fontSize: 12.5, color: tokens.inkMuted)),
          const SizedBox(width: spaceMd),
          OutlinedButton(
            onPressed: onTap,
            child:
                const Text('选择…', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  Future<void> _pickBgTheme() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) {
        final tokens = pbOf(context);
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: tokens.surface,
            title:
                const Text('背景主题', style: TextStyle(fontSize: 16)),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _bgThemeOption(tokens, shellBgNone, '不使用', null),
                    for (final theme in shellBgThemes)
                      _bgThemeOption(tokens, theme.id, theme.name, theme),
                    _bgThemeOption(
                        tokens, shellBgRandom, '随机生成', bg!.randomTheme,
                        hint: '点击换新，每次启动自动重随', onTap: () async {
                      await bg!.randomize();
                      setDialogState(() {});
                      if (mounted) {
                        setState(() {});
                      }
                    }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) {
      await bg!.setTheme(picked);
      if (mounted) {
        setState(() {});
      }
    }
  }

  Widget _bgThemeOption(
      PbTokens tokens, String id, String name, ShellBgTheme? theme,
      {String? hint, VoidCallback? onTap}) {
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      borderRadius: BorderRadius.circular(radiusSm),
      onTap: onTap ?? () => Navigator.pop(context, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: spaceSm, vertical: spaceSm),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 40,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: tokens.paper,
                borderRadius: BorderRadius.circular(radiusSm),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radiusSm),
                border: Border.all(color: tokens.hairline),
              ),
              child: theme == null
                  ? (id == shellBgRandom
                      ? Icon(Icons.casino_outlined,
                          size: 18, color: tokens.inkMuted)
                      : null)
                  : ShellBackground(theme: theme),
            ),
            const SizedBox(width: spaceMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style:
                          TextStyle(fontSize: textBody, color: tokens.ink)),
                  if (hint != null)
                    Text(hint,
                        style: TextStyle(
                            fontSize: textSmall, color: tokens.inkMuted)),
                ],
              ),
            ),
            if (bg!.themeId == id)
              Icon(Icons.check, size: 18, color: tokens.accentText),
          ],
        ),
      ),
    );
  }

  Future<void> _pickBgScope() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) {
        final tokens = pbOf(context);
        return AlertDialog(
          backgroundColor: tokens.surface,
          title:
              const Text('背景范围', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in const [
                  (BgState.bgScopePane, '集合栏',
                      '集合栏间隙透出，编辑器与响应卡片保持实色'),
                  (BgState.bgScopeFull, '全部区域',
                      '含卡片在内全部透出，图案极淡不影响阅读'),
                  (BgState.bgScopeEmpty, '仅空态',
                      '仅未打开请求时的卡片区透出，其余全部实色'),
                ])
                  InkWell(
                    mouseCursor: WidgetStateMouseCursor.clickable,
                    borderRadius: BorderRadius.circular(radiusSm),
                    onTap: () => Navigator.pop(context, option.$1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: spaceSm, vertical: spaceSm),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(option.$2,
                                    style: TextStyle(
                                        fontSize: textBody,
                                        color: tokens.ink)),
                                Text(option.$3,
                                    style: TextStyle(
                                        fontSize: textSmall,
                                        color: tokens.inkMuted)),
                              ],
                            ),
                          ),
                          if (bg!.scope == option.$1)
                            Icon(Icons.check,
                                size: 18, color: tokens.accentText),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      await bg!.setScope(picked);
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _pickBgShapes() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final tokens = pbOf(dialogContext);
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: tokens.surface,
            title: const Text('图案形状',
                style: TextStyle(fontSize: 16)),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '勾选背景里出现的形状；全不选为素纸底。',
                      style: TextStyle(
                          fontSize: textSmall,
                          color: tokens.inkMuted),
                    ),
                    for (final kind in shellBgShapeKinds)
                      CheckboxListTile(
                        value: bg!.shapes.contains(kind.id),
                        title: Text(kind.name,
                            style: TextStyle(
                                fontSize: textBody,
                                color: tokens.ink)),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity:
                            ListTileControlAffinity.leading,
                        activeColor: tokens.accent,
                        mouseCursor: WidgetStateMouseCursor.clickable,
                        onChanged: (checked) async {
                          final next = bg!.shapes.toSet();
                          if (checked == true) {
                            next.add(kind.id);
                          } else {
                            next.remove(kind.id);
                          }
                          await bg!.setShapes(next);
                          if (context.mounted) {
                            setDialogState(() {});
                          }
                          if (mounted) {
                            setState(() {});
                          }
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _protocolRow(PbTokens tokens, Map<String, String> settings) {
    final current =
        settings[AppDb.syncProtocolKey] ?? AppDb.syncProtocolOff;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text('同步方式',
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          Expanded(
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                    value: AppDb.syncProtocolOff, label: Text('关闭')),
                ButtonSegment(
                    value: AppDb.syncProtocolWebdav,
                    label: Text('WebDAV')),
                ButtonSegment(
                    value: AppDb.syncProtocolOss, label: Text('OSS')),
                ButtonSegment(
                    value: AppDb.syncProtocolServer, label: Text('服务端')),
              ],
              selected: {
                [
                  AppDb.syncProtocolOff,
                  AppDb.syncProtocolWebdav,
                  AppDb.syncProtocolOss,
                  AppDb.syncProtocolServer,
                ].contains(current)
                    ? current
                    : AppDb.syncProtocolOff
              },
              showSelectedIcon: false,
              style: ButtonStyle(
                textStyle: WidgetStatePropertyAll(
                    TextStyle(fontSize: 12.5, color: tokens.ink)),
              ),
              onSelectionChanged: (selection) =>
                  _save(AppDb.syncProtocolKey, selection.first),
            ),
          ),
        ],
      ),
    );
  }

  Widget _syncActionsRow(PbTokens tokens) {
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) => _syncActionsContent(tokens),
    );
  }

  Widget _syncActionsContent(PbTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: sync.syncing
                    ? null
                    : () async {
                        final sw = Stopwatch()..start();
                        final outcome =
                            await sync.requestSync('manual');
                        sw.stop();
                        if (!mounted) {
                          return;
                        }
                        await _showSyncResult(
                            outcome, sw.elapsedMilliseconds);
                      },
                icon: const Icon(Icons.sync, size: 16),
                label: Text(sync.syncing ? '同步中…' : '立即同步',
                    style: const TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(width: spaceSm),
              OutlinedButton.icon(
                onPressed: sync.syncing
                    ? null
                    : () async {
                        final ok = await confirmDanger(context,
                            title: '以远端为准重建',
                            message:
                                '将丢弃本地全部工作空间数据，用远端内容完整重建。未同步的本地改动会丢失。',
                            confirmLabel: '重建');
                        if (ok) {
                          final outcome =
                              await sync.rebuildFromRemote();
                          await state.refreshAfterSync();
                          if (mounted) {
                            state.showToast(outcome.error == null
                                ? '已按远端重建'
                                : '重建失败: ${outcome.error}');
                          }
                        }
                      },
                icon: const Icon(Icons.cloud_download_outlined,
                    size: 16),
                label: const Text('以远端为准重建',
                    style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
          if (sync.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: spaceSm),
              child: Text(
                '上次同步失败: ${sync.lastError}',
                style:
                    TextStyle(fontSize: 12, color: tokens.danger),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showSyncResult(SyncOutcome outcome, int elapsedMs) {
    final tokens = pbOf(context);
    final title = outcome.ok
        ? '同步完成'
        : outcome.error != null
            ? '同步失败'
            : '未同步';
    Widget row(String label, String value, {Color? valueColor}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: spaceSm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 92,
                child: Text(label,
                    style: TextStyle(
                        fontSize: 13, color: tokens.inkMuted)),
              ),
              Expanded(
                child: Text(value,
                    style: TextStyle(
                        fontSize: 13,
                        color: valueColor ?? tokens.ink)),
              ),
            ],
          ),
        );
    final finishedAt = sync.lastSyncAt;
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: tokens.surface,
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (outcome.ok) ...[
                row('上传请求文件', '${outcome.uploaded}'),
                row('下载更新', '${outcome.downloaded}'),
                row('冲突待裁决', '${outcome.conflicts}',
                    valueColor:
                        outcome.conflicts > 0 ? tokens.danger : null),
                row('耗时', _formatElapsed(elapsedMs)),
                if (finishedAt != null)
                  row('完成时间', _formatSyncTime(finishedAt)),
              ] else if (outcome.error != null) ...[
                SelectableText(outcome.error!,
                    style:
                        TextStyle(fontSize: 13, color: tokens.danger)),
                const SizedBox(height: spaceSm),
                row('耗时', _formatElapsed(elapsedMs)),
              ] else
                Text('未配置同步远端，先选择同步方式并填写地址。',
                    style: TextStyle(
                        fontSize: 13, color: tokens.inkMuted)),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  static String _formatElapsed(int ms) =>
      ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';

  static String _formatSyncTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  Widget _serverLoginRow(PbTokens tokens, Map<String, String> settings) {
    final loggedIn =
        (settings[AppDb.syncServerTokenKey] ?? '').isNotEmpty;
    final user = settings[AppDb.syncServerUserKey] ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceXs),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text('账号',
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          Expanded(
            child: Text(
              loggedIn ? '已登录: $user' : '未登录',
              style: TextStyle(
                fontSize: 12.5,
                color: loggedIn ? tokens.inkMuted : tokens.inkFaint,
              ),
            ),
          ),
          OutlinedButton(
            onPressed: () => _serverLogin(tokens),
            child: Text(loggedIn ? '切换账号' : '登录',
                style: const TextStyle(fontSize: 12.5)),
          ),
          if (loggedIn) ...[
            const SizedBox(width: spaceSm),
            OutlinedButton(
              onPressed: () async {
                await _save(AppDb.syncServerTokenKey, '');
                await _save(AppDb.syncServerUserKey, '');
              },
              child: const Text('退出',
                  style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _serverLogin(PbTokens tokens) async {
    final url =
        _controller(AppDb.syncServerUrlKey, '').text.trim();
    if (url.isEmpty) {
      state.showToast('先填写服务端地址');
      return;
    }
    await _save(AppDb.syncServerUrlKey, url);
    if (!mounted) {
      return;
    }
    final userController = TextEditingController(
        text: _settings?[AppDb.syncServerUserKey] ?? '');
    final passController = TextEditingController();
    final credentials = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: tokens.surface,
        title: const Text('登录服务端', style: TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: userController,
                autofocus: true,
                decoration: const InputDecoration(
                    isDense: true, labelText: '用户名'),
              ),
              const SizedBox(height: spaceSm),
              TextField(
                controller: passController,
                obscureText: true,
                decoration: const InputDecoration(
                    isDense: true, labelText: '密码'),
                onSubmitted: (_) => Navigator.of(context).pop({
                  'username': userController.text.trim(),
                  'password': passController.text,
                }),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('取消', style: TextStyle(color: tokens.inkMuted)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop({
              'username': userController.text.trim(),
              'password': passController.text,
            }),
            child: const Text('登录'),
          ),
        ],
      ),
    );
    if (credentials == null) {
      return;
    }
    if (credentials['username']!.isEmpty ||
        credentials['password']!.isEmpty) {
      state.showToast('用户名和密码不能为空');
      return;
    }
    try {
      final token = await ServerAuthClient(url)
          .login(credentials['username']!, credentials['password']!);
      await _save(AppDb.syncServerUserKey, credentials['username']!);
      await _save(AppDb.syncServerTokenKey, token);
      _controllers[AppDb.syncServerUserKey]?.text =
          credentials['username']!;
      state.showToast('登录成功');
    } catch (err) {
      state.showToast('登录失败: $err');
    }
  }

  Widget _fieldRow({
    required String label,
    required TextEditingController controller,
    required ValueChanged<String> onSubmitted,
    String hint = '',
    bool obscure = false,
  }) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceXs),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          Expanded(
            child: Focus(
              onFocusChange: (hasFocus) {
                if (!hasFocus) {
                  onSubmitted(controller.text);
                }
              },
              child: TextField(
                controller: controller,
                obscureText: obscure,
                onSubmitted: onSubmitted,
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
                style: TextStyle(fontSize: 12.5, color: tokens.ink),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hint,
                  hintStyle:
                      TextStyle(color: tokens.inkFaint, fontSize: 12.5),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: spaceSm, vertical: spaceSm),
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
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchRow({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceMd, vertical: spaceXs),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: tokens.ink)),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}