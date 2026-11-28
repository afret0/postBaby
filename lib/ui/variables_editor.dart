import 'package:flutter/material.dart';

import '../data/app_db.dart';
import 'theme.dart';
import 'widgets.dart';

class KvEditor extends StatefulWidget {
  const KvEditor({
    super.key,
    required this.entries,
    required this.onChanged,
    this.keyHint = 'Key',
    this.valueHint = 'Value',
    this.showDescription = false,
    this.showSecret = false,
  });

  final List<KvEntry> entries;
  final ValueChanged<List<KvEntry>> onChanged;
  final String keyHint;
  final String valueHint;
  final bool showDescription;
  final bool showSecret;

  @override
  State<KvEditor> createState() => _KvEditorState();
}

class _KvEditorState extends State<KvEditor> {
  late List<_Row> _rows;

  @override
  void initState() {
    super.initState();
    _rows = [for (final entry in widget.entries) _Row.of(entry)];
    _ensureTrailingBlank();
  }

  @override
  void didUpdateWidget(covariant KvEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entries, widget.entries)) {
      final current = _snapshot();
      if (KvEntry.listToJson(current) !=
          KvEntry.listToJson(widget.entries)) {
        for (final row in _rows) {
          row.dispose();
        }
        _rows = [for (final entry in widget.entries) _Row.of(entry)];
        _ensureTrailingBlank();
      }
    }
  }

  void _ensureTrailingBlank() {
    if (_rows.isEmpty ||
        _rows.last.key.text.isNotEmpty ||
        _rows.last.value.text.isNotEmpty) {
      _rows.add(_Row.of(KvEntry(key: '')));
    }
  }

  List<KvEntry> _snapshot() => [
        for (final row in _rows)
          if (row.key.text.isNotEmpty || row.value.text.isNotEmpty)
            KvEntry(
              key: row.key.text,
              value: row.value.text,
              enabled: row.enabled,
              description: row.description.text,
              secret: row.secret,
            ),
      ];

  void _emit() {
    setState(_ensureTrailingBlank);
    widget.onChanged(_snapshot());
  }

  void _removeRow(int index) {
    setState(() {
      _rows.removeAt(index).dispose();
      _ensureTrailingBlank();
    });
    widget.onChanged(_snapshot());
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: spaceXs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 28,
                  child: Checkbox(
                    value: _rows[i].enabled,
                    visualDensity: VisualDensity.compact,
                    onChanged: (value) {
                      _rows[i].enabled = value ?? true;
                      _emit();
                    },
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: _cell(_rows[i].key, widget.keyHint),
                ),
                const SizedBox(width: spaceSm),
                Expanded(
                  flex: 6,
                  child: _cell(
                    _rows[i].value,
                    widget.valueHint,
                    obscure: widget.showSecret && _rows[i].secret,
                  ),
                ),
                if (widget.showDescription) ...[
                  const SizedBox(width: spaceSm),
                  Expanded(
                    flex: 4,
                    child: _cell(_rows[i].description, 'Description'),
                  ),
                ],
                if (widget.showSecret)
                  PbIconButton(
                    icon: _rows[i].secret
                        ? Icons.lock_outline
                        : Icons.lock_open_outlined,
                    size: 15,
                    tooltip: null,
                    onPressed: () {
                      setState(() {
                        _rows[i].secret = !_rows[i].secret;
                      });
                      widget.onChanged(_snapshot());
                    },
                  ),
                PbIconButton(
                  icon: Icons.close,
                  size: 14,
                  onPressed: i == _rows.length - 1 &&
                          _rows[i].key.text.isEmpty &&
                          _rows[i].value.text.isEmpty
                      ? null
                      : () => _removeRow(i),
                ),
              ],
            ),
          ),
        if (_rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(spaceMd),
            child: Text('暂无变量', style: TextStyle(color: tokens.inkFaint)),
          ),
      ],
    );
  }

  Widget _cell(TextEditingController controller, String hint,
      {bool obscure = false}) {
    final tokens = pbOf(context);
    return TextField(
      controller: controller,
      obscureText: obscure,
      onChanged: (_) => _emit(),
      style: TextStyle(
        fontFamily: monoFamily,
        fontFamilyFallback: cjkMonoFallback,
        fontSize: 12.5,
        color: tokens.ink,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: tokens.inkFaint, fontSize: 12.5),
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
    );
  }
}

class _Row {
  _Row({
    required this.key,
    required this.value,
    required this.description,
    required this.enabled,
    required this.secret,
  });

  factory _Row.of(KvEntry entry) => _Row(
        key: TextEditingController(text: entry.key),
        value: TextEditingController(text: entry.value),
        description: TextEditingController(text: entry.description),
        enabled: entry.enabled,
        secret: entry.secret,
      );

  final TextEditingController key;
  final TextEditingController value;
  final TextEditingController description;
  bool enabled;
  bool secret;

  void dispose() {
    key.dispose();
    value.dispose();
    description.dispose();
  }
}