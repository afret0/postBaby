import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import 'proto_schema.dart';
import 'proto_wire.dart';

class GrpcTargetException {
  GrpcTargetException(this.host, this.port, this.secure);

  final String host;
  final int port;
  final bool secure;

  static GrpcTargetException parse(String raw) {
    var text = raw.trim();
    var secure = false;
    if (text.startsWith('grpcs://')) {
      secure = true;
      text = text.substring(8);
    } else if (text.startsWith('grpc://')) {
      text = text.substring(7);
    } else if (text.startsWith('https://')) {
      secure = true;
      text = text.substring(8);
    } else if (text.startsWith('http://')) {
      text = text.substring(7);
    }
    final slash = text.indexOf('/');
    if (slash >= 0) {
      text = text.substring(0, slash);
    }
    if (text.isEmpty) {
      throw const FormatException('grpc target is empty');
    }
    final colon = text.lastIndexOf(':');
    if (colon > 0 && text.indexOf(']') < colon) {
      final port = int.tryParse(text.substring(colon + 1));
      if (port == null || port <= 0 || port > 65535) {
        throw FormatException('invalid grpc port in "$raw"');
      }
      return GrpcTargetException(text.substring(0, colon), port, secure);
    }
    return GrpcTargetException(text, secure ? 443 : 80, secure);
  }
}

Uint8List reflectionRequestBytes({
  String listServices = '',
  String fileContainingSymbol = '',
  String fileByFilename = '',
}) {
  final writer = ProtoWireWriter();
  if (listServices.isNotEmpty) {
    writer.writeTag(7, 2);
    writer.writeString(listServices);
  }
  if (fileContainingSymbol.isNotEmpty) {
    writer.writeTag(4, 2);
    writer.writeString(fileContainingSymbol);
  }
  if (fileByFilename.isNotEmpty) {
    writer.writeTag(3, 2);
    writer.writeString(fileByFilename);
  }
  return writer.toBytes();
}

class ReflectionResponse {
  final List<String> services = [];
  final List<Uint8List> fileDescriptors = [];
  int errorCode = 0;
  String errorMessage = '';
}

ReflectionResponse parseReflectionResponse(Uint8List bytes) {
  final result = ReflectionResponse();
  final reader = ProtoWireReader(bytes);
  while (reader.hasMore) {
    final tag = reader.readTag();
    switch (tag >> 3) {
      case 4:
        final inner = ProtoWireReader(reader.readBytes());
        while (inner.hasMore) {
          final innerTag = inner.readTag();
          if (innerTag >> 3 == 1) {
            result.fileDescriptors.add(inner.readBytes());
          } else {
            inner.skip(innerTag & 7);
          }
        }
      case 6:
        final inner = ProtoWireReader(reader.readBytes());
        while (inner.hasMore) {
          final innerTag = inner.readTag();
          if (innerTag >> 3 == 1) {
            final service = ProtoWireReader(inner.readBytes());
            while (service.hasMore) {
              final serviceTag = service.readTag();
              if (serviceTag >> 3 == 1) {
                result.services.add(service.readString());
              } else {
                service.skip(serviceTag & 7);
              }
            }
          } else {
            inner.skip(innerTag & 7);
          }
        }
      case 7:
        final inner = ProtoWireReader(reader.readBytes());
        while (inner.hasMore) {
          final innerTag = inner.readTag();
          switch (innerTag >> 3) {
            case 1:
              result.errorCode = inner.readVarint();
            case 2:
              result.errorMessage = inner.readString();
            default:
              inner.skip(innerTag & 7);
          }
        }
      default:
        reader.skip(tag & 7);
    }
  }
  return result;
}

List<String> fileDescriptorDependencies(Uint8List bytes) {
  final deps = <String>[];
  final reader = ProtoWireReader(bytes);
  while (reader.hasMore) {
    final tag = reader.readTag();
    if (tag >> 3 == 3) {
      deps.add(reader.readString());
    } else {
      reader.skip(tag & 7);
    }
  }
  return deps;
}

String fileDescriptorName(Uint8List bytes) {
  final reader = ProtoWireReader(bytes);
  while (reader.hasMore) {
    final tag = reader.readTag();
    if (tag >> 3 == 1) {
      return reader.readString();
    }
    reader.skip(tag & 7);
  }
  return '';
}

Future<ProtoSchema> reflectSchema(
  String target, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final parsed = GrpcTargetException.parse(target);
  for (final servicePath in [
    '/grpc.reflection.v1alpha.ServerReflection/ServerReflectionInfo',
    '/grpc.reflection.v1.ServerReflection/ServerReflectionInfo',
  ]) {
    try {
      final schema = await _reflectVia(parsed, servicePath, timeout);
      developer.log(
          'done, gRPC 反射完成, target: $target, services: ${schema.services.length}, methods: ${schema.allMethods.length}');
      return schema;
    } on GrpcError catch (e) {
      if (e.code == StatusCode.unimplemented &&
          servicePath.contains('v1alpha')) {
        developer.log('hit, 服务端不支持 v1alpha 反射, 改用 v1');
        continue;
      }
      developer.log('fail, gRPC 反射失败, target: $target, path: $servicePath, err: $e');
      rethrow;
    }
  }
  throw GrpcError.unimplemented('server reflection is not enabled');
}

Future<ProtoSchema> _reflectVia(GrpcTargetException target, String servicePath,
    Duration timeout) async {
  final channel = ClientChannel(
    target.host,
    port: target.port,
    options: ChannelOptions(
      credentials: target.secure
          ? const ChannelCredentials.secure()
          : const ChannelCredentials.insecure(),
    ),
  );
  final schema = ProtoSchema();
  try {
    final method = ClientMethod<List<int>, List<int>>(
      servicePath,
      (request) => request,
      (response) => response,
    );
    final requests = StreamController<List<int>>();
    final call = channel.createCall(
      method,
      requests.stream,
      CallOptions(timeout: timeout),
    );
    final fetched = <String>{};
    var pending = 0;
    Object? streamError;
    final done = Completer<void>();

    void send(List<int> bytes) {
      pending++;
      requests.add(bytes);
    }

    void maybeFinish() {
      if (pending == 0 && !done.isCompleted) {
        requests.close();
        done.complete();
      }
    }

    final subscription = call.response.listen(
      (raw) {
        final response =
            parseReflectionResponse(Uint8List.fromList(raw));
        pending--;
        if (response.errorCode != 0) {
          developer.log(
              'skip, 反射子请求被拒绝, code: ${response.errorCode}, message: ${response.errorMessage}');
          maybeFinish();
          return;
        }
        for (final name in response.services) {
          if (name.startsWith('grpc.reflection.')) {
            continue;
          }
          send(reflectionRequestBytes(fileContainingSymbol: name));
        }
        for (final descriptor in response.fileDescriptors) {
          final name = fileDescriptorName(descriptor);
          if (name.isNotEmpty && !fetched.add(name)) {
            continue;
          }
          decodeFileDescriptor(schema, descriptor);
          for (final dep in fileDescriptorDependencies(descriptor)) {
            if (dep.startsWith('google/protobuf/') || fetched.contains(dep)) {
              continue;
            }
            fetched.add(dep);
            send(reflectionRequestBytes(fileByFilename: dep));
          }
        }
        maybeFinish();
      },
      onError: (Object e) {
        streamError = e;
        if (!done.isCompleted) {
          done.complete();
        }
      },
      onDone: () {
        if (!done.isCompleted) {
          done.complete();
        }
      },
      cancelOnError: true,
    );

    send(reflectionRequestBytes(listServices: '*'));
    try {
      await done.future;
    } finally {
      await subscription.cancel();
      if (!requests.isClosed) {
        await requests.close();
      }
    }
    if (streamError != null) {
      throw streamError!;
    }
    resolveSchemaReferences(schema);
    return schema;
  } finally {
    await channel.shutdown();
  }
}