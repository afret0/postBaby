import 'dart:convert';

import '../data/app_db.dart';
import '../http/variable_resolver.dart';

class SnippetUrlParts {
  const SnippetUrlParts({
    required this.scheme,
    required this.host,
    required this.port,
    required this.pathAndQuery,
  });

  final String scheme;
  final String host;
  final String port;
  final String pathAndQuery;

  String get hostWithPort => port.isEmpty ? host : '$host:$port';
}

SnippetUrlParts splitSnippetUrl(String url) {
  var rest = url.trim();
  var scheme = 'https';
  final schemeMatch =
      RegExp(r'^(https?)://', caseSensitive: false).firstMatch(rest);
  if (schemeMatch != null) {
    scheme = schemeMatch.group(1)!.toLowerCase();
    rest = rest.substring(schemeMatch.end);
  }
  final slash = rest.indexOf('/');
  final authority = slash < 0 ? rest : rest.substring(0, slash);
  final path = slash < 0 ? '/' : rest.substring(slash);
  var host = authority;
  var port = '';
  final colon = authority.lastIndexOf(':');
  if (colon >= 0 &&
      RegExp(r'^\d+$').hasMatch(authority.substring(colon + 1))) {
    host = authority.substring(0, colon);
    port = authority.substring(colon + 1);
  }
  return SnippetUrlParts(
      scheme: scheme, host: host, port: port, pathAndQuery: path);
}

class SnippetInput {
  const SnippetInput({
    required this.method,
    required this.url,
    required this.headers,
    required this.bodyMode,
    required this.bodyText,
    required this.bodyIsJson,
    required this.form,
  });

  final String method;
  final String url;
  final List<MapEntry<String, String>> headers;
  final String bodyMode;
  final String bodyText;
  final bool bodyIsJson;
  final List<MapEntry<String, String>> form;

  bool get hasPayload => bodyMode == 'urlencoded' || bodyMode == 'formdata'
      ? form.isNotEmpty
      : bodyText.isNotEmpty;

  String get formEncoded => form.map((e) => '${e.key}=${e.value}').join('&');

  String? headerValue(String name) {
    for (final entry in headers) {
      if (entry.key.toLowerCase() == name.toLowerCase()) {
        return entry.value;
      }
    }
    return null;
  }

  factory SnippetInput.fromRequest(Request request,
      {Map<String, String> vars = const {}}) {
    final resolver = VarResolver(vars);
    String resolve(String text) => resolver.resolve(text).text;
    var url = resolve(request.url.trim());
    final query = [
      for (final entry in KvEntry.listFromJson(request.params))
        if (entry.enabled && entry.key.isNotEmpty)
          '${resolve(entry.key)}=${resolve(entry.value)}',
    ];
    if (query.isNotEmpty) {
      url += (url.contains('?') ? '&' : '?') + query.join('&');
    }
    final headers = [
      for (final entry in KvEntry.listFromJson(request.headers))
        if (entry.enabled && entry.key.trim().isNotEmpty)
          MapEntry(resolve(entry.key.trim()), resolve(entry.value)),
    ];
    var bodyMode = request.bodyMode;
    var bodyText = '';
    var bodyIsJson = false;
    var form = <MapEntry<String, String>>[];
    switch (bodyMode) {
      case 'json':
        bodyText = resolve(request.body);
        try {
          final decoded = jsonDecode(bodyText);
          bodyText = const JsonEncoder.withIndent('  ').convert(decoded);
          bodyIsJson = true;
        } catch (_) {
          bodyIsJson = false;
        }
      case 'raw':
        bodyText = resolve(request.body);
      case 'urlencoded':
      case 'formdata':
        form = [
          for (final entry in KvEntry.listFromJson(request.body))
            if (entry.enabled && entry.key.isNotEmpty)
              MapEntry(resolve(entry.key), resolve(entry.value)),
        ];
      default:
        bodyMode = 'none';
    }
    final hasContentType =
        headers.any((h) => h.key.toLowerCase() == 'content-type');
    if (!hasContentType) {
      if (bodyMode == 'json' && bodyText.isNotEmpty) {
        headers.add(const MapEntry('Content-Type', 'application/json'));
      } else if (bodyMode == 'raw' && bodyText.isNotEmpty) {
        headers
            .add(const MapEntry('Content-Type', 'text/plain; charset=utf-8'));
      } else if (bodyMode == 'urlencoded' && form.isNotEmpty) {
        headers.add(const MapEntry(
            'Content-Type', 'application/x-www-form-urlencoded'));
      }
    }
    return SnippetInput(
      method: request.method.toUpperCase(),
      url: url,
      headers: headers,
      bodyMode: bodyMode,
      bodyText: bodyText,
      bodyIsJson: bodyIsJson,
      form: form,
    );
  }
}

String shellQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

String _psQuote(String value) => "'${value.replaceAll("'", "''")}'";

String _dq(String value) => '"${value
    .replaceAll(r'\', r'\\')
    .replaceAll('"', r'\"')
    .replaceAll('\n', r'\n')
    .replaceAll('\r', r'\r')
    .replaceAll('\t', r'\t')}"';

String _sq(String value) => "'${value
    .replaceAll(r'\', r'\\')
    .replaceAll("'", r"\'")
    .replaceAll('\n', r'\n')
    .replaceAll('\r', r'\r')
    .replaceAll('\t', r'\t')}'";

String _jsString(SnippetInput input) => input.bodyIsJson
    ? 'JSON.stringify(${input.bodyText})'
    : _dq(input.bodyText);

String _curl(SnippetInput input) {
  final head = <String>['curl'];
  if (input.method == 'HEAD') {
    head.add('--head');
  } else if (input.method != 'GET' || input.hasPayload) {
    if (!(input.method == 'POST' && input.hasPayload)) {
      head.add('--request ${input.method}');
    }
  }
  head.add('--location ${shellQuote(input.url)}');
  final lines = <String>[head.join(' ')];
  for (final header in input.headers) {
    lines.add('--header ${shellQuote('${header.key}: ${header.value}')}');
  }
  if (input.bodyMode == 'formdata') {
    for (final entry in input.form) {
      lines.add('--form ${shellQuote('${entry.key}="${entry.value}"')}');
    }
  } else if (input.bodyMode == 'urlencoded') {
    for (final entry in input.form) {
      lines.add('--data-urlencode ${shellQuote('${entry.key}=${entry.value}')}');
    }
  } else if (input.bodyText.isNotEmpty) {
    final flag = input.bodyMode == 'json' ? '--data' : '--data-raw';
    lines.add('$flag ${shellQuote(input.bodyText)}');
  }
  return lines.join(' \\\n');
}

String _httpRaw(SnippetInput input) {
  final parts = splitSnippetUrl(input.url);
  final buffer = StringBuffer()
    ..writeln('${input.method} ${parts.pathAndQuery} HTTP/1.1');
  final hostHeader = input.headerValue('Host');
  buffer.writeln('Host: ${hostHeader ?? parts.hostWithPort}');
  for (final header in input.headers) {
    if (header.key.toLowerCase() == 'host') {
      continue;
    }
    buffer.writeln('${header.key}: ${header.value}');
  }
  if (input.bodyMode == 'formdata' &&
      input.headerValue('Content-Type') == null) {
    buffer.writeln(
        'Content-Type: multipart/form-data; boundary=----postBabyBoundary');
  }
  buffer.writeln();
  if (input.bodyMode == 'formdata') {
    const boundary = '----postBabyBoundary';
    for (final entry in input.form) {
      buffer
        ..writeln('--$boundary')
        ..writeln('Content-Disposition: form-data; name="${entry.key}"')
        ..writeln()
        ..writeln(entry.value);
    }
    buffer.writeln('--$boundary--');
  } else if (input.bodyMode == 'urlencoded') {
    buffer.write(input.formEncoded);
  } else {
    buffer.write(input.bodyText);
  }
  return buffer.toString();
}

String _wget(SnippetInput input) {
  final lines = <String>[
    'wget --no-check-certificate --quiet',
    '--method ${input.method}',
    '--timeout=0',
  ];
  for (final header in input.headers) {
    lines.add('--header ${shellQuote('${header.key}: ${header.value}')}');
  }
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    lines.add('--body-data ${shellQuote(input.formEncoded)}');
  } else if (input.bodyText.isNotEmpty) {
    lines.add('--body-data ${shellQuote(input.bodyText)}');
  }
  lines.add(shellQuote(input.url));
  return lines.join(' \\\n');
}

String _httpie(SnippetInput input) {
  final headerArgs = [
    for (final header in input.headers)
      '${shellQuote(header.key)}:${shellQuote(header.value)}',
  ];
  final target =
      'http --follow --timeout 3600 ${input.method} ${shellQuote(input.url)}';
  if (input.bodyMode == 'urlencoded' || input.bodyMode == 'formdata') {
    final fields = [
      for (final entry in input.form)
        '${shellQuote(entry.key)}=${shellQuote(entry.value)}',
    ];
    return (['$target --form', ...headerArgs, ...fields]).join(' \\\n');
  }
  if (input.bodyText.isNotEmpty) {
    return ([
      "printf '%s' ${shellQuote(input.bodyText)} | $target",
      ...headerArgs,
    ]).join(' \\\n');
  }
  return ([target, ...headerArgs]).join(' \\\n');
}

String _powershell(SnippetInput input) {
  final buffer = StringBuffer();
  if (input.headers.isNotEmpty) {
    buffer.writeln(
        '\$headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]"');
    for (final header in input.headers) {
      buffer.writeln(
          '\$headers.Add("${header.key.replaceAll('"', '`"')}", "${header.value.replaceAll('"', '`"')}")');
    }
  }
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    buffer.writeln('\$body = @{');
    for (final entry in input.form) {
      buffer.writeln(
          "  '${entry.key.replaceAll("'", "''")}' = '${entry.value.replaceAll("'", "''")}'");
    }
    buffer.writeln('}');
  } else if (input.bodyText.isNotEmpty) {
    buffer
      ..writeln("\$body = @'")
      ..writeln(input.bodyText)
      ..writeln("'@");
  }
  final args = <String>[
    'Invoke-RestMethod ${_psQuote(input.url)}',
    "-Method '${input.method}'",
    if (input.headers.isNotEmpty) '-Headers \$headers',
    if (input.hasPayload) '-Body \$body',
  ];
  buffer
    ..writeln('\$response = ${args.join(' ')}')
    ..write('\$response | ConvertTo-Json');
  return buffer.toString();
}

String _jsFetch(SnippetInput input) {
  final buffer = StringBuffer();
  final nonCtHeaders = input.bodyMode == 'formdata'
      ? input.headers
          .where((h) => h.key.toLowerCase() != 'content-type')
          .toList()
      : input.headers;
  if (nonCtHeaders.isNotEmpty) {
    buffer.writeln('const myHeaders = new Headers();');
    for (final header in nonCtHeaders) {
      buffer
          .writeln('myHeaders.append(${_dq(header.key)}, ${_dq(header.value)});');
    }
    buffer.writeln();
  }
  String? bodyVar;
  if (input.bodyMode == 'formdata') {
    buffer.writeln('const formdata = new FormData();');
    for (final entry in input.form) {
      buffer.writeln('formdata.append(${_dq(entry.key)}, ${_dq(entry.value)});');
    }
    bodyVar = 'formdata';
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('const urlencoded = new URLSearchParams();');
    for (final entry in input.form) {
      buffer
          .writeln('urlencoded.append(${_dq(entry.key)}, ${_dq(entry.value)});');
    }
    bodyVar = 'urlencoded';
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('const raw = ${_jsString(input)};');
    bodyVar = 'raw';
  }
  if (bodyVar != null) {
    buffer.writeln();
  }
  buffer
    ..writeln('const requestOptions = {')
    ..writeln('  method: ${_dq(input.method)},');
  if (nonCtHeaders.isNotEmpty) {
    buffer.writeln('  headers: myHeaders,');
  }
  if (bodyVar != null) {
    buffer.writeln('  body: $bodyVar,');
  }
  buffer
    ..writeln("  redirect: 'follow'")
    ..writeln('};')
    ..writeln()
    ..writeln('fetch(${_dq(input.url)}, requestOptions)')
    ..writeln('  .then((response) => response.text())')
    ..writeln('  .then((result) => console.log(result))')
    ..write('  .catch((error) => console.error(error));');
  return buffer.toString();
}

String _jsXhr(SnippetInput input) {
  final buffer = StringBuffer();
  String? dataVar;
  if (input.bodyMode == 'formdata') {
    buffer.writeln('var data = new FormData();');
    for (final entry in input.form) {
      buffer.writeln('data.append(${_dq(entry.key)}, ${_dq(entry.value)});');
    }
    dataVar = 'data';
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('var data = new URLSearchParams();');
    for (final entry in input.form) {
      buffer.writeln('data.append(${_dq(entry.key)}, ${_dq(entry.value)});');
    }
    dataVar = 'data';
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('var data = ${_jsString(input)};');
    dataVar = 'data';
  }
  if (dataVar != null) {
    buffer.writeln();
  }
  buffer
    ..writeln('var xhr = new XMLHttpRequest();')
    ..writeln('xhr.withCredentials = true;')
    ..writeln()
    ..writeln("xhr.addEventListener('readystatechange', function () {")
    ..writeln('  if (this.readyState === 4) {')
    ..writeln('    console.log(this.responseText);')
    ..writeln('  }')
    ..writeln('});')
    ..writeln()
    ..writeln('xhr.open(${_dq(input.method)}, ${_dq(input.url)});');
  for (final header in input.headers) {
    if (input.bodyMode == 'formdata' &&
        header.key.toLowerCase() == 'content-type') {
      continue;
    }
    buffer
        .writeln('xhr.setRequestHeader(${_dq(header.key)}, ${_dq(header.value)});');
  }
  buffer.write('xhr.send(${dataVar ?? ''});');
  return buffer.toString();
}

String _jquery(SnippetInput input) {
  final buffer = StringBuffer();
  String? dataExpr;
  if (input.bodyMode == 'formdata') {
    buffer.writeln('var form = new FormData();');
    for (final entry in input.form) {
      buffer.writeln('form.append(${_dq(entry.key)}, ${_dq(entry.value)});');
    }
    buffer.writeln();
    dataExpr = 'form';
  } else if (input.bodyMode == 'urlencoded') {
    dataExpr =
        '{ ${input.form.map((e) => '${_dq(e.key)}: ${_dq(e.value)}').join(', ')} }';
  } else if (input.bodyText.isNotEmpty) {
    dataExpr = _jsString(input);
  }
  buffer
    ..writeln('var settings = {')
    ..writeln('  "url": ${_dq(input.url)},')
    ..writeln('  "method": ${_dq(input.method)},')
    ..writeln('  "timeout": 0,');
  if (input.headers.isNotEmpty) {
    buffer.writeln('  "headers": {');
    for (var i = 0; i < input.headers.length; i++) {
      final header = input.headers[i];
      buffer.writeln(
          '    ${_dq(header.key)}: ${_dq(header.value)}${i == input.headers.length - 1 ? '' : ','}');
    }
    buffer.writeln('  },');
  }
  if (input.bodyMode == 'formdata') {
    buffer
      ..writeln('  "processData": false,')
      ..writeln('  "mimeType": "multipart/form-data",')
      ..writeln('  "contentType": false,');
  }
  if (dataExpr != null) {
    buffer.writeln('  "data": $dataExpr');
  }
  buffer
    ..writeln('};')
    ..writeln()
    ..write(
        '\$.ajax(settings).done(function (response) {\n  console.log(response);\n});');
  return buffer.toString();
}

String _nodeAxios(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln("const axios = require('axios');")
    ..writeln();
  String? dataVar;
  if (input.bodyMode == 'formdata') {
    buffer.writeln('let data = new FormData();');
    for (final entry in input.form) {
      buffer.writeln('data.append(${_sq(entry.key)}, ${_sq(entry.value)});');
    }
    dataVar = 'data';
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('let data = new URLSearchParams({');
    for (final entry in input.form) {
      buffer.writeln('  ${_sq(entry.key)}: ${_sq(entry.value)},');
    }
    buffer.writeln('}).toString();');
    dataVar = 'data';
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('let data = ${_jsString(input)};');
    dataVar = 'data';
  }
  if (dataVar != null) {
    buffer.writeln();
  }
  buffer
    ..writeln('let config = {')
    ..writeln('  method: ${_sq(input.method.toLowerCase())},')
    ..writeln('  maxBodyLength: Infinity,')
    ..writeln('  url: ${_sq(input.url)},');
  if (input.headers.isNotEmpty) {
    buffer.writeln('  headers: {');
    for (var i = 0; i < input.headers.length; i++) {
      final header = input.headers[i];
      buffer.writeln(
          '    ${_sq(header.key)}: ${_sq(header.value)}${i == input.headers.length - 1 ? '' : ','}');
    }
    buffer.writeln('  },');
  }
  if (dataVar != null) {
    buffer.writeln('  data: $dataVar');
  }
  buffer
    ..writeln('};')
    ..writeln()
    ..writeln('axios.request(config)')
    ..writeln('  .then((response) => {')
    ..writeln('    console.log(JSON.stringify(response.data));')
    ..writeln('  })')
    ..writeln('  .catch((error) => {')
    ..writeln('    console.log(error);')
    ..write('  });');
  return buffer.toString();
}

String _nodeNative(SnippetInput input) {
  final parts = splitSnippetUrl(input.url);
  final buffer = StringBuffer()
    ..writeln("var ${parts.scheme} = require('follow-redirects').${parts.scheme};")
    ..writeln()
    ..writeln('var options = {')
    ..writeln('  method: ${_sq(input.method)},')
    ..writeln('  hostname: ${_sq(parts.host)},');
  if (parts.port.isNotEmpty) {
    buffer.writeln('  port: ${parts.port},');
  }
  buffer.writeln('  path: ${_sq(parts.pathAndQuery)},');
  buffer.writeln('  headers: {');
  for (var i = 0; i < input.headers.length; i++) {
    final header = input.headers[i];
    buffer.writeln(
        '    ${_sq(header.key)}: ${_sq(header.value)}${i == input.headers.length - 1 ? '' : ','}');
  }
  buffer
    ..writeln('  },')
    ..writeln('  maxRedirects: 20')
    ..writeln('};')
    ..writeln()
    ..writeln('var req = ${parts.scheme}.request(options, function (res) {')
    ..writeln('  var chunks = [];')
    ..writeln()
    ..writeln("  res.on('data', function (chunk) {")
    ..writeln('    chunks.push(chunk);')
    ..writeln('  });')
    ..writeln()
    ..writeln("  res.on('end', function () {")
    ..writeln('    var body = Buffer.concat(chunks);')
    ..writeln('    console.log(body.toString());')
    ..writeln('  });')
    ..writeln('});')
    ..writeln();
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    buffer.writeln('var postData = ${_dq(input.formEncoded)};');
    buffer.writeln('req.write(postData);');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('var postData = ${_jsString(input)};');
    buffer.writeln('req.write(postData);');
  }
  buffer.write('req.end();');
  return buffer.toString();
}

String _dartHttp(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln("import 'package:http/http.dart' as http;")
    ..writeln()
    ..writeln('void main() async {');
  if (input.headers.isNotEmpty) {
    buffer.writeln('  var headers = {');
    for (final header in input.headers) {
      buffer.writeln('    ${_sq(header.key)}: ${_sq(header.value)},');
    }
    buffer.writeln('  };');
  }
  buffer.writeln(
      '  var request = http.Request(${_sq(input.method)}, Uri.parse(${_sq(input.url)}));');
  if (input.bodyMode == 'formdata') {
    buffer.writeln('  request.fields.addAll({');
    for (final entry in input.form) {
      buffer.writeln('    ${_sq(entry.key)}: ${_sq(entry.value)},');
    }
    buffer.writeln('  });');
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('  request.bodyFields = {');
    for (final entry in input.form) {
      buffer.writeln('    ${_sq(entry.key)}: ${_sq(entry.value)},');
    }
    buffer.writeln('  };');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('  request.body = ${_sq(input.bodyText)};');
  }
  if (input.headers.isNotEmpty) {
    buffer.writeln('  request.headers.addAll(headers);');
  }
  buffer
    ..writeln()
    ..writeln('  http.StreamedResponse response = await request.send();')
    ..writeln()
    ..writeln('  if (response.statusCode == 200) {')
    ..writeln('    print(await response.stream.bytesToString());')
    ..writeln('  } else {')
    ..writeln('    print(response.reasonPhrase);')
    ..writeln('  }')
    ..write('}');
  return buffer.toString();
}

String _pythonRequests(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('import requests')
    ..writeln()
    ..writeln('url = ${_dq(input.url)}')
    ..writeln();
  final args = <String>['headers=headers'];
  if (input.bodyMode == 'formdata') {
    buffer.writeln('files = [');
    for (final entry in input.form) {
      buffer.writeln('  (${_sq(entry.key)}, (None, ${_sq(entry.value)})),');
    }
    buffer.writeln(']');
    args.add('files=files');
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('payload = {');
    for (final entry in input.form) {
      buffer.writeln('  ${_sq(entry.key)}: ${_sq(entry.value)},');
    }
    buffer.writeln('}');
    args.add('data=payload');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('payload = ${_dq(input.bodyText)}');
    args.add('data=payload');
  }
  buffer.writeln('headers = {');
  for (final header in input.headers) {
    if (input.bodyMode == 'formdata' &&
        header.key.toLowerCase() == 'content-type') {
      continue;
    }
    buffer.writeln('  ${_sq(header.key)}: ${_sq(header.value)},');
  }
  buffer
    ..writeln('}')
    ..writeln()
    ..writeln(
        'response = requests.request(${_dq(input.method)}, url, ${args.join(', ')})')
    ..writeln()
    ..write('print(response.text)');
  return buffer.toString();
}

String _pythonHttpClient(SnippetInput input) {
  final parts = splitSnippetUrl(input.url);
  final connClass = parts.scheme == 'https'
      ? 'http.client.HTTPSConnection'
      : 'http.client.HTTPConnection';
  final connArgs =
      parts.port.isEmpty ? _dq(parts.host) : '${_dq(parts.host)}, ${parts.port}';
  final buffer = StringBuffer()
    ..writeln('import http.client')
    ..writeln()
    ..writeln('conn = $connClass($connArgs)');
  var payloadVar = "''";
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    buffer.writeln('payload = ${_dq(input.formEncoded)}');
    payloadVar = 'payload';
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('payload = ${_dq(input.bodyText)}');
    payloadVar = 'payload';
  }
  buffer.writeln('headers = {');
  for (final header in input.headers) {
    buffer.writeln('  ${_sq(header.key)}: ${_sq(header.value)},');
  }
  buffer
    ..writeln('}')
    ..writeln(
        'conn.request(${_dq(input.method)}, ${_dq(parts.pathAndQuery)}, $payloadVar, headers)')
    ..writeln('res = conn.getresponse()')
    ..writeln('data = res.read()')
    ..write('print(data.decode("utf-8"))');
  return buffer.toString();
}

String _go(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('package main')
    ..writeln()
    ..writeln('import (')
    ..writeln('  "fmt"')
    ..writeln('  "io"')
    ..writeln('  "net/http"');
  final usesPayload = input.hasPayload;
  if (usesPayload) {
    buffer.writeln('  "strings"');
  }
  buffer
    ..writeln(')')
    ..writeln()
    ..writeln('func main() {')
    ..writeln('  url := ${_dq(input.url)}')
    ..writeln('  method := ${_dq(input.method)}')
    ..writeln();
  if (usesPayload) {
    final payload =
        input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded'
            ? input.formEncoded
            : input.bodyText;
    buffer
      ..writeln('  payload := strings.NewReader(${_dq(payload)})')
      ..writeln()
      ..writeln('  client := &http.Client{}')
      ..writeln('  req, err := http.NewRequest(method, url, payload)');
  } else {
    buffer
      ..writeln('  client := &http.Client{}')
      ..writeln('  req, err := http.NewRequest(method, url, nil)');
  }
  buffer
    ..writeln()
    ..writeln('  if err != nil {')
    ..writeln('    fmt.Println(err)')
    ..writeln('    return')
    ..writeln('  }');
  for (final header in input.headers) {
    buffer.writeln('  req.Header.Add(${_dq(header.key)}, ${_dq(header.value)})');
  }
  buffer
    ..writeln()
    ..writeln('  res, err := client.Do(req)')
    ..writeln('  if err != nil {')
    ..writeln('    fmt.Println(err)')
    ..writeln('    return')
    ..writeln('  }')
    ..writeln('  defer res.Body.Close()')
    ..writeln()
    ..writeln('  body, err := io.ReadAll(res.Body)')
    ..writeln('  if err != nil {')
    ..writeln('    fmt.Println(err)')
    ..writeln('    return')
    ..writeln('  }')
    ..writeln('  fmt.Println(string(body))')
    ..write('}');
  return buffer.toString();
}

String _javaOkHttp(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('OkHttpClient client = new OkHttpClient().newBuilder()')
    ..writeln('  .build();');
  final mediaType = input.headerValue('Content-Type');
  if (input.bodyMode == 'formdata') {
    buffer
      ..writeln('RequestBody body = new MultipartBody.Builder()')
      ..writeln('  .setType(MultipartBody.FORM)');
    for (final entry in input.form) {
      buffer
          .writeln('  .addFormDataPart(${_dq(entry.key)}, ${_dq(entry.value)})');
    }
    buffer.writeln('  .build();');
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('RequestBody body = new FormBody.Builder()');
    for (final entry in input.form) {
      buffer.writeln('  .add(${_dq(entry.key)}, ${_dq(entry.value)})');
    }
    buffer.writeln('  .build();');
  } else if (input.hasPayload) {
    buffer
      ..writeln(
          'MediaType mediaType = MediaType.parse(${_dq(mediaType ?? 'text/plain')});')
      ..writeln(
          'RequestBody body = RequestBody.create(mediaType, ${_dq(input.bodyText)});');
  } else {
    buffer.writeln('RequestBody body = RequestBody.create("", null);');
  }
  buffer
    ..writeln('Request request = new Request.Builder()')
    ..writeln('  .url(${_dq(input.url)})')
    ..writeln('  .method(${_dq(input.method)}, body)');
  for (final header in input.headers) {
    buffer.writeln('  .addHeader(${_dq(header.key)}, ${_dq(header.value)})');
  }
  buffer
    ..writeln('  .build();')
    ..write('Response response = client.newCall(request).execute();');
  return buffer.toString();
}

String _javaUnirest(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('Unirest.setTimeouts(0, 0);')
    ..write(
        'HttpResponse<String> response = Unirest.${input.method.toLowerCase()}(${_dq(input.url)})');
  for (final header in input.headers) {
    buffer.write('\n  .header(${_dq(header.key)}, ${_dq(header.value)})');
  }
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    for (final entry in input.form) {
      buffer.write('\n  .field(${_dq(entry.key)}, ${_dq(entry.value)})');
    }
  } else if (input.bodyText.isNotEmpty) {
    buffer.write('\n  .body(${_dq(input.bodyText)})');
  }
  buffer.write('\n  .asString();');
  return buffer.toString();
}

String _csharpMethod(String method) => switch (method) {
      'GET' => 'Get',
      'POST' => 'Post',
      'PUT' => 'Put',
      'PATCH' => 'Patch',
      'DELETE' => 'Delete',
      'HEAD' => 'Head',
      'OPTIONS' => 'Options',
      _ => 'Get',
    };

String _csharpRestSharp(SnippetInput input) {
  String verbatim(String value) => '@"${value.replaceAll('"', '""')}"';
  final buffer = StringBuffer()
    ..writeln('var options = new RestClientOptions(${verbatim(input.url)});')
    ..writeln('var client = new RestClient(options);')
    ..writeln(
        'var request = new RestRequest("", Method.${_csharpMethod(input.method)});');
  for (final header in input.headers) {
    if (input.bodyMode == 'formdata' &&
        header.key.toLowerCase() == 'content-type') {
      continue;
    }
    buffer.writeln(
        'request.AddHeader(${verbatim(header.key)}, ${verbatim(header.value)});');
  }
  if (input.bodyMode == 'formdata') {
    for (final entry in input.form) {
      buffer.writeln(
          'request.AddParameter(${verbatim(entry.key)}, ${verbatim(entry.value)});');
    }
    buffer.writeln('request.AlwaysMultipartFormData = true;');
  } else if (input.bodyMode == 'urlencoded') {
    for (final entry in input.form) {
      buffer.writeln(
          'request.AddParameter(${verbatim(entry.key)}, ${verbatim(entry.value)});');
    }
  } else if (input.bodyText.isNotEmpty) {
    final format = input.bodyIsJson ? 'DataFormat.Json' : 'DataFormat.None';
    buffer.writeln('request.AddStringBody(${verbatim(input.bodyText)}, $format);');
  }
  buffer
    ..writeln('RestResponse response = await client.ExecuteAsync(request);')
    ..write('Console.WriteLine(response.Content);');
  return buffer.toString();
}

String _cLibcurl(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('CURL *curl;')
    ..writeln('CURLcode res;')
    ..writeln('curl = curl_easy_init();')
    ..writeln('if(curl) {')
    ..writeln(
        '  curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, ${_dq(input.method)});')
    ..writeln('  curl_easy_setopt(curl, CURLOPT_URL, ${_dq(input.url)});')
    ..writeln('  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);')
    ..writeln('  curl_easy_setopt(curl, CURLOPT_DEFAULT_PROTOCOL, "https");')
    ..writeln('  struct curl_slist *headers = NULL;');
  for (final header in input.headers) {
    buffer.writeln(
        '  headers = curl_slist_append(headers, ${_dq('${header.key}: ${header.value}')});');
  }
  buffer.writeln('  curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);');
  if (input.bodyMode == 'formdata') {
    buffer
      ..writeln('  curl_mime *mime;')
      ..writeln('  curl_mimepart *part;')
      ..writeln('  mime = curl_mime_init(curl);');
    for (final entry in input.form) {
      buffer
        ..writeln('  part = curl_mime_addpart(mime);')
        ..writeln('  curl_mime_name(part, ${_dq(entry.key)});')
        ..writeln(
            '  curl_mime_data(part, ${_dq(entry.value)}, CURL_ZERO_TERMINATED);');
    }
    buffer.writeln('  curl_easy_setopt(curl, CURLOPT_MIMEPOST, mime);');
  } else if (input.hasPayload) {
    final payload =
        input.bodyMode == 'urlencoded' ? input.formEncoded : input.bodyText;
    buffer
      ..writeln('  const char *data = ${_dq(payload)};')
      ..writeln('  curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);');
  }
  buffer
    ..writeln('  res = curl_easy_perform(curl);')
    ..writeln('}')
    ..write('curl_easy_cleanup(curl);');
  return buffer.toString();
}

String _phpCurl(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('<?php')
    ..writeln('\$curl = curl_init();')
    ..writeln()
    ..writeln('curl_setopt_array(\$curl, array(')
    ..writeln('  CURLOPT_URL => ${_sq(input.url)},')
    ..writeln('  CURLOPT_RETURNTRANSFER => true,')
    ..writeln("  CURLOPT_ENCODING => '',")
    ..writeln('  CURLOPT_MAXREDIRS => 10,')
    ..writeln('  CURLOPT_TIMEOUT => 0,')
    ..writeln('  CURLOPT_FOLLOWLOCATION => true,')
    ..writeln('  CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_1_1,')
    ..writeln('  CURLOPT_CUSTOMREQUEST => ${_sq(input.method)},');
  if (input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded') {
    buffer.writeln('  CURLOPT_POSTFIELDS => array(');
    for (final entry in input.form) {
      buffer.writeln('    ${_sq(entry.key)} => ${_sq(entry.value)},');
    }
    buffer.writeln('  ),');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('  CURLOPT_POSTFIELDS => ${_sq(input.bodyText)},');
  }
  if (input.headers.isNotEmpty) {
    buffer.writeln('  CURLOPT_HTTPHEADER => array(');
    for (final header in input.headers) {
      buffer.writeln('    ${_sq('${header.key}: ${header.value}')},');
    }
    buffer.writeln('  ),');
  }
  buffer
    ..writeln('));')
    ..writeln()
    ..writeln('\$response = curl_exec(\$curl);')
    ..writeln()
    ..writeln('curl_close(\$curl);')
    ..write('echo \$response;');
  return buffer.toString();
}

String _phpGuzzle(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('<?php')
    ..writeln('\$client = new \\GuzzleHttp\\Client();')
    ..writeln()
    ..writeln(
        '\$response = \$client->request(${_sq(input.method)}, ${_sq(input.url)}, [');
  if (input.headers.isNotEmpty) {
    buffer.writeln("  'headers' => [");
    for (final header in input.headers) {
      buffer.writeln('    ${_sq(header.key)} => ${_sq(header.value)},');
    }
    buffer.writeln('  ],');
  }
  if (input.bodyMode == 'formdata') {
    buffer.writeln("  'multipart' => [");
    for (final entry in input.form) {
      buffer.writeln(
          "    ['name' => ${_sq(entry.key)}, 'contents' => ${_sq(entry.value)}],");
    }
    buffer.writeln('  ],');
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln("  'form_params' => [");
    for (final entry in input.form) {
      buffer.writeln('    ${_sq(entry.key)} => ${_sq(entry.value)},');
    }
    buffer.writeln('  ],');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln("  'body' => ${_sq(input.bodyText)},");
  }
  buffer
    ..writeln(']);')
    ..writeln()
    ..write('echo \$response->getBody();');
  return buffer.toString();
}

String _rubyMethod(String method) => switch (method) {
      'GET' => 'Get',
      'POST' => 'Post',
      'PUT' => 'Put',
      'PATCH' => 'Patch',
      'DELETE' => 'Delete',
      'HEAD' => 'Head',
      'OPTIONS' => 'Options',
      _ => 'Get',
    };

String _ruby(SnippetInput input) {
  final parts = splitSnippetUrl(input.url);
  final buffer = StringBuffer()
    ..writeln('require "uri"')
    ..writeln('require "net/http"')
    ..writeln()
    ..writeln('url = URI(${_dq(input.url)})')
    ..writeln()
    ..writeln('http = Net::HTTP.new(url.host, url.port);');
  if (parts.scheme == 'https') {
    buffer.writeln('http.use_ssl = true');
  }
  buffer
    ..writeln()
    ..writeln('request = Net::HTTP::${_rubyMethod(input.method)}.new(url)');
  for (final header in input.headers) {
    if (input.bodyMode == 'formdata' &&
        header.key.toLowerCase() == 'content-type') {
      continue;
    }
    buffer.writeln('request[${_dq(header.key)}] = ${_dq(header.value)}');
  }
  if (input.bodyMode == 'formdata') {
    buffer.writeln('request.set_form([');
    for (final entry in input.form) {
      buffer.writeln('  [${_dq(entry.key)}, ${_dq(entry.value)}],');
    }
    buffer.writeln("], 'multipart/form-data')");
  } else if (input.bodyMode == 'urlencoded') {
    buffer.writeln('request.set_form_data({');
    for (final entry in input.form) {
      buffer.writeln('  ${_dq(entry.key)} => ${_dq(entry.value)},');
    }
    buffer.writeln('})');
  } else if (input.bodyText.isNotEmpty) {
    buffer.writeln('request.body = ${_dq(input.bodyText)}');
  }
  buffer
    ..writeln()
    ..writeln('response = http.request(request)')
    ..write('puts response.read_body');
  return buffer.toString();
}

String _swift(SnippetInput input) {
  final buffer = StringBuffer()
    ..writeln('import Foundation')
    ..writeln('#if canImport(FoundationNetworking)')
    ..writeln('import FoundationNetworking')
    ..writeln('#endif')
    ..writeln()
    ..writeln('var request = URLRequest(url: URL(string: ${_dq(input.url)})!,')
    ..writeln('  timeoutInterval: Double.infinity)');
  for (final header in input.headers) {
    buffer.writeln(
        'request.addValue(${_dq(header.value)}, forHTTPHeaderField: ${_dq(header.key)})');
  }
  buffer
    ..writeln()
    ..writeln('request.httpMethod = ${_dq(input.method)}');
  if (input.hasPayload) {
    final payload =
        input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded'
            ? input.formEncoded
            : input.bodyText;
    buffer
      ..writeln()
      ..writeln('let parameters = ${_dq(payload)}')
      ..writeln('request.httpBody = parameters.data(using: .utf8)');
  }
  buffer
    ..writeln()
    ..writeln(
        'let task = URLSession.shared.dataTask(with: request) { data, response, error in')
    ..writeln('  guard let data = data else {')
    ..writeln('    print(String(describing: error))')
    ..writeln('    return')
    ..writeln('  }')
    ..writeln('  print(String(data: data, encoding: .utf8)!)')
    ..writeln('}')
    ..writeln()
    ..write('task.resume()');
  return buffer.toString();
}

String _objc(SnippetInput input) {
  String ns(String value) => '@${_dq(value)}';
  final buffer = StringBuffer()
    ..writeln('#import <Foundation/Foundation.h>')
    ..writeln();
  if (input.headers.isNotEmpty) {
    buffer.writeln('NSDictionary *headers = @{');
    for (var i = 0; i < input.headers.length; i++) {
      final header = input.headers[i];
      buffer.writeln(
          '  ${ns(header.key)}: ${ns(header.value)}${i == input.headers.length - 1 ? '' : ','}');
    }
    buffer
      ..writeln('};')
      ..writeln();
  }
  if (input.hasPayload) {
    final payload =
        input.bodyMode == 'formdata' || input.bodyMode == 'urlencoded'
            ? input.formEncoded
            : input.bodyText;
    buffer
      ..writeln(
          'NSData *postData = [[NSData alloc] initWithData:[${ns(payload)} dataUsingEncoding:NSUTF8StringEncoding]];')
      ..writeln();
  }
  buffer
    ..writeln(
        'NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:${ns(input.url)}]')
    ..writeln(
        '  cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:10.0];')
    ..writeln('[request setHTTPMethod:${ns(input.method)}];');
  if (input.headers.isNotEmpty) {
    buffer.writeln('[request setAllHTTPHeaderFields:headers];');
  }
  if (input.hasPayload) {
    buffer.writeln('[request setHTTPBody:postData];');
  }
  buffer
    ..writeln()
    ..writeln('NSURLSession *session = [NSURLSession sharedSession];')
    ..writeln(
        'NSURLSessionDataTask *dataTask = [session dataTaskWithRequest:request')
    ..writeln(
        '  completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {')
    ..writeln('    if (error) {')
    ..writeln('      NSLog(@"%@", error);')
    ..writeln('    } else {')
    ..writeln(
        '      NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;')
    ..writeln('      NSLog(@"%@", httpResponse);')
    ..writeln('    }')
    ..writeln('}];')
    ..write('[dataTask resume];');
  return buffer.toString();
}

class SnippetLanguage {
  const SnippetLanguage(this.id, this.label, this.generate);

  final String id;
  final String label;
  final String Function(SnippetInput input) generate;
}

const snippetLanguages = <SnippetLanguage>[
  SnippetLanguage('curl', 'cURL', _curl),
  SnippetLanguage('http', 'HTTP', _httpRaw),
  SnippetLanguage('wget', 'Shell (wget)', _wget),
  SnippetLanguage('httpie', 'Shell (HTTPie)', _httpie),
  SnippetLanguage('powershell', 'PowerShell (RestMethod)', _powershell),
  SnippetLanguage('js-fetch', 'JavaScript (Fetch)', _jsFetch),
  SnippetLanguage('js-xhr', 'JavaScript (XHR)', _jsXhr),
  SnippetLanguage('jquery', 'jQuery (Ajax)', _jquery),
  SnippetLanguage('node-axios', 'NodeJS (Axios)', _nodeAxios),
  SnippetLanguage('node-native', 'NodeJS (Native)', _nodeNative),
  SnippetLanguage('dart-http', 'Dart (http)', _dartHttp),
  SnippetLanguage('python-requests', 'Python (Requests)', _pythonRequests),
  SnippetLanguage('python-http', 'Python (http.client)', _pythonHttpClient),
  SnippetLanguage('go', 'Go (Native)', _go),
  SnippetLanguage('java-okhttp', 'Java (OkHttp)', _javaOkHttp),
  SnippetLanguage('java-unirest', 'Java (Unirest)', _javaUnirest),
  SnippetLanguage('csharp', 'C# (RestSharp)', _csharpRestSharp),
  SnippetLanguage('c-libcurl', 'C (libcurl)', _cLibcurl),
  SnippetLanguage('php-curl', 'PHP (cURL)', _phpCurl),
  SnippetLanguage('php-guzzle', 'PHP (Guzzle)', _phpGuzzle),
  SnippetLanguage('ruby', 'Ruby (Net::HTTP)', _ruby),
  SnippetLanguage('swift', 'Swift (URLSession)', _swift),
  SnippetLanguage('objc', 'Objective-C (NSURLSession)', _objc),
];

SnippetLanguage? snippetLanguageById(String id) {
  for (final language in snippetLanguages) {
    if (language.id == id) {
      return language;
    }
  }
  return null;
}