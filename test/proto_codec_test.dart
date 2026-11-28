import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/grpc/dynamic_message.dart';
import 'package:postbaby/grpc/grpc_runner.dart';
import 'package:postbaby/grpc/proto_parser.dart';
import 'package:postbaby/grpc/proto_schema.dart';
import 'package:postbaby/grpc/proto_wire.dart';
import 'package:postbaby/grpc/reflection_client.dart';

const demoProto = '''
syntax = "proto3";
package demo;

enum Kind {
  KIND_UNSPECIFIED = 0;
  KIND_GOOD = 1;
}

message Inner {
  string label = 1;
}

message All {
  double d = 1;
  float f = 2;
  int64 i64 = 3;
  uint64 u64 = 4;
  int32 i32 = 5;
  fixed64 f64 = 6;
  fixed32 f32 = 7;
  bool flag = 8;
  string text = 9;
  bytes blob = 10;
  uint32 u32 = 11;
  Kind kind = 12;
  sfixed32 sf32 = 13;
  sfixed64 sf64 = 14;
  sint32 s32 = 15;
  sint64 s64 = 16;
  Inner inner = 17;
  repeated int32 nums = 18;
  repeated string names = 19;
  map<string, int32> counts = 20;
  map<string, Inner> inners = 21;
  oneof pick {
    string a = 22;
    int32 b = 23;
  }
}

service Svc {
  rpc Call(All) returns (All);
  rpc Watch(All) returns (stream All);
  rpc Push(stream All) returns (All);
}
''';

void main() {
  group('proto wire', () {
    test('varint roundtrip incl negative int64', () {
      for (final value in [0, 1, 127, 128, 300, -1, -1234567890123, 1 << 40]) {
        final writer = ProtoWireWriter()..writeVarint(value);
        final reader = ProtoWireReader(writer.toBytes());
        expect(reader.readVarint(), value);
      }
    });

    test('zigzag roundtrip', () {
      for (final value in [0, -1, 1, -2147483648, 2147483647]) {
        expect(zigZagDecode(zigZagEncode(value)), value);
      }
    });

    test('parseProtoInt accepts json string int64', () {
      expect(parseProtoInt('9223372036854775807'), 9223372036854775807);
      expect(parseProtoInt('-9223372036854775808'), -9223372036854775808);
      expect(parseProtoInt('18446744073709551615'), -1);
    });
  });

  group('proto parser', () {
    final schema = parseProtoFiles([ProtoFileEntry('demo.proto', demoProto)]);

    test('parses messages enums services', () {
      expect(schema.messages.containsKey('demo.All'), true);
      expect(schema.messages.containsKey('demo.Inner'), true);
      expect(schema.enums['demo.Kind']!.byName['KIND_GOOD'], 1);
      final methods = schema.allMethods;
      expect(methods.length, 3);
      final watch = methods.firstWhere((m) => m.name == 'Watch');
      expect(watch.serverStreaming, true);
      expect(watch.path, '/demo.Svc/Watch');
      final push = methods.firstWhere((m) => m.name == 'Push');
      expect(push.clientStreaming, true);
      expect(push.kind, 'client-stream');
    });

    test('resolves field types incl map', () {
      final all = schema.messages['demo.All']!;
      expect(all.byName('inner')!.type, PbType.message);
      expect(all.byName('inner')!.typeName, 'demo.Inner');
      expect(all.byName('kind')!.type, PbType.enum_);
      final counts = all.byName('counts')!;
      expect(counts.mapEntry, true);
      expect(counts.mapKeyType, PbType.string_);
      expect(counts.type, PbType.int32);
      final inners = all.byName('inners')!;
      expect(inners.mapEntry, true);
      expect(inners.typeName, 'demo.Inner');
      expect(all.byName('nums')!.repeated, true);
      expect(all.byName('a')!.number, 22);
    });

    test('imports resolved across files', () {
      final multi = parseProtoFiles([
        ProtoFileEntry('a.proto',
            'syntax="proto3"; package p; import "b.proto"; message A { B b = 1; }'),
        ProtoFileEntry('b.proto',
            'syntax="proto3"; package p; message B { string x = 1; }'),
      ]);
      expect(multi.messages['p.A']!.byName('b')!.typeName, 'p.B');
    });

    test('missing import throws', () {
      expect(
        () => parseProtoFiles([
          ProtoFileEntry(
              'a.proto', 'syntax="proto3"; import "nope.proto"; message A {}'),
        ]),
        throwsFormatException,
      );
    });

    test('template generation', () {
      final template =
          methodInputTemplate(schema, 'demo.All') as Map<String, dynamic>;
      expect(template['i64'], '0');
      expect(template['nums'], [0]);
      expect(template['counts'], {'key': 0});
      expect(template['kind'], 'KIND_UNSPECIFIED');
      expect(template['inner'], {'label': ''});
    });
  });

  group('dynamic message', () {
    final schema = parseProtoFiles([ProtoFileEntry('demo.proto', demoProto)]);

    test('roundtrip all scalar kinds', () {
      final source = <String, dynamic>{
        'd': 1.5,
        'f': 2.5,
        'i64': '-9007199254740993',
        'u64': '18446744073709551615',
        'i32': -42,
        'f64': '1099511627776',
        'f32': 4294967295,
        'flag': true,
        'text': '你好 grpc',
        'blob': base64.encode([0, 1, 2, 255]),
        'u32': 4000000000,
        'kind': 'KIND_GOOD',
        'sf32': -7,
        'sf64': '-5000000000',
        's32': -123456,
        's64': '-1234567890123',
        'inner': {'label': 'nested'},
        'nums': [1, -2, 3],
        'names': ['a', 'b'],
        'counts': {'x': 1, 'y': -2},
        'inners': {
          'k': {'label': 'v'},
        },
        'a': 'chosen',
      };
      final bytes = encodeMessage(schema, 'demo.All', source);
      final decoded = decodeMessage(schema, 'demo.All', bytes);
      expect(decoded['d'], 1.5);
      expect(decoded['f'], 2.5);
      expect(decoded['i64'], '-9007199254740993');
      expect(decoded['u64'], '18446744073709551615');
      expect(decoded['i32'], -42);
      expect(decoded['f64'], '1099511627776');
      expect(decoded['f32'], 4294967295);
      expect(decoded['flag'], true);
      expect(decoded['text'], '你好 grpc');
      expect(decoded['blob'], base64.encode([0, 1, 2, 255]));
      expect(decoded['u32'], 4000000000);
      expect(decoded['kind'], 'KIND_GOOD');
      expect(decoded['sf32'], -7);
      expect(decoded['sf64'], '-5000000000');
      expect(decoded['s32'], -123456);
      expect(decoded['s64'], '-1234567890123');
      expect(decoded['inner'], {'label': 'nested'});
      expect(decoded['nums'], [1, -2, 3]);
      expect(decoded['names'], ['a', 'b']);
      expect(decoded['counts'], {'x': 1, 'y': -2});
      expect(decoded['inners'], {
        'k': {'label': 'v'},
      });
      expect(decoded['a'], 'chosen');
      expect(decoded.containsKey('b'), false);
    });

    test('proto3 defaults omitted and unknown fields skipped', () {
      final bytes = encodeMessage(schema, 'demo.All', {'i32': 0, 'text': ''});
      expect(bytes.length, 0);
      final writer = ProtoWireWriter()
        ..writeTag(99, 0)
        ..writeVarint(123)
        ..writeTag(5, 0)
        ..writeVarint(9);
      final decoded =
          decodeMessage(schema, 'demo.All', writer.toBytes());
      expect(decoded, {'i32': 9});
    });

    test('unknown field name rejected', () {
      expect(
        () => encodeMessage(schema, 'demo.All', {'nope': 1}),
        throwsFormatException,
      );
    });
  });

  group('descriptor path (reflection wire format)', () {
    Uint8List buildDescriptorFile() {
      final fieldI32 = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('num')
        ..writeTag(3, 0)
        ..writeVarint(1)
        ..writeTag(4, 0)
        ..writeVarint(1)
        ..writeTag(5, 0)
        ..writeVarint(5);
      final fieldText = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('text')
        ..writeTag(3, 0)
        ..writeVarint(2)
        ..writeTag(4, 0)
        ..writeVarint(1)
        ..writeTag(5, 0)
        ..writeVarint(9);
      final messageType = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('Msg')
        ..writeTag(2, 2)
        ..writeBytes(fieldI32.toBytes())
        ..writeTag(2, 2)
        ..writeBytes(fieldText.toBytes());
      final method = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('Call')
        ..writeTag(2, 2)
        ..writeString('.demo.Msg')
        ..writeTag(3, 2)
        ..writeString('.demo.Msg');
      final service = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('Svc')
        ..writeTag(2, 2)
        ..writeBytes(method.toBytes());
      return (ProtoWireWriter()
            ..writeTag(1, 2)
            ..writeString('demo.proto')
            ..writeTag(2, 2)
            ..writeString('demo')
            ..writeTag(4, 2)
            ..writeBytes(messageType.toBytes())
            ..writeTag(6, 2)
            ..writeBytes(service.toBytes()))
          .toBytes();
    }

    test('decode descriptor then encode/decode message', () {
      final schema = ProtoSchema();
      decodeFileDescriptor(schema, buildDescriptorFile());
      resolveSchemaReferences(schema);
      expect(schema.allMethods.single.path, '/demo.Svc/Call');
      expect(schema.allMethods.single.inputType, 'demo.Msg');
      final bytes =
          encodeMessage(schema, 'demo.Msg', {'num': 7, 'text': 'hi'});
      expect(decodeMessage(schema, 'demo.Msg', bytes),
          {'num': 7, 'text': 'hi'});
    });

    test('reflection response parsing', () {
      final service = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('demo.Svc');
      final listResponse = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeBytes(service.toBytes());
      final response = ProtoWireWriter()
        ..writeTag(6, 2)
        ..writeBytes(listResponse.toBytes());
      final parsed = parseReflectionResponse(response.toBytes());
      expect(parsed.services, ['demo.Svc']);

      final fileResponse = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeBytes(buildDescriptorFile());
      final withFile = ProtoWireWriter()
        ..writeTag(4, 2)
        ..writeBytes(fileResponse.toBytes());
      final parsedFile = parseReflectionResponse(withFile.toBytes());
      expect(parsedFile.fileDescriptors.length, 1);
      expect(fileDescriptorName(parsedFile.fileDescriptors.first),
          'demo.proto');

      final errorInner = ProtoWireWriter()
        ..writeTag(1, 0)
        ..writeVarint(5)
        ..writeTag(2, 2)
        ..writeString('not found');
      final errorResponse = ProtoWireWriter()
        ..writeTag(7, 2)
        ..writeBytes(errorInner.toBytes());
      final parsedError = parseReflectionResponse(errorResponse.toBytes());
      expect(parsedError.errorCode, 5);
      expect(parsedError.errorMessage, 'not found');
    });

    test('dependency extraction', () {
      final file = ProtoWireWriter()
        ..writeTag(1, 2)
        ..writeString('a.proto')
        ..writeTag(3, 2)
        ..writeString('b.proto')
        ..writeTag(3, 2)
        ..writeString('google/protobuf/empty.proto');
      expect(fileDescriptorDependencies(file.toBytes()),
          ['b.proto', 'google/protobuf/empty.proto']);
    });
  });

  group('grpc target and config', () {
    test('target parse', () {
      var t = GrpcTargetException.parse('127.0.0.1:50051');
      expect((t.host, t.port, t.secure), ('127.0.0.1', 50051, false));
      t = GrpcTargetException.parse('grpcs://api.example.com');
      expect((t.host, t.port, t.secure), ('api.example.com', 443, true));
      t = GrpcTargetException.parse('grpc://localhost:9090/extra');
      expect((t.host, t.port, t.secure), ('localhost', 9090, false));
      expect(() => GrpcTargetException.parse('host:0'),
          throwsFormatException);
    });

    test('config roundtrip keeps invalid raw message', () {
      final config = GrpcCallConfig(
        target: 'h:1',
        service: 'demo.Svc',
        method: 'Call',
        inputType: 'demo.Msg',
        outputType: 'demo.Msg',
        messageJson: '{"a": 1}',
        serverStreaming: true,
        schemaSource: 'reflection',
      );
      final restored =
          GrpcCallConfig.fromRequestBody(jsonEncode(config.toJson()));
      expect(restored.service, 'demo.Svc');
      expect(restored.serverStreaming, true);
      expect(restored.schemaSource, 'reflection');
      expect(jsonDecode(restored.messageJson), {'a': 1});

      final invalid = config.toJson()
        ..remove('body')
        ..['rawMessage'] = '{bad json';
      final restoredInvalid =
          GrpcCallConfig.fromRequestBody(jsonEncode(invalid));
      expect(restoredInvalid.messageJson, '{bad json');
    });
  });
}