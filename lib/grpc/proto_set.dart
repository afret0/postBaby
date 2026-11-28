import 'dart:convert';
import 'dart:developer' as developer;

import '../data/app_db.dart';
import 'proto_parser.dart';
import 'proto_schema.dart';

class ProtoSetStore {
  static Future<List<ProtoFileEntry>> files(AppDb db, String workspaceId) async {
    final raw = await db.setting('${AppDb.grpcProtoSetKeyPrefix}$workspaceId');
    if (raw.isEmpty) {
      return [];
    }
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final item in list)
          ProtoFileEntry(
            item['name'] as String? ?? '',
            item['content'] as String? ?? '',
          ),
      ];
    } catch (_) {
      developer.log('hit, proto 文件集缓存损坏, 忽略, workspaceId: $workspaceId');
      return [];
    }
  }

  static Future<void> saveFiles(
          AppDb db, String workspaceId, List<ProtoFileEntry> files) =>
      db.setSetting(
        '${AppDb.grpcProtoSetKeyPrefix}$workspaceId',
        jsonEncode([
          for (final file in files)
            {'name': file.name, 'content': file.content},
        ]),
      );

  static Future<ProtoSchema?> parseWorkspaceSchema(
      AppDb db, String workspaceId) async {
    final entries = await files(db, workspaceId);
    if (entries.isEmpty) {
      return null;
    }
    return parseProtoFiles(entries);
  }

  static Future<List<ProtoMethod>> reflectedMethods(
      AppDb db, String target) async {
    final raw = await db.setting(AppDb.grpcReflectMethodsKey);
    if (raw.isEmpty) {
      return [];
    }
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final entry = json[target] as Map<String, dynamic>?;
      if (entry == null) {
        return [];
      }
      return ProtoSchema.methodsFromJson(jsonEncode(entry));
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveReflectedMethods(
      AppDb db, String target, List<ProtoMethod> methods) async {
    final raw = await db.setting(AppDb.grpcReflectMethodsKey);
    Map<String, dynamic> json = {};
    if (raw.isNotEmpty) {
      try {
        json = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {
        json = {};
      }
    }
    json[target] = {
      'at': DateTime.now().millisecondsSinceEpoch,
      'methods': [for (final m in methods) m.toJson()],
    };
    await db.setSetting(AppDb.grpcReflectMethodsKey, jsonEncode(json));
  }

  static Future<String> lastTarget(AppDb db, String workspaceId) =>
      db.setting('${AppDb.grpcTargetKeyPrefix}$workspaceId');

  static Future<void> saveLastTarget(
          AppDb db, String workspaceId, String target) =>
      db.setSetting('${AppDb.grpcTargetKeyPrefix}$workspaceId', target);
}