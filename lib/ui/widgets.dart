import 'package:flutter/material.dart';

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