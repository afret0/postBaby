import 'proto_schema.dart';

class ProtoFileEntry {
  ProtoFileEntry(this.name, this.content);

  final String name;
  final String content;
}

class _Token {
  _Token(this.text, this.isString);

  final String text;
  final bool isString;
}

List<_Token> _tokenize(String source) {
  final tokens = <_Token>[];
  var i = 0;
  final length = source.length;
  while (i < length) {
    final c = source[i];
    if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
      i++;
      continue;
    }
    if (c == '/' && i + 1 < length && source[i + 1] == '/') {
      while (i < length && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (c == '/' && i + 1 < length && source[i + 1] == '*') {
      i += 2;
      while (i + 1 < length && !(source[i] == '*' && source[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    if (c == '"' || c == "'") {
      final quote = c;
      final buffer = StringBuffer();
      i++;
      while (i < length && source[i] != quote) {
        if (source[i] == '\\' && i + 1 < length) {
          i++;
          buffer.write(switch (source[i]) {
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            _ => source[i],
          });
        } else {
          buffer.write(source[i]);
        }
        i++;
      }
      i++;
      tokens.add(_Token(buffer.toString(), true));
      continue;
    }
    if (RegExp(r'[A-Za-z_]').hasMatch(c)) {
      final start = i;
      while (i < length && RegExp(r'[A-Za-z0-9_.]').hasMatch(source[i])) {
        i++;
      }
      tokens.add(_Token(source.substring(start, i), false));
      continue;
    }
    if (RegExp(r'[0-9]').hasMatch(c) ||
        (c == '-' && i + 1 < length && RegExp(r'[0-9.]').hasMatch(source[i + 1]))) {
      final start = i;
      i++;
      while (i < length && RegExp(r'[0-9a-fA-FxX.eE+-]').hasMatch(source[i])) {
        if ((source[i] == '+' || source[i] == '-') &&
            !(source[i - 1] == 'e' || source[i - 1] == 'E')) {
          break;
        }
        i++;
      }
      tokens.add(_Token(source.substring(start, i), false));
      continue;
    }
    tokens.add(_Token(c, false));
    i++;
  }
  return tokens;
}

class _PendingFieldRef {
  _PendingFieldRef(this.messageName, this.fieldIndex, this.reference);

  final String messageName;
  final int fieldIndex;
  final String reference;
}

class _Parser {
  _Parser(this.tokens, this.package);

  final List<_Token> tokens;
  final String package;
  int pos = 0;

  String peek([int offset = 0]) =>
      pos + offset < tokens.length ? tokens[pos + offset].text : '';

  String next() => tokens[pos++].text;

  bool accept(String text) {
    if (peek() == text) {
      pos++;
      return true;
    }
    return false;
  }

  void expect(String text) {
    if (!accept(text)) {
      throw FormatException('expected "$text" but got "${peek()}"');
    }
  }

  void skipToSemicolon() {
    var depth = 0;
    while (pos < tokens.length) {
      final t = next();
      if (t == '{' || t == '(' || t == '[') {
        depth++;
      } else if (t == '}' || t == ')' || t == ']') {
        depth--;
      } else if (t == ';' && depth <= 0) {
        return;
      }
    }
  }

  void skipBlock() {
    expect('{');
    var depth = 1;
    while (pos < tokens.length && depth > 0) {
      final t = next();
      if (t == '{') {
        depth++;
      } else if (t == '}') {
        depth--;
      }
    }
  }
}

ProtoSchema parseProtoFiles(List<ProtoFileEntry> files) {
  final schema = ProtoSchema();
  final byName = <String, ProtoFileEntry>{};
  for (final file in files) {
    byName[file.name] = file;
    final base = file.name.split('/').last;
    byName.putIfAbsent(base, () => file);
  }
  final parsed = <String>{};
  final pending = <_PendingFieldRef>[];
  final pendingMethods = <(ProtoSchema, ProtoService, int)>[];

  void parseFile(ProtoFileEntry file, Set<String> visiting) {
    if (parsed.contains(file.name)) {
      return;
    }
    if (visiting.contains(file.name)) {
      throw FormatException('circular proto import: ${file.name}');
    }
    visiting.add(file.name);
    final parser = _Parser(_tokenize(file.content), '');
    var package = '';
    while (parser.pos < parser.tokens.length) {
      final t = parser.peek();
      switch (t) {
        case 'syntax':
        case 'option':
          parser.skipToSemicolon();
        case 'package':
          parser.next();
          package = parser.next();
          parser.expect(';');
        case 'import':
          parser.next();
          if (parser.peek() == 'public' || parser.peek() == 'weak') {
            parser.next();
          }
          final path = parser.next();
          parser.expect(';');
          if (path.startsWith('google/protobuf/')) {
            continue;
          }
          final dep = byName[path] ?? byName[path.split('/').last];
          if (dep == null) {
            throw FormatException(
                'missing import "$path" (upload the imported .proto too)');
          }
          parseFile(dep, visiting);
        case 'message':
          _parseMessage(schema, parser, package, pending);
        case 'enum':
          _parseEnum(schema, parser, package);
        case 'service':
          _parseService(schema, parser, package, pendingMethods);
        case 'extend':
          parser.next();
          while (parser.peek() != '{' && parser.pos < parser.tokens.length) {
            parser.next();
          }
          parser.skipBlock();
        case ';':
          parser.next();
        default:
          throw FormatException('unexpected token "$t" in ${file.name}');
      }
    }
    parsed.add(file.name);
    visiting.remove(file.name);
  }

  for (final file in files) {
    parseFile(file, <String>{});
  }

  for (final ref in pending) {
    final message = schema.messages[ref.messageName];
    if (message == null || ref.fieldIndex >= message.fields.length) {
      continue;
    }
    final field = message.fields[ref.fieldIndex];
    final name =
        ref.reference.startsWith('.') ? ref.reference.substring(1) : ref.reference;
    final asMessage = schema.resolveMessage(name, ref.messageName);
    if (asMessage != null) {
      field
        ..type = PbType.message
        ..typeName = asMessage;
      continue;
    }
    final asEnum = schema.resolveEnum(name, ref.messageName);
    if (asEnum != null) {
      field
        ..type = PbType.enum_
        ..typeName = asEnum;
      continue;
    }
    throw FormatException(
        'unresolved type "$name" for ${ref.messageName}.${field.name}');
  }

  for (final (targetSchema, service, index) in pendingMethods) {
    final method = service.methods[index];
    final input =
        targetSchema.resolveMessage(method.inputType, service.fullName);
    final output =
        targetSchema.resolveMessage(method.outputType, service.fullName);
    service.methods[index] = ProtoMethod(
      service: method.service,
      name: method.name,
      inputType: input ?? method.inputType,
      outputType: output ?? method.outputType,
      clientStreaming: method.clientStreaming,
      serverStreaming: method.serverStreaming,
    );
  }
  return schema;
}

void _parseMessage(ProtoSchema schema, _Parser parser, String scope,
    List<_PendingFieldRef> pending) {
  parser.expect('message');
  final name = parser.next();
  final fullName = scope.isEmpty ? name : '$scope.$name';
  final message = schema.addMessage(fullName);
  parser.expect('{');
  while (!parser.accept('}')) {
    if (parser.pos >= parser.tokens.length) {
      throw FormatException('unterminated message $fullName');
    }
    final t = parser.peek();
    switch (t) {
      case 'message':
        _parseMessage(schema, parser, fullName, pending);
      case 'enum':
        _parseEnum(schema, parser, fullName);
      case 'option':
      case 'reserved':
      case 'extensions':
        parser.skipToSemicolon();
      case 'extend':
        parser.next();
        while (parser.peek() != '{' && parser.pos < parser.tokens.length) {
          parser.next();
        }
        parser.skipBlock();
      case 'oneof':
        parser.next();
        parser.next();
        parser.expect('{');
        while (!parser.accept('}')) {
          if (parser.peek() == 'option') {
            parser.skipToSemicolon();
            continue;
          }
          _parseField(schema, parser, fullName, message, pending,
              forceSingular: true);
        }
      case ';':
        parser.next();
      default:
        _parseField(schema, parser, fullName, message, pending);
    }
  }
}

void _parseField(ProtoSchema schema, _Parser parser, String scope,
    ProtoMessage message, List<_PendingFieldRef> pending,
    {bool forceSingular = false}) {
  var repeated = false;
  if (!forceSingular) {
    if (parser.peek() == 'repeated') {
      parser.next();
      repeated = true;
    } else if (parser.peek() == 'optional' || parser.peek() == 'required') {
      parser.next();
    }
  }
  if (parser.peek() == 'map') {
    parser.next();
    parser.expect('<');
    final keyName = parser.next();
    final keyType = PbType.fromName(keyName);
    if (keyType == null ||
        keyType == PbType.message ||
        keyType == PbType.bytes_ ||
        keyType == PbType.float_ ||
        keyType == PbType.double_) {
      throw FormatException('invalid map key type "$keyName"');
    }
    parser.expect(',');
    final valueRef = parser.next();
    parser.expect('>');
    final fieldName = parser.next();
    parser.expect('=');
    final number = int.parse(parser.next());
    _skipFieldOptions(parser);
    parser.expect(';');
    final valueType = PbType.fromName(valueRef);
    final field = ProtoField(
      name: fieldName,
      number: number,
      type: valueType ?? PbType.message,
      typeName: valueType == null ? valueRef : '',
      mapEntry: true,
      mapKeyType: keyType,
    );
    if (valueType == null) {
      pending.add(_PendingFieldRef(scope, message.fields.length, valueRef));
    }
    message.fields.add(field);
    return;
  }
  final typeRef = parser.next();
  if (typeRef == 'group') {
    throw const FormatException('proto2 group fields are not supported');
  }
  final fieldName = parser.next();
  parser.expect('=');
  final number = int.parse(parser.next());
  _skipFieldOptions(parser);
  parser.expect(';');
  final scalar = PbType.fromName(typeRef);
  final field = ProtoField(
    name: fieldName,
    number: number,
    type: scalar ?? PbType.message,
    typeName: scalar == null ? typeRef : '',
    repeated: repeated,
  );
  if (scalar == null) {
    pending.add(_PendingFieldRef(scope, message.fields.length, typeRef));
  }
  message.fields.add(field);
}

void _skipFieldOptions(_Parser parser) {
  if (parser.accept('[')) {
    var depth = 1;
    while (parser.pos < parser.tokens.length && depth > 0) {
      final t = parser.next();
      if (t == '[') {
        depth++;
      } else if (t == ']') {
        depth--;
      }
    }
  }
}

void _parseEnum(ProtoSchema schema, _Parser parser, String scope) {
  parser.expect('enum');
  final name = parser.next();
  final fullName = scope.isEmpty ? name : '$scope.$name';
  final target = schema.addEnum(fullName);
  parser.expect('{');
  while (!parser.accept('}')) {
    if (parser.pos >= parser.tokens.length) {
      throw FormatException('unterminated enum $fullName');
    }
    if (parser.peek() == 'option' || parser.peek() == 'reserved') {
      parser.skipToSemicolon();
      continue;
    }
    if (parser.accept(';')) {
      continue;
    }
    final valueName = parser.next();
    parser.expect('=');
    final number = int.parse(parser.next());
    _skipFieldOptions(parser);
    parser.expect(';');
    target.add(valueName, number);
  }
}

void _parseService(ProtoSchema schema, _Parser parser, String scope,
    List<(ProtoSchema, ProtoService, int)> pendingMethods) {
  parser.expect('service');
  final name = parser.next();
  final fullName = scope.isEmpty ? name : '$scope.$name';
  final service =
      schema.services.putIfAbsent(fullName, () => ProtoService(fullName));
  parser.expect('{');
  while (!parser.accept('}')) {
    if (parser.pos >= parser.tokens.length) {
      throw FormatException('unterminated service $fullName');
    }
    if (parser.peek() == 'option') {
      parser.skipToSemicolon();
      continue;
    }
    if (parser.accept(';')) {
      continue;
    }
    parser.expect('rpc');
    final methodName = parser.next();
    parser.expect('(');
    final clientStreaming = parser.accept('stream');
    var input = parser.next();
    parser.expect(')');
    parser.expect('returns');
    parser.expect('(');
    final serverStreaming = parser.accept('stream');
    var output = parser.next();
    parser.expect(')');
    if (parser.peek() == '{') {
      parser.skipBlock();
    } else {
      parser.expect(';');
    }
    if (input.startsWith('.')) {
      input = input.substring(1);
    }
    if (output.startsWith('.')) {
      output = output.substring(1);
    }
    service.methods.add(ProtoMethod(
      service: fullName,
      name: methodName,
      inputType: input,
      outputType: output,
      clientStreaming: clientStreaming,
      serverStreaming: serverStreaming,
    ));
    pendingMethods.add((schema, service, service.methods.length - 1));
  }
}

Object? methodInputTemplate(ProtoSchema schema, String typeName,
    {int depth = 0}) {
  final message = schema.messages[typeName];
  if (message == null || depth > 5) {
    return <String, dynamic>{};
  }
  final result = <String, dynamic>{};
  for (final field in message.fields) {
    final sample = _fieldTemplate(schema, field, depth);
    if (field.mapEntry) {
      result[field.name] = {'key': sample};
    } else if (field.repeated) {
      result[field.name] = [sample];
    } else {
      result[field.name] = sample;
    }
  }
  return result;
}

Object? _fieldTemplate(ProtoSchema schema, ProtoField field, int depth) {
  switch (field.type) {
    case PbType.double_:
    case PbType.float_:
      return 0.0;
    case PbType.int64:
    case PbType.sint64:
    case PbType.sfixed64:
    case PbType.uint64:
    case PbType.fixed64:
      return '0';
    case PbType.int32:
    case PbType.uint32:
    case PbType.sint32:
    case PbType.fixed32:
    case PbType.sfixed32:
      return 0;
    case PbType.bool_:
      return false;
    case PbType.string_:
      return '';
    case PbType.bytes_:
      return '';
    case PbType.enum_:
      final target = schema.enums[field.typeName];
      if (target != null && target.byNumber.isNotEmpty) {
        final firstNumber =
            target.byNumber.keys.reduce((a, b) => a < b ? a : b);
        return target.byNumber[firstNumber];
      }
      return 0;
    case PbType.message:
    case PbType.group:
      return methodInputTemplate(schema, field.typeName, depth: depth + 1);
  }
}