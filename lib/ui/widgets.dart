import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../http/variable_resolver.dart';
import 'theme.dart';

class MethodBadge extends StatelessWidget {
  const MethodBadge(this.method, {super.key, this.compact = false});

  final String method;
  final bool compact;

  static String short(String method) {
    switch (method.toUpperCase()) {
      case 'DELETE':
        return 'DEL';
      case 'OPTIONS':
        return 'OPT';
      case 'PATCH':
        return 'PTCH';
      default:
        return method.toUpperCase();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final brightness = Theme.of(context).brightness;
    final color = MethodColors.of(method, brightness);
    return Text(
      compact ? short(method) : method.toUpperCase(),
      style: TextStyle(
        fontFamily: monoFamily,
        fontFamilyFallback: cjkMonoFallback,
        fontSize: compact ? textMicro : textMono,
        fontWeight: FontWeight.w700,
        color: readableOn(color, tokens.surface),
        letterSpacing: 0.2,
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status, required this.statusText});

  final int status;
  final String statusText;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final brightness = Theme.of(context).brightness;
    final base = status >= 500
        ? tokens.danger
        : MethodColors.of(
            status >= 400
                ? 'POST'
                : status >= 300
                    ? 'PUT'
                    : 'GET',
            brightness);
    final color = readableOn(base, tokens.surface);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceSm, vertical: spaceXs),
      decoration: BoxDecoration(
        color: base.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(radiusSm),
      ),
      child: Text(
        '$status${statusText.isEmpty ? '' : ' $statusText'}',
        style: TextStyle(
          fontFamily: monoFamily,
          fontFamilyFallback: cjkMonoFallback,
          fontSize: textSmall,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class MetaChip extends StatelessWidget {
  const MetaChip(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: spaceSm + 1, vertical: spaceXs),
      decoration: BoxDecoration(
        color: tokens.surfaceAlt,
        borderRadius: BorderRadius.circular(radiusSm),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: monoFamily,
          fontFamilyFallback: cjkMonoFallback,
          fontSize: textCaption,
          fontWeight: FontWeight.w600,
          color: tokens.inkMuted,
        ),
      ),
    );
  }
}

class PbVarEditingController extends TextEditingController {
  PbVarEditingController({super.text});

  static final _varPattern = RegExp(r'\{\{[^{}]*\}\}');

  static Iterable<RegExpMatch> varMatches(String text) =>
      _varPattern.allMatches(text);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing && value.composing.isValid) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }
    final tokens = pbOf(context);
    final content = text;
    if (!content.contains('{{')) {
      return TextSpan(text: content, style: style);
    }
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _varPattern.allMatches(content)) {
      if (match.start > start) {
        spans.add(TextSpan(text: content.substring(start, match.start)));
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: TextStyle(color: tokens.accentText),
      ));
      start = match.end;
    }
    if (start < content.length) {
      spans.add(TextSpan(text: content.substring(start)));
    }
    return TextSpan(style: style, children: spans);
  }
}

class PbVarHover extends StatefulWidget {
  const PbVarHover({
    super.key,
    required this.controller,
    required this.varsOf,
    required this.child,
  });

  final TextEditingController controller;
  final Map<String, String> Function() varsOf;
  final Widget child;

  @override
  State<PbVarHover> createState() => _PbVarHoverState();
}

class _PbVarHoverState extends State<PbVarHover> {
  static const _wait = Duration(milliseconds: 600);

  Timer? _timer;
  OverlayEntry? _entry;
  String? _pendingRaw;
  String? _shownRaw;
  Offset _anchor = Offset.zero;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_hide);
  }

  @override
  void didUpdateWidget(covariant PbVarHover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_hide);
      widget.controller.addListener(_hide);
      _hide();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_hide);
    _timer?.cancel();
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  void _hide() {
    _timer?.cancel();
    _timer = null;
    _pendingRaw = null;
    _shownRaw = null;
    _entry?.remove();
    _entry = null;
  }

  RenderEditable? _findEditable() {
    final root = context.findRenderObject();
    if (root == null) {
      return null;
    }
    RenderEditable? found;
    void visit(RenderObject node) {
      if (found != null) {
        return;
      }
      if (node is RenderEditable) {
        found = node;
        return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  static String _nameOf(String raw) => raw.substring(2, raw.length - 2).trim();

  void _onHover(PointerHoverEvent event) {
    final editable = _findEditable();
    if (editable == null) {
      _hide();
      return;
    }
    final text = widget.controller.text;
    final offset = editable.getPositionForPoint(event.position).offset;
    final local = editable.globalToLocal(event.position);
    RegExpMatch? hit;
    for (final match in PbVarEditingController.varMatches(text)) {
      if (offset < match.start || offset > match.end) {
        continue;
      }
      final left = editable
          .getLocalRectForCaret(TextPosition(offset: match.start))
          .left;
      final right = editable
          .getLocalRectForCaret(TextPosition(offset: match.end))
          .left;
      if (local.dx >= left && local.dx < right) {
        hit = match;
        break;
      }
    }
    if (hit == null || _nameOf(hit.group(0)!).isEmpty) {
      _hide();
      return;
    }
    final raw = hit.group(0)!;
    if (_shownRaw == raw || _pendingRaw == raw) {
      return;
    }
    _hide();
    _pendingRaw = raw;
    _anchor = event.position;
    _timer = Timer(_wait, () => _show(raw));
  }

  void _show(String raw) {
    if (!mounted || _pendingRaw != raw) {
      return;
    }
    _pendingRaw = null;
    _shownRaw = raw;
    final name = _nameOf(raw);
    final resolution = VarResolver(widget.varsOf()).resolve(raw);
    final message = resolution.unresolved.contains(name)
        ? '「$name」未定义'
        : resolution.text;
    final anchor = _anchor;
    _entry = OverlayEntry(
      builder: (context) => _VarHoverBubble(
        anchor: anchor,
        screen: MediaQuery.sizeOf(context),
        message: message,
      ),
    );
    Overlay.of(context).insert(_entry!);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: _onHover,
      onExit: (_) => _hide(),
      child: widget.child,
    );
  }
}

class _VarHoverBubble extends StatefulWidget {
  const _VarHoverBubble({
    required this.anchor,
    required this.screen,
    required this.message,
  });

  final Offset anchor;
  final Size screen;
  final String message;

  @override
  State<_VarHoverBubble> createState() => _VarHoverBubbleState();
}

class _VarHoverBubbleState extends State<_VarHoverBubble> {
  final GlobalKey _boxKey = GlobalKey();
  Offset? _position;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final box = _boxKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        return;
      }
      double place(double anchor, double extent, double screenExtent) {
        final maxPos = math.max(spaceSm, screenExtent - extent - spaceSm);
        return math.min(math.max(anchor, spaceSm), maxPos);
      }

      setState(() {
        _position = Offset(
          place(widget.anchor.dx + 12, box.size.width, widget.screen.width),
          place(widget.anchor.dy + 18, box.size.height, widget.screen.height),
        );
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final decoration = theme.tooltipTheme.decoration ??
        BoxDecoration(
          color: theme.colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(radiusSm),
        );
    final style = (theme.tooltipTheme.textStyle ?? const TextStyle()).copyWith(
      fontFamily: monoFamily,
      fontFamilyFallback: cjkMonoFallback,
    );
    final position =
        _position ?? Offset(widget.anchor.dx + 12, widget.anchor.dy + 18);
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: IgnorePointer(
        child: Container(
          key: _boxKey,
          constraints: const BoxConstraints(maxWidth: 480),
          padding: const EdgeInsets.symmetric(
              horizontal: spaceSm + 2, vertical: spaceSm - 2),
          decoration: decoration,
          child: Text(widget.message, style: style),
        ),
      ),
    );
  }
}

class PbIconButton extends StatelessWidget {
  const PbIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 18,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    final button = IconButton(
      onPressed: onPressed,
      iconSize: size,
      splashRadius: 16,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(spaceSm),
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      color: color ?? tokens.inkMuted,
      icon: Icon(icon),
    );
    if (tooltip == null) {
      return button;
    }
    return Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 600), child: button);
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, spaceXs),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: textMicro,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
          color: tokens.inkFaint,
        ),
      ),
    );
  }
}

class HairlineDivider extends StatelessWidget {
  const HairlineDivider({super.key, this.vertical = false});

  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final tokens = pbOf(context);
    return vertical
        ? VerticalDivider(width: 1, thickness: 1, color: tokens.hairline)
        : Divider(height: 1, thickness: 1, color: tokens.hairline);
  }
}

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String confirmLabel = '确定',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) {
      final tokens = pbOf(context);
      void submit() => Navigator.of(context).pop(controller.text.trim());
      return AlertDialog(
        backgroundColor: tokens.surface,
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (_) => submit(),
            decoration: const InputDecoration(isDense: true),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('取消', style: TextStyle(color: tokens.inkMuted)),
          ),
          FilledButton(onPressed: submit, child: Text(confirmLabel)),
        ],
      );
    },
  );
}

Future<bool> confirmDanger(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '删除',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) {
      final tokens = pbOf(context);
      return AlertDialog(
        backgroundColor: tokens.surface,
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
            width: 360,
            child: Text(message,
                style: TextStyle(color: tokens.inkMuted, fontSize: 13))),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('取消', style: TextStyle(color: tokens.inkMuted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: tokens.danger),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}