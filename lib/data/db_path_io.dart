import 'dart:developer' as developer;
import 'dart:io';

import 'package:path_provider/path_provider.dart';

const macSandboxBundleId = 'com.afret0.postbaby';

Future<String> resolveNativeDatabasePath(String name) async {
  if (Platform.isMacOS) {
    final support = await getApplicationSupportDirectory();
    final home = Platform.environment['HOME'];
    if (home != null) {
      return resolveMacDbPath(
          name: name, supportDir: support.path, home: home);
    }
    return '${support.path}/$name.sqlite';
  }
  final docs = await getApplicationDocumentsDirectory();
  return '${docs.path}/$name.sqlite';
}

Future<String> resolveMacDbPath({
  required String name,
  required String supportDir,
  required String home,
}) async {
  final newPath = '$supportDir/$name.sqlite';
  for (final legacyPath in [
    '$home/Documents/$name.sqlite',
    '$home/Library/Containers/$macSandboxBundleId/Data/Documents/$name.sqlite',
  ]) {
    if (await migrateLegacyDb(legacyPath: legacyPath, newPath: newPath)) {
      break;
    }
  }
  return newPath;
}

Future<bool> migrateLegacyDb({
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
  developer.log('done, 旧库已迁移到新位置, legacy: $legacyPath, new: $newPath');
  return true;
}