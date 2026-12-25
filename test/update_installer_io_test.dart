import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/update/update_installer_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HttpServer server;

  setUp(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('postbaby_update_dl_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('下载停滞超过 idleTimeout 报错并删除半截文件', () async {
    server.listen((req) async {
      req.response.bufferOutput = false;
      req.response.add(List.filled(90, 7));
      await req.response.flush();
    });
    var received = 0;
    await expectLater(
      downloadUpdate('http://127.0.0.1:${server.port}/stall.zip', 'stall.zip',
          onProgress: (r, t) => received = r,
          isCancelled: () => false,
          idleTimeout: const Duration(milliseconds: 200)),
      throwsA(isA<HttpException>()),
    );
    expect(received, 90);
    expect(File('${tempDir.path}/stall.zip').existsSync(), isFalse);
  });

  test('完整下载不受 idleTimeout 影响', () async {
    server.listen((req) async {
      req.response.contentLength = 100;
      req.response.add(List.filled(100, 7));
      await req.response.close();
    });
    final path = await downloadUpdate(
        'http://127.0.0.1:${server.port}/ok.zip', 'ok.zip',
        onProgress: (r, t) {},
        isCancelled: () => false,
        idleTimeout: const Duration(milliseconds: 200));
    expect(File(path).lengthSync(), 100);
  });
}