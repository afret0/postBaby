import 'dart:convert';
import 'dart:typed_data';

class ProtoWireReader {
  ProtoWireReader(this.bytes) : _data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData _data;
  int _pos = 0;

  bool get hasMore => _pos < bytes.length;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (_pos >= bytes.length) {
        throw const FormatException('truncated varint');
      }
      final b = bytes[_pos++];
      result |= (b & 0x7f) << shift;
      if (b & 0x80 == 0) {
        return result;
      }
      shift += 7;
      if (shift > 63) {
        throw const FormatException('varint overflow');
      }
    }
  }

  int readTag() => readVarint();

  int readFixed32() {
    final v = _data.getUint32(_pos, Endian.little);
    _pos += 4;
    return v;
  }

  int readFixed64() {
    final v = _data.getUint64(_pos, Endian.little);
    _pos += 8;
    return v;
  }

  double readFloat() {
    final v = _data.getFloat32(_pos, Endian.little);
    _pos += 4;
    return v;
  }

  double readDouble() {
    final v = _data.getFloat64(_pos, Endian.little);
    _pos += 8;
    return v;
  }

  Uint8List readBytes() {
    final len = readVarint();
    if (len < 0 || _pos + len > bytes.length) {
      throw const FormatException('truncated length-delimited field');
    }
    final v = Uint8List.sublistView(bytes, _pos, _pos + len);
    _pos += len;
    return v;
  }

  String readString() => utf8.decode(readBytes(), allowMalformed: true);

  void skip(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        _pos += 8;
      case 2:
        readBytes();
      case 5:
        _pos += 4;
      default:
        throw FormatException('unsupported wire type $wireType');
    }
    if (_pos > bytes.length) {
      throw const FormatException('truncated field');
    }
  }
}

class ProtoWireWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  int get length => _builder.length;

  Uint8List toBytes() => _builder.toBytes();

  void writeVarint(int value) {
    var v = value;
    while (true) {
      final b = v & 0x7f;
      v = v >>> 7;
      if (v == 0) {
        _builder.addByte(b);
        return;
      }
      _builder.addByte(b | 0x80);
    }
  }

  void writeTag(int fieldNumber, int wireType) =>
      writeVarint((fieldNumber << 3) | wireType);

  void writeFixed32(int value) {
    final b = ByteData(4)..setUint32(0, value & 0xffffffff, Endian.little);
    _builder.add(b.buffer.asUint8List());
  }

  void writeFixed64(int value) {
    final b = ByteData(8)..setUint64(0, value, Endian.little);
    _builder.add(b.buffer.asUint8List());
  }

  void writeFloat(double value) {
    final b = ByteData(4)..setFloat32(0, value, Endian.little);
    _builder.add(b.buffer.asUint8List());
  }

  void writeDouble(double value) {
    final b = ByteData(8)..setFloat64(0, value, Endian.little);
    _builder.add(b.buffer.asUint8List());
  }

  void writeBytes(List<int> value) {
    writeVarint(value.length);
    _builder.add(value);
  }

  void writeString(String value) => writeBytes(utf8.encode(value));

  void writeRaw(List<int> value) => _builder.add(value);
}

int zigZagEncode(int v) => v >= 0 ? v * 2 : -v * 2 - 1;

int zigZagDecode(int v) => (v >>> 1) ^ -(v & 1);

int signed32(int v) => v.toSigned(32);

int parseProtoInt(Object value) {
  if (value is int) {
    return value;
  }
  if (value is double) {
    return value.toInt();
  }
  if (value is String) {
    final big = BigInt.tryParse(value);
    if (big != null) {
      return big.toSigned(64).toInt();
    }
    final d = double.tryParse(value);
    if (d != null) {
      return d.toInt();
    }
  }
  throw FormatException('not a proto integer: $value');
}

String unsigned64String(int v) => BigInt.from(v).toUnsigned(64).toString();