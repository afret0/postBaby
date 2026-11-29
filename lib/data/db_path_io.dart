import 'dart:developer' as developer;
import 'dart:io';

import 'package:path_provider/path_provider.dart';

const macSandboxBundleId = 'com.afret0.postbaby';

Future<String> resolveNativeDatabasePath(String name) async {
  final docs = await getApplicationDocumentsDirectory();
  final newPath = '${docs.path}/$name.sqlite';
  if (Platform.isMacOS) {
    final home = Platform.environment['HOME'];
    if (home != null) {
      final legacyPath =
          '$home/Library/Containers/$macSandboxBundleId/Data/Documents/$name.sqlite';
      await migrateLegacySandboxDb(legacyPath: legacyPath, newPath: newPath);
    }
  }
  return newPath;
}

Future<bool> migrateLegacySandboxDb({
  required String legacyPath,
  required String newPath,
}) async {
  final legacy = File(legacyPath);
  if (!legacy.existsSync()) {
    return false;
  }
  if (File(newPath).existsSync()) {
    developer.log('skip, 新位置已有库不迁移, new: $newPath');
    return false;
  }
  await legacy.copy(newPath);
  for (final suffix in ['-wal', '-shm', '-journal']) {
    final side = File('$legacyPath$suffix');
    if (side.existsSync()) {
      await side.copy('$newPath$suffix');
    }
  }
  developer.log('done, 沙盒旧库已迁移到新位置, legacy: $legacyPath, new: $newPath');
  return true;
}