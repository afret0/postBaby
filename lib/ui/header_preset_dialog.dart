import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showHeaderPresetDialog(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _HeaderPresetDialog(state: state),
  );
}

class _HeaderPresetDialog extends StatefulWidget {
  const _HeaderPresetDialog({required this.state});

  final AppState state;

  @override
  State<_HeaderPresetDialog> createState() => _HeaderPresetDialogState();
}

class _HeaderPresetDialogState extends State<_HeaderPresetDialog> {
  late final List<_PresetRow> _rows;

  @override
  void initState() {
    super.initState();
    _rows = [
      for (final preset in widget.state.headerPresets) _PresetRow.of(preset),
    ];
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final presets = [
      for (final row in _rows)
        if (row.key.text.trim().isNotEmpty)
          HeaderPreset(
            name: row.name.text.trim(),
            key: row.key.text.trim(),
            value: row.value.text,
          ),
    ];
    await widget.state.saveHeaderPresets(presets);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return AlertDialog(
      backgroundColor: tokens.surface,
      title: Text('Header 预设',
          style: TextStyle(fontSize: textName, color: tokens.ink)),
      content: SizedBox(
        width: 640,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _rows.isEmpty
                  ? Center(
                      child: Text('暂无预设，点下方「新增预设」创建',
                          style: TextStyle(
                              fontSize: textBody, color: tokens.inkFaint)),
                    )
                  : ListView(
                      children: [
                        for (var i = 0; i < _rows.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: spaceSm),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: _field(
                                      _rows[i].name, '展示名（可空）', tokens,
                                      mono: false),
                                ),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  flex: 2,
                                  child: PbVarHover(
                                    controller: _rows[i].key,
                                    varsOf: widget.state.effectiveVars,
                                    child: _field(_rows[i].key, 'Key', tokens),
                                  ),
                                ),
                                const SizedBox(width: spaceSm),
                                Expanded(
                                  flex: 3,
                                  child: PbVarHover(
                                    controller: _rows[i].value,
                                    varsOf: widget.state.effectiveVars,
                                    child: _field(
                                        _rows[i].value, 'Value（可空）', tokens),
                                  ),
                                ),
                                PbIconButton(
                                  icon: Icons.close,
                                  size: 14,
                                  onPressed: () {
                                    setState(() {
                                      _rows.removeAt(i).dispose();
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                mouseCursor: WidgetStateMouseCursor.clickable,
                avatar: const Icon(Icons.add, size: 14),
                label: const Text('新增预设',
                    style: TextStyle(fontSize: textCaption)),
                side: BorderSide(color: tokens.hairline),
                backgroundColor: tokens.surface,
                onPressed: () {
                  setState(() {
                    _rows.add(_PresetRow.of(HeaderPreset(key: '')));
                  });
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消',
              style: TextStyle(fontSize: textSmall, color: tokens.inkMuted)),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('保存', style: TextStyle(fontSize: textSmall)),
        ),
      ],
    );
  }

  Widget _field(
      TextEditingController controller, String hint, PbTokens tokens,
      {bool mono = true}) {
    return TextField(
      controller: controller,
      style: TextStyle(
        fontFamily: mono ? monoFamily : miSansFamily,
        fontFamilyFallback: mono ? cjkMonoFallback : cjkSansFallback,
        fontSize: textMono,
        color: tokens.ink,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(fontSize: textMono, color: tokens.inkFaint),
        contentPadding: const EdgeInsets.symmetric(
            horizontal: spaceSm, vertical: spaceSm + 1),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: tokens.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: tokens.hairline),
        ),
      ),
    );
  }
}

class _PresetRow {
  _PresetRow({required this.name, required this.key, required this.value});

  factory _PresetRow.of(HeaderPreset preset) => _PresetRow(
        name: TextEditingController(text: preset.name),
        key: PbVarEditingController(text: preset.key),
        value: PbVarEditingController(text: preset.value),
      );

  final TextEditingController name;
  final PbVarEditingController key;
  final PbVarEditingController value;

  void dispose() {
    name.dispose();
    key.dispose();
    value.dispose();
  }
}