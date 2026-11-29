import 'update_apply.dart';

String get updatePlatform => 'unknown';

bool get canInstallInApp => false;

Future<String?> existingDownloadPath(String fileName, int expectedSize) async =>
    null;

Future<String> downloadUpdate(String url, String fileName,
    {required void Function(int received, int total) onProgress,
    required bool Function() isCancelled}) async {
  throw UnsupportedError('当前平台不支持下载更新');
}

Future<PendingUpdate> prepareUpdate(String packagePath, String version) async {
  throw UnsupportedError('当前平台不支持应用内更新');
}