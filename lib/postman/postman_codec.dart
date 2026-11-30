import 'dart:convert';
import 'dart:developer' as developer;

import 'package:uuid/uuid.dart';

import '../data/app_db.dart';

class PostmanImportResult {
  PostmanImportResult({
    required this.workspace,
    required this.collections,
    required this.requests,
    required this.environments,
    required this.skipped,
  });

  final Workspace workspace;
  final List<Collection> collections;
  final List<Request> requests;
  final List<Environment> environments;
  final List<String> skipped;
}

class PostmanCodec {
  static const _uuid = Uuid();

  static const collectionSchema =
      'https://schema.getpostman.com/json/collection/v2.1.0/collection.json';
  static const environmentSchema =
      'https://schema.postman.com/json/environment/v1.0.0/environment.json';

  static String _urlToString(dynamic url) {
    if (url == null) {
      return '';
    }
    if (url is String) {
      return url;
    }
    if (url is Map) {
      final raw = url['raw'];
      if (raw is String && raw.isNotEmpty) {
        return raw;
      }
      final protocol = url['protocol'] as String? ?? 'http';
      final hostParts = url['host'];
      final host = hostParts is List
          ? hostParts.join('.')
          : hostParts?.toString() ?? '';
      final port = url['port'];
      final pathParts = url['path'];
      final path = pathParts is List
          ? '/${pathParts.join('/')}'
          : pathParts?.toString() ?? '';
      final query = url['query'];
      var queryString = '';
      if (query is List && query.isNotEmpty) {
        queryString = '?${query.map((q) {
          final item = q as Map;
          return '${item['key'] ?? ''}=${item['value'] ?? ''}';
        }).join('&')}';
      }
      return '$protocol://$host${port == null || '$port'.isEmpty ? '' : ':$port'}$path$queryString';
    }
    return '';
  }

  static List<Map<String, dynamic>> _kvFromList(dynamic list) {
    if (list is! List) {
      return [];
    }
    return [
      for (final item in list.whereType<Map>())
        {
          'key': '${item['key'] ?? ''}',
          'value': '${item['value'] ?? ''}',
          'enabled': item['disabled'] != true,
          'description': '${item['description'] ?? ''}',
        },
    ];
  }

  static String _examplesFromItem(Map item, int now) {
    final responses = item['response'];
    if (responses is! List || responses.isEmpty) {
      return '[]';
    }
    final examples = <Map<String, dynamic>>[];
    for (final r in responses.whereType<Map>()) {
      if (examples.length >= RequestExample.maxPerRequest) {
        developer.log(
            'skip, 导入响应示例超过上限截断, item: ${item['name']}, total: ${responses.length}, max: ${RequestExample.maxPerRequest}');
        break;
      }
      examples.add(RequestExample(
        id: _uuid.v4(),
        name: '${r['name'] ?? item['name'] ?? ''}',
        status: num.tryParse('${r['code'] ?? 0}')?.toInt() ?? 0,
        statusText: '${r['status'] ?? ''}',
        headers: [
          for (final h in (r['header'] as List? ?? []).whereType<Map>())
            {'key': '${h['key'] ?? ''}', 'value': '${h['value'] ?? ''}'},
        ],
        body: '${r['body'] ?? ''}',
        createAt: now,
        updateAt: now,
      ).toJson());
    }
    developer.log(
        'done, 导入响应示例, item: ${item['name']}, count: ${examples.length}');
    return jsonEncode(examples);
  }

  static Request _requestFromItem(
      Map item, String collectionId, int now, int order,
      {List<String> folderPath = const []}) {
    final request = item['request'];
    String method = 'GET';
    String url = '';
    List<Map<String, dynamic>> headers = [];
    List<Map<String, dynamic>> params = [];
    String bodyMode = 'none';
    String body = '';
    String description = '';
    if (request is Map) {
      method = '${request['method'] ?? 'GET'}'.toUpperCase();
      url = _urlToString(request['url']);
      headers = _kvFromList(request['header']);
      final descriptionValue = request['description'];
      description = descriptionValue is String
          ? descriptionValue
          : descriptionValue is Map
              ? '${descriptionValue['content'] ?? ''}'
              : '';
      final urlMap = request['url'];
      if (urlMap is Map && urlMap['query'] is List) {
        params = _kvFromList(urlMap['query']);
      }
      final bodyMap = request['body'];
      if (bodyMap is Map) {
        final mode = bodyMap['mode'] as String? ?? 'none';
        switch (mode) {
          case 'raw':
            body = '${bodyMap['raw'] ?? ''}';
            final language = (bodyMap['options'] is Map
                    ? (bodyMap['options'] as Map)['raw']
                    : null) is Map
                ? ((bodyMap['options'] as Map)['raw'] as Map)['language']
                : null;
            bodyMode = language == 'json' ? 'json' : 'raw';
          case 'urlencoded':
            bodyMode = 'urlencoded';
            body = jsonEncode(_kvFromList(bodyMap['urlencoded']));
          case 'formdata':
            bodyMode = 'formdata';
            body = jsonEncode(_kvFromList(bodyMap['formdata']));
          default:
            bodyMode = 'none';
        }
      }
    } else if (request is String) {
      url = request;
    }
    if (params.isEmpty) {
      final uri = Uri.tryParse(url);
      if (uri != null && uri.queryParameters.isNotEmpty) {
        params = [
          for (final entry in uri.queryParameters.entries)
            {
              'key': entry.key,
              'value': entry.value,
              'enabled': true,
              'description': '',
            },
        ];
        url = uri.replace(query: '').toString();
        if (url.endsWith('?')) {
          url = url.substring(0, url.length - 1);
        }
      }
    }
    return Request(
      id: _uuid.v4(),
      collectionId: collectionId,
      name: '${item['name'] ?? url}',
      method: method,
      url: url,
      headers: jsonEncode(headers),
      params: jsonEncode(params),
      bodyMode: bodyMode,
      body: body,
      description: description,
      examples: _examplesFromItem(item, now),
      folderPath: jsonEncode(folderPath),
      sortKey: order,
      createAt: now,
      updateAt: now,
    );
  }

  static String _descriptionText(dynamic value) => value is String
      ? value
      : value is Map
          ? '${value['content'] ?? ''}'
          : '';

  static void _walkItems(
    List items,
    String collectionId,
    List<Request> requests,
    List<String> skipped,
    int now, [
    List<String> folderPath = const [],
    Map<String, String>? folderDocs,
  ]) {
    for (final item in items) {
      if (item is! Map) {
        continue;
      }
      final children = item['item'];
      if (children is List) {
        final path = [...folderPath, '${item['name'] ?? ''}'];
        final description = _descriptionText(item['description']);
        if (folderDocs != null && description.isNotEmpty) {
          folderDocs[FolderDocs.keyOf(path)] = description;
        }
        developer.log(
            'hit, Postman 文件夹保留层级, folder: ${path.join('/')}, children: ${children.length}, hasDescription: ${description.isNotEmpty}');
        _walkItems(
            children, collectionId, requests, skipped, now, path, folderDocs);
        continue;
      }
      if (item.containsKey('request')) {
        requests.add(_requestFromItem(
            item, collectionId, now, requests.length,
            folderPath: folderPath));
      } else {
        skipped.add('${item['name'] ?? 'unknown'}');
      }
    }
  }

  static PostmanImportResult? importCollection(
      Map<String, dynamic> json, int now) {
    final info = json['info'];
    if (info is! Map || json['item'] is! List) {
      developer.log('skip, 不是 Postman v2.x collection 结构');
      return null;
    }
    final workspaceId = _uuid.v4();
    final collectionId = _uuid.v4();
    final name = '${info['name'] ?? 'Imported'}';
    final descriptionValue = info['description'];
    final description = descriptionValue is String
        ? descriptionValue
        : descriptionValue is Map
            ? '${descriptionValue['content'] ?? ''}'
            : '';
    final requests = <Request>[];
    final skipped = <String>[];
    final folderDocs = <String, String>{};
    _walkItems(json['item'] as List, collectionId, requests, skipped, now,
        const [], folderDocs);
    final variables = json['variable'];
    final environments = <Environment>[];
    if (variables is List && variables.isNotEmpty) {
      environments.add(Environment(
        id: _uuid.v4(),
        workspaceId: workspaceId,
        name: 'Collection Variables',
        vars: jsonEncode([
          for (final v in variables.whereType<Map>())
            {
              'key': '${v['key'] ?? ''}',
              'value': '${v['value'] ?? ''}',
              'enabled': v['disabled'] != true,
              'description': '${v['description'] ?? ''}',
            },
        ]),
        sortKey: 0,
        createAt: now,
        updateAt: now,
      ));
    }
    developer.log(
        'done, Postman 集合解析完成, name: $name, requests: ${requests.length}, skipped: ${skipped.length}');
    return PostmanImportResult(
      workspace: Workspace(
          id: workspaceId,
          name: name,
          sortKey: now,
          createAt: now,
          updateAt: now),
      collections: [
        Collection(
          id: collectionId,
          workspaceId: workspaceId,
          name: name,
          description: description,
          folderDocs: FolderDocs.encode(folderDocs),
          sortKey: 0,
          createAt: now,
          updateAt: now,
        ),
      ],
      requests: requests,
      environments: environments,
      skipped: skipped,
    );
  }

  static Environment? importEnvironment(Map<String, dynamic> json,
      String workspaceId, int now) {
    final values = json['values'];
    if (values is! List || json['name'] == null) {
      developer.log('skip, 不是 Postman environment 结构');
      return null;
    }
    return Environment(
      id: _uuid.v4(),
      workspaceId: workspaceId,
      name: '${json['name']}',
      vars: jsonEncode([
        for (final v in values.whereType<Map>())
          {
            'key': '${v['key'] ?? ''}',
            'value': '${v['value'] ?? ''}',
            'enabled': v['enabled'] != false,
            'description': '${v['description'] ?? ''}',
          },
      ]),
      sortKey: now,
      createAt: now,
      updateAt: now,
    );
  }

  static Map<String, dynamic> exportCollection(
    Collection collection,
    List<Request> requests,
  ) {
    Map<String, dynamic> urlOf(Request r) {
      final uri = Uri.tryParse(r.url);
      final params = KvEntry.listFromJson(r.params);
      final enabledParams = params.where((p) => p.enabled).toList();
      var raw = r.url;
      if (uri != null && enabledParams.isNotEmpty) {
        final merged = <String, List<String>>{
          for (final e in uri.queryParametersAll.entries) e.key: [...e.value],
        };
        for (final param in enabledParams) {
          merged.putIfAbsent(param.key, () => []).add(param.value);
        }
        raw = uri.replace(queryParameters: merged).toString();
      }
      final parsed = Uri.tryParse(raw);
      return {
        'raw': raw,
        if (parsed != null && parsed.hasScheme) 'protocol': parsed.scheme,
        if (parsed != null)
          'host': parsed.host.split('.'),
        if (parsed != null && parsed.hasPort) 'port': '${parsed.port}',
        if (parsed != null && parsed.path.isNotEmpty)
          'path': parsed.pathSegments,
        if (enabledParams.isNotEmpty)
          'query': [
            for (final param in enabledParams)
              {
                'key': param.key,
                'value': param.value,
                if (param.description.isNotEmpty)
                  'description': param.description,
              },
          ],
      };
    }

    Map<String, dynamic>? bodyOf(Request r) {
      switch (r.bodyMode) {
        case 'json':
          return {
            'mode': 'raw',
            'raw': r.body,
            'options': {
              'raw': {'language': 'json'},
            },
          };
        case 'raw':
          return {'mode': 'raw', 'raw': r.body};
        case 'grpc':
          return {
            'mode': 'raw',
            'raw': r.body,
            'options': {
              'raw': {'language': 'json'},
            },
          };
        case 'urlencoded':
          return {
            'mode': 'urlencoded',
            'urlencoded': [
              for (final entry in KvEntry.listFromJson(r.body))
                {
                  'key': entry.key,
                  'value': entry.value,
                  if (!entry.enabled) 'disabled': true,
                },
            ],
          };
        case 'formdata':
          return {
            'mode': 'formdata',
            'formdata': [
              for (final entry in KvEntry.listFromJson(r.body))
                {
                  'key': entry.key,
                  'value': entry.value,
                  'type': 'text',
                  if (!entry.enabled) 'disabled': true,
                },
            ],
          };
        default:
          return null;
      }
    }

    final sorted = [...requests]
      ..sort((a, b) => (a.sortKey ?? 0).compareTo(b.sortKey ?? 0));
    final folderDocs = FolderDocs.decode(collection.folderDocs);
    final rootItems = <Map<String, dynamic>>[];
    final folderNodes = <String, Map<String, dynamic>>{};
    List<Map<String, dynamic>> itemsFor(List<String> path) {
      if (path.isEmpty) {
        return rootItems;
      }
      final key = jsonEncode(path);
      final existing = folderNodes[key];
      if (existing != null) {
        return (existing['item'] as List).cast<Map<String, dynamic>>();
      }
      final description = folderDocs[FolderDocs.keyOf(path)] ?? '';
      final node = <String, dynamic>{
        'name': path.last,
        if (description.isNotEmpty) 'description': description,
        'item': <Map<String, dynamic>>[],
      };
      folderNodes[key] = node;
      itemsFor(path.sublist(0, path.length - 1)).add(node);
      return (node['item'] as List).cast<Map<String, dynamic>>();
    }

    for (final r in sorted) {
      final path = KvEntry.decodeFolderPath(r.folderPath);
      itemsFor(path).add({
        'name': r.name,
        'request': {
          'method': r.method,
          'header': [
            for (final entry in KvEntry.listFromJson(r.headers))
              {
                'key': entry.key,
                'value': entry.value,
                if (!entry.enabled) 'disabled': true,
                if (entry.description.isNotEmpty)
                  'description': entry.description,
              },
          ],
          'url': urlOf(r),
          if (bodyOf(r) != null) 'body': bodyOf(r),
          if (r.description.isNotEmpty) 'description': r.description,
        },
        'response': [
          for (final e in RequestExample.listFromJson(r.examples))
            {
              'name': e.name,
              'code': e.status,
              if (e.statusText.isNotEmpty) 'status': e.statusText,
              'header': e.headers,
              'body': e.body,
            },
        ],
      });
    }
    return {
      'info': {
        '_postman_id': collection.id,
        'name': collection.name,
        if (collection.description.isNotEmpty)
          'description': collection.description,
        'schema': collectionSchema,
      },
      'item': rootItems,
    };
  }

  static Map<String, dynamic> exportEnvironment(Environment env) => {
        'id': env.id,
        'name': env.name,
        'values': [
          for (final entry in KvEntry.listFromJson(env.vars))
            {
              'key': entry.key,
              'value': entry.value,
              'enabled': entry.enabled,
              if (entry.description.isNotEmpty)
                'description': entry.description,
              'type': entry.secret ? 'secret' : 'default',
            },
        ],
        '_postman_variable_scope': 'environment',
        '_postman_exported_using': 'postBaby',
      };
}