import 'package:flutter/material.dart';

import '../data/app_db.dart';
import 'theme.dart';
import 'widgets.dart';

class KvEditor extends StatefulWidget {
  const KvEditor({
    super.key,
    required this.entries,
    required this.onChanged,
    this.varsOf,
    this.keyHint = 'Key',
    this.valueHint = 'Value',
    this.showDescription = false,
    this.showSecret = false,
    this.filterQuery = '',
  });

  final List<KvEntry> entries;
  final ValueChanged<List<KvEntry>> onChanged;
  final Map<String, String> Function()? varsOf;
  final String keyHint;
  final String valueHint;
  final bool showDescription;
  final bool showSecret;
  final String filterQuery;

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

  void _addFromQuery() {
    final key = widget.filterQuery.trim();
    if (key.isEmpty) {
      return;
    }
    setState(() {
      final blankTail = _rows.isNotEmpty &&
          _rows.last.key.text.isEmpty &&
          _rows.last.value.text.isEmpty;
      _rows.insert(blankTail ? _rows.length - 1 : _rows.length,
          _Row.of(KvEntry(key: key)));
      _ensureTrailingBlank();
    });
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

  bool _matches(_Row row) {
    final query = widget.filterQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return true;
    }
    return row.key.text.toLowerCase().contains(query) ||
        row.value.text.toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final filtering = widget.filterQuery.trim().isNotEmpty;
    final visible = [
      for (var i = 0; i < _rows.length; i++)
        if (_matches(_rows[i]) &&
            !(filtering &&
                i == _rows.length - 1 &&
                _rows[i].key.text.isEmpty &&
                _rows[i].value.text.isEmpty))
          i,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _colHeader(tokens),
        for (final i in visible)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: tokens.hairline)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 30,
                  child: Checkbox(
                    value: _rows[i].enabled,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                Expanded(
                  flex: 6,
                  child: _cell(
                    _rows[i].value,
                    widget.valueHint,
                    obscure: widget.showSecret && _rows[i].secret,
                  ),
                ),
                if (widget.showDescription)
                  Expanded(
                    flex: 4,
                    child: _cell(_rows[i].description, 'Description',
                        mono: false),
                  ),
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
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.all(spaceMd),
            child: filtering
                ? Row(
                    children: [
                      Text('无匹配变量',
                          style: TextStyle(color: tokens.inkFaint)),
                      const SizedBox(width: spaceSm),
                      Flexible(
                        child: TextButton.icon(
                          onPressed: _addFromQuery,
                          icon: const Icon(Icons.add, size: 16),
                          label: Text('添加「${widget.filterQuery.trim()}」',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: textSmall)),
                          style: const ButtonStyle(
                            minimumSize:
                                WidgetStatePropertyAll(Size(0, 32)),
                            padding: WidgetStatePropertyAll(
                                EdgeInsets.symmetric(horizontal: spaceSm)),
                          ),
                        ),
                      ),
                    ],
                  )
                : Text('暂无变量', style: TextStyle(color: tokens.inkFaint)),
          ),
      ],
    );
  }

  Widget _colHeader(PbTokens tokens) {
    final labelStyle = TextStyle(
      fontSize: textMicro,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.8,
      color: tokens.inkFaint,
    );
    return Padding(
      padding: const EdgeInsets.only(left: 30, bottom: spaceSm - 1),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(widget.keyHint.toUpperCase(), style: labelStyle),
          ),
          Expanded(
            flex: 6,
            child: Text(widget.valueHint.toUpperCase(), style: labelStyle),
          ),
          if (widget.showDescription)
            Expanded(
              flex: 4,
              child: Text('DESCRIPTION', style: labelStyle),
            ),
          if (widget.showSecret) const SizedBox(width: 32),
          const SizedBox(width: 32),
        ],
      ),
    );
  }

  Widget _cell(TextEditingController controller, String hint,
      {bool obscure = false, bool mono = true}) {
    final tokens = pbOf(context);
    final field = TextField(
      controller: controller,
      obscureText: obscure,
      onChanged: (_) => _emit(),
      style: TextStyle(
        fontFamily: mono ? monoFamily : miSansFamily,
        fontFamilyFallback: mono ? cjkMonoFallback : cjkSansFallback,
        fontSize: textMono,
        color: tokens.ink,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: tokens.inkFaint, fontSize: textMono),
        contentPadding: const EdgeInsets.symmetric(
            horizontal: spaceSm, vertical: spaceSm + 1),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
    final varsOf = widget.varsOf;
    if (controller is PbVarEditingController && varsOf != null && !obscure) {
      return PbVarHover(controller: controller, varsOf: varsOf, child: field);
    }
    return field;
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
        key: PbVarEditingController(text: entry.key),
        value: PbVarEditingController(text: entry.value),
        description: TextEditingController(text: entry.description),
        enabled: entry.enabled,
        secret: entry.secret,
      );

  final PbVarEditingController key;
  final PbVarEditingController value;
  final TextEditingController description;
  bool enabled;
  bool secret;

  void dispose() {
    key.dispose();
    value.dispose();
    description.dispose();
  }
}