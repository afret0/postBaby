import 'dart:developer' as developer;

class VarResolution {
  VarResolution(this.text, this.unresolved);

  final String text;
  final List<String> unresolved;
}

class VarResolver {
  VarResolver(this.vars, {this.maxDepth = 10});

  final Map<String, String> vars;
  final int maxDepth;

  static final _pattern = RegExp(r'\{\{\s*([^{}]+?)\s*\}\}');

  VarResolution resolve(String input) {
    final unresolved = <String>{};
    var text = input;
    for (var depth = 0; depth < maxDepth; depth++) {
      var replacedAny = false;
      final next = text.replaceAllMapped(_pattern, (match) {
        final key = match.group(1)!.trim();
        final value = vars[key];
        if (value == null) {
          unresolved.add(key);
          return match.group(0)!;
        }
        replacedAny = true;
        return value;
      });
      if (!replacedAny) {
        break;
      }
      text = next;
      if (!_pattern.hasMatch(text)) {
        break;
      }
    }
    if (_pattern.hasMatch(text)) {
      developer.log(
          'skip, 变量替换达到深度上限停止, maxDepth: $maxDepth, unresolved: ${unresolved.toList()}');
    }
    return VarResolution(text, unresolved.toList());
  }

  static Map<String, String> merge(List<Map<String, String>> layers) {
    final out = <String, String>{};
    for (final layer in layers) {
      out.addAll(layer);
    }
    return out;
  }
}