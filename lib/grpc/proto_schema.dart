import 'dart:convert';
import 'dart:typed_data';

import 'proto_wire.dart';

enum PbType {
  double_(1),
  float_(2),
  int64(3),
  uint64(4),
  int32(5),
  fixed64(6),
  fixed32(7),
  bool_(8),
  string_(9),
  group(10),
  message(11),
  bytes_(12),
  uint32(13),
  enum_(14),
  sfixed32(15),
  sfixed64(16),
  sint32(17),
  sint64(18);

  const PbType(this.code);

  final int code;

  static PbType? fromCode(int code) {
    for (final t in PbType.values) {
      if (t.code == code) {
        return t;
      }
    }
    return null;
  }

  static PbType? fromName(String name) {
    const map = {
      'double': PbType.double_,
      'float': PbType.float_,
      'int64': PbType.int64,
      'uint64': PbType.uint64,
      'int32': PbType.int32,
      'fixed64': PbType.fixed64,
      'fixed32': PbType.fixed32,
      'bool': PbType.bool_,
      'string': PbType.string_,
      'bytes': PbType.bytes_,
      'uint32': PbType.uint32,
      'sfixed32': PbType.sfixed32,
      'sfixed64': PbType.sfixed64,
      'sint32': PbType.sint32,
      'sint64': PbType.sint64,
    };
    return map[name];
  }

  int get wireType => switch (this) {
        PbType.double_ || PbType.fixed64 || PbType.sfixed64 => 1,
        PbType.float_ || PbType.fixed32 || PbType.sfixed32 => 5,
        PbType.string_ || PbType.bytes_ || PbType.message => 2,
        _ => 0,
      };

  bool get isPackable =>
      this != PbType.string_ &&
      this != PbType.bytes_ &&
      this != PbType.message &&
      this != PbType.group;
}

class ProtoField {
  ProtoField({
    required this.name,
    required this.number,
    required this.type,
    this.typeName = '',
    this.repeated = false,
    this.mapEntry = false,
    this.mapKeyType,
  });

  final String name;
  final int number;
  PbType type;
  String typeName;
  final bool repeated;
  final bool mapEntry;
  final PbType? mapKeyType;
}

class ProtoMessage {
  ProtoMessage(this.fullName);

  final String fullName;
  final List<ProtoField> fields = [];
  bool mapEntry = false;

  ProtoField? get mapKey {
    if (!mapEntry) {
      return null;
    }
    for (final f in fields) {
      if (f.number == 1) {
        return f;
      }
    }
    return null;
  }

  ProtoField? get mapValue {
    if (!mapEntry) {
      return null;
    }
    for (final f in fields) {
      if (f.number == 2) {
        return f;
      }
    }
    return null;
  }

  ProtoField? byName(String name) {
    for (final f in fields) {
      if (f.name == name) {
        return f;
      }
    }
    return null;
  }

  ProtoField? byNumber(int number) {
    for (final f in fields) {
      if (f.number == number) {
        return f;
      }
    }
    return null;
  }
}

class ProtoEnum {
  ProtoEnum(this.fullName);

  final String fullName;
  final Map<String, int> byName = {};
  final Map<int, String> byNumber = {};

  void add(String name, int number) {
    byName[name] = number;
    byNumber.putIfAbsent(number, () => name);
  }
}

class ProtoMethod {
  ProtoMethod({
    required this.service,
    required this.name,
    required this.inputType,
    required this.outputType,
    this.clientStreaming = false,
    this.serverStreaming = false,
  });

  final String service;
  final String name;
  final String inputType;
  final String outputType;
  final bool clientStreaming;
  final bool serverStreaming;

  String get path => '/$service/$name';

  String get label => '$service/$name';

  String get kind => clientStreaming
      ? (serverStreaming ? 'bidi' : 'client-stream')
      : (serverStreaming ? 'server-stream' : 'unary');

  Map<String, dynamic> toJson() => {
        'service': service,
        'name': name,
        'inputType': inputType,
        'outputType': outputType,
        'clientStreaming': clientStreaming,
        'serverStreaming': serverStreaming,
      };

  static ProtoMethod fromJson(Map<String, dynamic> json) => ProtoMethod(
        service: json['service'] as String? ?? '',
        name: json['name'] as String? ?? '',
        inputType: json['inputType'] as String? ?? '',
        outputType: json['outputType'] as String? ?? '',
        clientStreaming: json['clientStreaming'] as bool? ?? false,
        serverStreaming: json['serverStreaming'] as bool? ?? false,
      );
}

class ProtoService {
  ProtoService(this.fullName);

  final String fullName;
  final List<ProtoMethod> methods = [];
}

class ProtoSchema {
  final Map<String, ProtoMessage> messages = {};
  final Map<String, ProtoEnum> enums = {};
  final Map<String, ProtoService> services = {};

  void merge(ProtoSchema other) {
    messages.addAll(other.messages);
    enums.addAll(other.enums);
    services.addAll(other.services);
  }

  ProtoMessage addMessage(String fullName) =>
      messages.putIfAbsent(fullName, () => ProtoMessage(fullName));

  ProtoEnum addEnum(String fullName) =>
      enums.putIfAbsent(fullName, () => ProtoEnum(fullName));

  String? resolveMessage(String reference, String scope) {
    if (messages.containsKey(reference)) {
      return reference;
    }
    var current = scope;
    while (true) {
      final candidate = current.isEmpty ? reference : '$current.$reference';
      if (messages.containsKey(candidate)) {
        return candidate;
      }
      if (current.isEmpty) {
        break;
      }
      final dot = current.lastIndexOf('.');
      current = dot < 0 ? '' : current.substring(0, dot);
    }
    final parts = reference.split('.');
    for (var i = parts.length - 1; i > 0; i--) {
      final candidate = parts.sublist(i).join('.');
      if (messages.containsKey(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  String? resolveEnum(String reference, String scope) {
    if (enums.containsKey(reference)) {
      return reference;
    }
    var current = scope;
    while (true) {
      final candidate = current.isEmpty ? reference : '$current.$reference';
      if (enums.containsKey(candidate)) {
        return candidate;
      }
      if (current.isEmpty) {
        break;
      }
      final dot = current.lastIndexOf('.');
      current = dot < 0 ? '' : current.substring(0, dot);
    }
    final parts = reference.split('.');
    for (var i = parts.length - 1; i > 0; i--) {
      final candidate = parts.sublist(i).join('.');
      if (enums.containsKey(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  List<ProtoMethod> get allMethods =>
      [for (final s in services.values) ...s.methods];

  Map<String, dynamic> methodsJson() =>
      {'methods': [for (final m in allMethods) m.toJson()]};

  static List<ProtoMethod> methodsFromJson(String raw) {
    if (raw.isEmpty) {
      return [];
    }
    final json = _tryDecode(raw);
    if (json is! Map<String, dynamic>) {
      return [];
    }
    return [
      for (final item in (json['methods'] as List? ?? []))
        ProtoMethod.fromJson(item as Map<String, dynamic>),
    ];
  }

  static Object? _tryDecode(String raw) {
    try {
      return const JsonDecoder().convert(raw);
    } catch (_) {
      return null;
    }
  }
}

class _RawField {
  _RawField(this.scope);

  final String scope;
  String name = '';
  int number = 0;
  int typeCode = 0;
  String typeName = '';
  bool repeated = false;
  String mapEntryName = '';
}

void decodeFileDescriptor(ProtoSchema schema, Uint8List bytes) {
  var package = '';
  final rawMessages = <_RawMessage>[];
  final rawEnums = <_RawEnum>[];
  final reader = ProtoWireReader(bytes);
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 2:
        package = reader.readString();
      case 4:
        rawMessages.add(_decodeMessage(reader.readBytes(), package));
      case 5:
        rawEnums.add(_decodeEnum(reader.readBytes(), package));
      case 6:
        _decodeService(schema, reader.readBytes(), package);
      default:
        reader.skip(tag & 7);
    }
  }
  for (final e in rawEnums) {
    _registerEnum(schema, e);
  }
  for (final m in rawMessages) {
    _registerMessage(schema, m);
  }
}

class _RawMessage {
  _RawMessage(this.fullName);

  final String fullName;
  final List<_RawField> fields = [];
  final List<_RawMessage> nested = [];
  final List<_RawEnum> enums = [];
  bool mapEntry = false;
}

class _RawEnum {
  _RawEnum(this.fullName);

  final String fullName;
  final List<(String, int)> values = [];
}

_RawMessage _decodeMessage(Uint8List bytes, String scope) {
  final reader = ProtoWireReader(bytes);
  var name = '';
  final fieldBytes = <Uint8List>[];
  final nestedBytes = <Uint8List>[];
  final enumBytes = <Uint8List>[];
  var mapEntry = false;
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 1:
        name = reader.readString();
      case 2:
        fieldBytes.add(reader.readBytes());
      case 3:
        nestedBytes.add(reader.readBytes());
      case 4:
        enumBytes.add(reader.readBytes());
      case 7:
        mapEntry = _decodeMessageOptionsMapEntry(reader.readBytes());
      default:
        reader.skip(tag & 7);
    }
  }
  final fullName = scope.isEmpty ? name : '$scope.$name';
  final message = _RawMessage(fullName)..mapEntry = mapEntry;
  for (final raw in nestedBytes) {
    message.nested.add(_decodeMessage(raw, fullName));
  }
  for (final raw in enumBytes) {
    message.enums.add(_decodeEnum(raw, fullName));
  }
  for (final raw in fieldBytes) {
    message.fields.add(_decodeField(raw, fullName));
  }
  return message;
}

bool _decodeMessageOptionsMapEntry(Uint8List bytes) {
  final reader = ProtoWireReader(bytes);
  var mapEntry = false;
  while (reader.hasMore) {
    final tag = reader.readTag();
    if (tag >> 3 == 7) {
      mapEntry = reader.readVarint() != 0;
    } else {
      reader.skip(tag & 7);
    }
  }
  return mapEntry;
}

_RawField _decodeField(Uint8List bytes, String scope) {
  final reader = ProtoWireReader(bytes);
  final field = _RawField(scope);
  var label = 1;
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 1:
        field.name = reader.readString();
      case 3:
        field.number = reader.readVarint();
      case 4:
        label = reader.readVarint();
      case 5:
        field.typeCode = reader.readVarint();
      case 6:
        field.typeName = reader.readString();
      default:
        reader.skip(tag & 7);
    }
  }
  field.repeated = label == 3;
  return field;
}

_RawEnum _decodeEnum(Uint8List bytes, String scope) {
  final reader = ProtoWireReader(bytes);
  var name = '';
  final valueBytes = <Uint8List>[];
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 1:
        name = reader.readString();
      case 2:
        valueBytes.add(reader.readBytes());
      default:
        reader.skip(tag & 7);
    }
  }
  final result = _RawEnum(scope.isEmpty ? name : '$scope.$name');
  for (final raw in valueBytes) {
    final vr = ProtoWireReader(raw);
    var valueName = '';
    var valueNumber = 0;
    while (vr.hasMore) {
      final tag = vr.readTag();
      switch (tag >> 3) {
        case 1:
          valueName = vr.readString();
        case 2:
          valueNumber = vr.readVarint().toSigned(32);
        default:
          vr.skip(tag & 7);
      }
    }
    result.values.add((valueName, valueNumber));
  }
  return result;
}

void _decodeService(ProtoSchema schema, Uint8List bytes, String package) {
  final reader = ProtoWireReader(bytes);
  var name = '';
  final methodBytes = <Uint8List>[];
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 1:
        name = reader.readString();
      case 2:
        methodBytes.add(reader.readBytes());
      default:
        reader.skip(tag & 7);
    }
  }
  final fullName = package.isEmpty ? name : '$package.$name';
  final service =
      schema.services.putIfAbsent(fullName, () => ProtoService(fullName));
  for (final raw in methodBytes) {
    final mr = ProtoWireReader(raw);
    var methodName = '';
    var input = '';
    var output = '';
    var clientStreaming = false;
    var serverStreaming = false;
    while (mr.hasMore) {
      final tag = mr.readTag();
      switch (tag >> 3) {
        case 1:
          methodName = mr.readString();
        case 2:
          input = mr.readString();
        case 3:
          output = mr.readString();
        case 5:
          clientStreaming = mr.readVarint() != 0;
        case 6:
          serverStreaming = mr.readVarint() != 0;
        default:
          mr.skip(tag & 7);
      }
    }
    service.methods.add(ProtoMethod(
      service: fullName,
      name: methodName,
      inputType: _stripLeadingDot(input),
      outputType: _stripLeadingDot(output),
      clientStreaming: clientStreaming,
      serverStreaming: serverStreaming,
    ));
  }
}

String _stripLeadingDot(String name) =>
    name.startsWith('.') ? name.substring(1) : name;

void _registerEnum(ProtoSchema schema, _RawEnum raw) {
  final target = schema.addEnum(raw.fullName);
  for (final (name, number) in raw.values) {
    target.add(name, number);
  }
}

void _registerMessage(ProtoSchema schema, _RawMessage raw) {
  final target = schema.addMessage(raw.fullName)..mapEntry = raw.mapEntry;
  for (final f in raw.fields) {
    target.fields.add(ProtoField(
      name: f.name,
      number: f.number,
      type: PbType.fromCode(f.typeCode) ?? PbType.message,
      typeName: _stripLeadingDot(f.typeName),
      repeated: f.repeated,
    ));
  }
  for (final e in raw.enums) {
    _registerEnum(schema, e);
  }
  for (final n in raw.nested) {
    _registerMessage(schema, n);
  }
}

void resolveSchemaReferences(ProtoSchema schema) {
  for (final message in schema.messages.values) {
    for (var i = 0; i < message.fields.length; i++) {
      final field = message.fields[i];
      if (field.type != PbType.message && field.type != PbType.enum_) {
        continue;
      }
      if (field.type == PbType.enum_ &&
          schema.enums.containsKey(field.typeName)) {
        continue;
      }
      if (field.type == PbType.message &&
          schema.messages.containsKey(field.typeName)) {
        final entry = schema.messages[field.typeName]!;
        if (!(field.repeated && !field.mapEntry && entry.mapEntry)) {
          continue;
        }
      }
      final reference = _stripLeadingDot(field.typeName);
      final asMessage = schema.resolveMessage(reference, message.fullName);
      if (asMessage != null) {
        field
          ..type = PbType.message
          ..typeName = asMessage;
        final entry = schema.messages[asMessage]!;
        if (entry.mapEntry && field.repeated && !field.mapEntry) {
          final key = entry.mapKey;
          final value = entry.mapValue;
          if (key != null && value != null) {
            message.fields[i] = ProtoField(
              name: field.name,
              number: field.number,
              type: value.type,
              typeName: value.typeName,
              mapEntry: true,
              mapKeyType: key.type,
            );
          }
        }
        continue;
      }
      final asEnum = schema.resolveEnum(reference, message.fullName);
      if (asEnum != null) {
        field
          ..type = PbType.enum_
          ..typeName = asEnum;
        continue;
      }
      throw FormatException(
          'unresolved type "$reference" in ${message.fullName}.${field.name}');
    }
  }
  for (final service in schema.services.values) {
    for (var i = 0; i < service.methods.length; i++) {
      final method = service.methods[i];
      final input = schema.messages.containsKey(method.inputType)
          ? method.inputType
          : schema.resolveMessage(method.inputType, service.fullName);
      final output = schema.messages.containsKey(method.outputType)
          ? method.outputType
          : schema.resolveMessage(method.outputType, service.fullName);
      service.methods[i] = ProtoMethod(
        service: method.service,
        name: method.name,
        inputType: input ?? method.inputType,
        outputType: output ?? method.outputType,
        clientStreaming: method.clientStreaming,
        serverStreaming: method.serverStreaming,
      );
    }
  }
}