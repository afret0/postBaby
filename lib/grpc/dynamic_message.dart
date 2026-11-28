import 'dart:convert';
import 'dart:typed_data';

import 'proto_schema.dart';
import 'proto_wire.dart';

Uint8List encodeMessage(
    ProtoSchema schema, String typeName, Map<String, dynamic> json) {
  final message = schema.messages[typeName];
  if (message == null) {
    throw FormatException('unknown message type "$typeName"');
  }
  final writer = ProtoWireWriter();
  for (final entry in json.entries) {
    final value = entry.value;
    if (value == null) {
      continue;
    }
    final field = message.byName(entry.key);
    if (field == null) {
      throw FormatException(
          'unknown field "${entry.key}" in $typeName');
    }
    if (field.mapEntry) {
      if (value is! Map) {
        throw FormatException('field "${field.name}" expects a map');
      }
      for (final mapEntry in value.entries) {
        final entryWriter = ProtoWireWriter();
        _writeScalar(entryWriter, 1, field.mapKeyType ?? PbType.string_, '',
            schema, mapEntry.key);
        _writeScalar(entryWriter, 2, field.type, field.typeName, schema,
            mapEntry.value);
        writer.writeTag(field.number, 2);
        writer.writeBytes(entryWriter.toBytes());
      }
      continue;
    }
    if (field.repeated) {
      if (value is! List) {
        throw FormatException('field "${field.name}" expects a list');
      }
      if (field.type.isPackable) {
        final packed = ProtoWireWriter();
        for (final item in value) {
          _writeScalar(
              packed, 0, field.type, field.typeName, schema, item);
        }
        if (packed.length > 0) {
          writer.writeTag(field.number, 2);
          writer.writeBytes(packed.toBytes());
        }
      } else {
        for (final item in value) {
          _writeScalar(writer, field.number, field.type, field.typeName,
              schema, item);
        }
      }
      continue;
    }
    if (_isDefaultValue(field.type, value) && field.type != PbType.message) {
      continue;
    }
    _writeScalar(
        writer, field.number, field.type, field.typeName, schema, value);
  }
  return writer.toBytes();
}

bool _isDefaultValue(PbType type, Object value) {
  switch (type) {
    case PbType.string_:
      return value == '';
    case PbType.bytes_:
      return value == '';
    case PbType.bool_:
      return value == false;
    case PbType.double_:
    case PbType.float_:
      return value == 0 || value == 0.0;
    case PbType.message:
    case PbType.group:
      return false;
    case PbType.enum_:
      return value == 0 || value == '0';
    default:
      if (value is String) {
        return value == '0';
      }
      return value == 0;
  }
}

void _writeScalar(ProtoWireWriter writer, int fieldNumber, PbType type,
    String typeName, ProtoSchema schema, Object? value) {
  void tag(int wireType) {
    if (fieldNumber > 0) {
      writer.writeTag(fieldNumber, wireType);
    }
  }

  switch (type) {
    case PbType.double_:
      tag(1);
      writer.writeDouble(_toDouble(value));
    case PbType.float_:
      tag(5);
      writer.writeFloat(_toDouble(value));
    case PbType.int64:
    case PbType.uint64:
    case PbType.uint32:
    case PbType.int32:
      tag(0);
      writer.writeVarint(parseProtoInt(value ?? 0));
    case PbType.sint32:
    case PbType.sint64:
      tag(0);
      writer.writeVarint(zigZagEncode(parseProtoInt(value ?? 0)));
    case PbType.fixed64:
    case PbType.sfixed64:
      tag(1);
      writer.writeFixed64(parseProtoInt(value ?? 0));
    case PbType.fixed32:
    case PbType.sfixed32:
      tag(5);
      writer.writeFixed32(parseProtoInt(value ?? 0));
    case PbType.bool_:
      tag(0);
      writer.writeVarint(value == true || value == 'true' ? 1 : 0);
    case PbType.string_:
      tag(2);
      writer.writeString(value?.toString() ?? '');
    case PbType.bytes_:
      tag(2);
      writer.writeBytes(value == null || value == ''
          ? Uint8List(0)
          : base64.decode(value.toString()));
    case PbType.enum_:
      tag(0);
      writer.writeVarint(_enumNumber(schema, typeName, value));
    case PbType.message:
      tag(2);
      if (value is! Map) {
        throw FormatException('message field expects an object, got $value');
      }
      writer.writeBytes(encodeMessage(
          schema, typeName, value.cast<String, dynamic>()));
    case PbType.group:
      throw const FormatException('proto2 group fields are not supported');
  }
}

double _toDouble(Object? value) {
  if (value is num) {
    return value.toDouble();
  }
  final text = value?.toString() ?? '0';
  return switch (text) {
    'NaN' => double.nan,
    'Infinity' => double.infinity,
    '-Infinity' => double.negativeInfinity,
    _ => double.parse(text),
  };
}

int _enumNumber(ProtoSchema schema, String typeName, Object? value) {
  if (value is String) {
    final target = schema.enums[typeName];
    final number = target?.byName[value];
    if (number == null) {
      throw FormatException('unknown enum value "$value" for $typeName');
    }
    return number;
  }
  return parseProtoInt(value ?? 0);
}

Map<String, dynamic> decodeMessage(
    ProtoSchema schema, String typeName, Uint8List bytes) {
  final message = schema.messages[typeName];
  if (message == null) {
    throw FormatException('unknown message type "$typeName"');
  }
  final result = <String, dynamic>{};
  final reader = ProtoWireReader(bytes);
  while (reader.hasMore) {
    final tag = reader.readTag();
    final number = tag >> 3;
    final wireType = tag & 7;
    final field = message.byNumber(number);
    if (field == null) {
      reader.skip(wireType);
      continue;
    }
    if (field.mapEntry) {
      final keyType = field.mapKeyType ?? PbType.string_;
      Object? key = keyType == PbType.string_ ? '' : 0;
      Object? value;
      final entryReader = ProtoWireReader(reader.readBytes());
      while (entryReader.hasMore) {
        final entryTag = entryReader.readTag();
        switch (entryTag >> 3) {
          case 1:
            key = _readScalar(entryReader, entryTag & 7, keyType, '', schema);
          case 2:
            value = _readScalar(
                entryReader, entryTag & 7, field.type, field.typeName, schema);
          default:
            entryReader.skip(entryTag & 7);
        }
      }
      final map = (result[field.name] as Map<String, dynamic>?) ??
          <String, dynamic>{};
      map['$key'] = value ?? _zeroValue(field.type);
      result[field.name] = map;
      continue;
    }
    if (field.repeated && field.type.isPackable && wireType == 2) {
      final list =
          (result[field.name] as List<dynamic>?) ?? <dynamic>[];
      final packed = ProtoWireReader(reader.readBytes());
      while (packed.hasMore) {
        list.add(_readScalar(packed, field.type.wireType, field.type,
            field.typeName, schema));
      }
      result[field.name] = list;
      continue;
    }
    final decoded = _readScalar(
        reader, wireType, field.type, field.typeName, schema);
    if (field.repeated) {
      final list =
          (result[field.name] as List<dynamic>?) ?? <dynamic>[];
      list.add(decoded);
      result[field.name] = list;
    } else {
      result[field.name] = decoded;
    }
  }
  return result;
}

Object? _zeroValue(PbType type) {
  switch (type) {
    case PbType.string_:
      return '';
    case PbType.bool_:
      return false;
    case PbType.double_:
    case PbType.float_:
      return 0.0;
    case PbType.int64:
    case PbType.uint64:
    case PbType.fixed64:
    case PbType.sfixed64:
    case PbType.sint64:
      return '0';
    case PbType.bytes_:
      return '';
    default:
      return 0;
  }
}

Object? _readScalar(ProtoWireReader reader, int wireType, PbType type,
    String typeName, ProtoSchema schema) {
  switch (type) {
    case PbType.double_:
      return reader.readDouble();
    case PbType.float_:
      return reader.readFloat();
    case PbType.int64:
    case PbType.sfixed64:
      return wireType == 1
          ? '${reader.readFixed64()}'
          : '${reader.readVarint()}';
    case PbType.uint64:
      return wireType == 1
          ? unsigned64String(reader.readFixed64())
          : unsigned64String(reader.readVarint());
    case PbType.fixed64:
      return unsigned64String(reader.readFixed64());
    case PbType.int32:
      return signed32(reader.readVarint());
    case PbType.uint32:
      return reader.readVarint() & 0xffffffff;
    case PbType.sint32:
      return signed32(zigZagDecode(reader.readVarint()));
    case PbType.sint64:
      return '${zigZagDecode(reader.readVarint())}';
    case PbType.fixed32:
      return reader.readFixed32();
    case PbType.sfixed32:
      return signed32(reader.readFixed32());
    case PbType.bool_:
      return reader.readVarint() != 0;
    case PbType.string_:
      return reader.readString();
    case PbType.bytes_:
      return base64.encode(reader.readBytes());
    case PbType.enum_:
      final number = signed32(reader.readVarint());
      return schema.enums[typeName]?.byNumber[number] ?? number;
    case PbType.message:
      return decodeMessage(schema, typeName, reader.readBytes());
    case PbType.group:
      throw const FormatException('proto2 group fields are not supported');
  }
}