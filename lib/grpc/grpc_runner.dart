import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import 'dynamic_message.dart';
import 'proto_schema.dart';
import 'proto_wire.dart';
import 'reflection_client.dart';

class GrpcCallConfig {
  GrpcCallConfig({
    required this.target,
    required this.service,
    required this.method,
    this.inputType = '',
    this.outputType = '',
    this.messageJson = '{}',
    this.clientStreaming = false,
    this.serverStreaming = false,
    this.schemaSource = 'proto',
  });

  final String target;
  final String service;
  final String method;
  final String inputType;
  final String outputType;
  final String messageJson;
  final bool clientStreaming;
  final bool serverStreaming;
  final String schemaSource;

  String get path => '/$service/$method';

  String get label => '$service/$method';

  Map<String, dynamic> toJson() => {
        'target': target,
        'service': service,
        'method': method,
        'inputType': inputType,
        'outputType': outputType,
        'body': _tryDecodeObject(messageJson),
        'clientStreaming': clientStreaming,
        'serverStreaming': serverStreaming,
        'schemaSource': schemaSource,
      };

  static GrpcCallConfig fromRequestBody(String body) {
    final json = _tryDecodeObject(body);
    final message = json['body'] ?? json['message'];
    final rawMessage = json['rawMessage'];
    return GrpcCallConfig(
      target: json['target'] as String? ?? '',
      service: json['service'] as String? ?? '',
      method: json['method'] as String? ?? '',
      inputType: json['inputType'] as String? ?? '',
      outputType: json['outputType'] as String? ?? '',
      messageJson: rawMessage is String
          ? rawMessage
          : (message == null ? '{}' : jsonEncode(message)),
      clientStreaming: json['clientStreaming'] as bool? ?? false,
      serverStreaming: json['serverStreaming'] as bool? ?? false,
      schemaSource: json['schemaSource'] as String? ?? 'proto',
    );
  }

  static Map<String, dynamic> _tryDecodeObject(String raw) {
    if (raw.trim().isEmpty) {
      return {};
    }
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }
}

class GrpcResult {
  GrpcResult({
    required this.ok,
    this.code = 0,
    this.codeName = '',
    this.details = '',
    this.messages = const [],
    this.headers = const [],
    this.trailers = const [],
    this.elapsedMs = 0,
    this.error,
  });

  final bool ok;
  final int code;
  final String codeName;
  final String details;
  final List<Map<String, dynamic>> messages;
  final List<MapEntry<String, String>> headers;
  final List<MapEntry<String, String>> trailers;
  final int elapsedMs;
  final String? error;

  static const codeNames = {
    0: 'OK',
    1: 'CANCELLED',
    2: 'UNKNOWN',
    3: 'INVALID_ARGUMENT',
    4: 'DEADLINE_EXCEEDED',
    5: 'NOT_FOUND',
    6: 'ALREADY_EXISTS',
    7: 'PERMISSION_DENIED',
    8: 'RESOURCE_EXHAUSTED',
    9: 'FAILED_PRECONDITION',
    10: 'ABORTED',
    11: 'OUT_OF_RANGE',
    12: 'UNIMPLEMENTED',
    13: 'INTERNAL',
    14: 'UNAVAILABLE',
    15: 'DATA_LOSS',
    16: 'UNAUTHENTICATED',
  };

  String? _messagesTextCache;

  String get messagesText => _messagesTextCache ??= _buildMessagesText();

  String _buildMessagesText() {
    if (messages.length == 1) {
      return _encodePretty(messages.first);
    }
    return messages.map(_encodePretty).join('\n\n');
  }

  static String _encodePretty(Map<String, dynamic> message) =>
      JsonEncoder.withIndent('  ', _jsonFallback).convert(message);
}

Object? _jsonFallback(Object? object) {
  if (object is double && !object.isFinite) {
    return object.isNaN
        ? 'NaN'
        : (object.isNegative ? '-Infinity' : 'Infinity');
  }
  return object.toString();
}

String jsonEncodeGrpc(Object? value) => jsonEncode(value, toEncodable: _jsonFallback);

class GrpcRunner {
  Future<GrpcResult> run(
    GrpcCallConfig config,
    ProtoSchema? schema, {
    Map<String, String> metadata = const {},
    int timeoutSec = 30,
    bool Function()? isCancelled,
  }) async {
    final stopwatch = Stopwatch()..start();
    if (config.service.isEmpty || config.method.isEmpty) {
      return GrpcResult(
        ok: false,
        error: 'no grpc method selected, pick one via "选择方法"',
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }
    if (config.target.trim().isEmpty) {
      return GrpcResult(
        ok: false,
        error: 'grpc target is empty, enter host:port in the url bar',
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }
    if (config.clientStreaming) {
      return GrpcResult(
        ok: false,
        error: 'client-streaming methods are not supported yet',
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }
    GrpcTargetException target;
    try {
      target = GrpcTargetException.parse(config.target);
    } catch (e) {
      return GrpcResult(
        ok: false,
        error: '$e'.replaceFirst('FormatException: ', ''),
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }

    final Uint8List requestBytes;
    final outputType = schema != null &&
            schema.messages.containsKey(config.outputType)
        ? config.outputType
        : '';
    try {
      requestBytes = _encodeRequest(config, schema);
    } catch (e) {
      return GrpcResult(
        ok: false,
        error: 'encode request failed: '
            '${'$e'.replaceFirst('FormatException: ', '')}',
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }

    final channel = ClientChannel(
      target.host,
      port: target.port,
      options: ChannelOptions(
        credentials: target.secure
            ? const ChannelCredentials.secure()
            : const ChannelCredentials.insecure(),
      ),
    );
    final messages = <Map<String, dynamic>>[];
    final headers = <MapEntry<String, String>>[];
    final trailers = <MapEntry<String, String>>[];
    try {
      final method = ClientMethod<List<int>, List<int>>(
        config.path,
        (request) => request,
        (response) => response,
      );
      final call = channel.createCall(
        method,
        Stream.value(requestBytes),
        CallOptions(
          metadata: metadata,
          timeout: Duration(seconds: timeoutSec),
        ),
      );
      final headerSub = call.headers.then((value) {
        value.forEach((key, item) => headers.add(MapEntry(key, item)));
      }).catchError((Object _) {});
      final trailerSub = call.trailers.then((value) {
        value.forEach((key, item) => trailers.add(MapEntry(key, item)));
      }).catchError((Object _) {});

      Timer? cancelTimer;
      if (isCancelled != null) {
        cancelTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
          if (isCancelled()) {
            call.cancel();
          }
        });
      }
      Object? streamError;
      try {
        await for (final raw in call.response) {
          messages.add(_decodeResponse(
              Uint8List.fromList(raw), outputType, schema));
          if (!config.serverStreaming) {
            break;
          }
        }
      } catch (e) {
        streamError = e;
      } finally {
        cancelTimer?.cancel();
      }
      await Future.wait([headerSub, trailerSub]);
      if (streamError != null) {
        final e = streamError;
        if (e is GrpcError) {
          developer.log(
              'fail, gRPC 调用失败, path: ${config.path}, code: ${e.code}, message: ${e.message}');
          return GrpcResult(
            ok: false,
            code: e.code,
            codeName: GrpcResult.codeNames[e.code] ?? 'CODE_${e.code}',
            details: e.message ?? '',
            messages: messages,
            headers: headers,
            trailers: trailers,
            elapsedMs: stopwatch.elapsedMilliseconds,
          );
        }
        throw e;
      }
      developer.log(
          'done, gRPC 调用完成, path: ${config.path}, messages: ${messages.length}, cost: ${stopwatch.elapsedMilliseconds}ms');
      return GrpcResult(
        ok: true,
        codeName: 'OK',
        messages: messages,
        headers: headers,
        trailers: trailers,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } catch (e) {
      developer.log('fail, gRPC 连接失败, target: ${config.target}, err: $e');
      return GrpcResult(
        ok: false,
        error: '$e',
        messages: messages,
        headers: headers,
        trailers: trailers,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } finally {
      await channel.shutdown();
    }
  }

  Uint8List _encodeRequest(GrpcCallConfig config, ProtoSchema? schema) {
    final raw = config.messageJson.trim();
    if (schema != null && schema.messages.containsKey(config.inputType)) {
      final decoded = raw.isEmpty ? {} : jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('message must be a json object');
      }
      return encodeMessage(schema, config.inputType, decoded);
    }
    if (raw.isEmpty) {
      return Uint8List(0);
    }
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded.isEmpty) {
      return Uint8List(0);
    }
    throw const FormatException(
        'no schema for this method: import its .proto or use reflection first');
  }

  Map<String, dynamic> _decodeResponse(
      Uint8List bytes, String outputType, ProtoSchema? schema) {
    if (schema != null && outputType.isNotEmpty) {
      try {
        return decodeMessage(schema, outputType, bytes);
      } catch (e) {
        developer.log('hit, 响应按 schema 解码失败, 回退原始字段, err: $e');
      }
    }
    return _decodeUnknown(bytes);
  }

  static Map<String, dynamic> _decodeUnknown(Uint8List bytes) {
    final result = <String, dynamic>{};
    final reader = ProtoWireReader(bytes);
    while (reader.hasMore) {
      final tag = reader.readTag();
      final number = tag >> 3;
      final wireType = tag & 7;
      Object? value;
      switch (wireType) {
        case 0:
          value = reader.readVarint();
        case 1:
          value = reader.readFixed64();
        case 5:
          value = reader.readFixed32();
        case 2:
          final raw = reader.readBytes();
          value = _looksLikeUtf8(raw)
              ? utf8.decode(raw)
              : base64.encode(raw);
        default:
          reader.skip(wireType);
      }
      if (value != null) {
        final key = 'field_$number';
        if (result.containsKey(key)) {
          final existing = result[key];
          result[key] = [
            if (existing is List) ...existing else existing,
            value,
          ];
        } else {
          result[key] = value;
        }
      }
    }
    return result;
  }

  static bool _looksLikeUtf8(Uint8List bytes) {
    if (bytes.isEmpty) {
      return true;
    }
    try {
      final text = utf8.decode(bytes);
      for (final unit in text.codeUnits) {
        if (unit < 9 || (unit > 13 && unit < 32)) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}