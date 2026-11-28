const PbSnippets = (() => {
  function splitUrl(url) {
    let rest = String(url || '').trim();
    let scheme = 'https';
    const schemeMatch = /^(https?):\/\//i.exec(rest);
    if (schemeMatch) {
      scheme = schemeMatch[1].toLowerCase();
      rest = rest.substring(schemeMatch[0].length);
    }
    const slash = rest.indexOf('/');
    const authority = slash < 0 ? rest : rest.substring(0, slash);
    const path = slash < 0 ? '/' : rest.substring(slash);
    let host = authority;
    let port = '';
    const colon = authority.lastIndexOf(':');
    if (colon >= 0 && /^\d+$/.test(authority.substring(colon + 1))) {
      host = authority.substring(0, colon);
      port = authority.substring(colon + 1);
    }
    return {
      scheme, host, port, pathAndQuery: path,
      hostWithPort: port === '' ? host : host + ':' + port,
    };
  }

  function shellQuote(value) { return "'" + value.split("'").join("'\\''") + "'"; }
  function psQuote(value) { return "'" + value.split("'").join("''") + "'"; }
  function dq(value) {
    return '"' + value.split('\\').join('\\\\').split('"').join('\\"')
      .split('\n').join('\\n').split('\r').join('\\r').split('\t').join('\\t') + '"';
  }
  function sq(value) {
    return "'" + value.split('\\').join('\\\\').split("'").join("\\'")
      .split('\n').join('\\n').split('\r').join('\\r').split('\t').join('\\t') + "'";
  }
  function jsString(input) {
    return input.bodyIsJson ? 'JSON.stringify(' + input.bodyText + ')' : dq(input.bodyText);
  }

  function makeInput(method, url, headers, bodyMode, bodyText, bodyIsJson, form) {
    return {
      method, url, headers, bodyMode, bodyText, bodyIsJson, form,
      get hasPayload() {
        return this.bodyMode === 'urlencoded' || this.bodyMode === 'formdata'
          ? this.form.length > 0 : this.bodyText !== '';
      },
      get formEncoded() { return this.form.map(e => e.key + '=' + e.value).join('&'); },
      headerValue(name) {
        for (const entry of this.headers) {
          if (entry.key.toLowerCase() === name.toLowerCase()) return entry.value;
        }
        return null;
      },
    };
  }

  function prettyJson(text) {
    try {
      return { text: JSON.stringify(JSON.parse(text), null, 2), ok: true };
    } catch (_) {
      return { text, ok: false };
    }
  }

  function inputFromPostman(req) {
    const url = typeof req.url === 'string' ? req.url : (req.url && req.url.raw) || '';
    const headers = [];
    for (const entry of (req.header || [])) {
      if (!entry || entry.disabled) continue;
      const key = String(entry.key || '').trim();
      if (key !== '') headers.push({ key, value: String(entry.value ?? '') });
    }
    const body = req.body || null;
    let bodyMode = 'none';
    let bodyText = '';
    let bodyIsJson = false;
    let form = [];
    if (body) {
      if (body.mode === 'raw') {
        bodyText = String(body.raw ?? '');
        if (body.options && body.options.raw && body.options.raw.language === 'json') {
          bodyMode = 'json';
          const pretty = prettyJson(bodyText);
          bodyText = pretty.text;
          bodyIsJson = pretty.ok;
        } else {
          bodyMode = 'raw';
        }
      } else if (body.mode === 'urlencoded' || body.mode === 'formdata') {
        bodyMode = body.mode;
        form = (body[body.mode] || [])
          .filter(e => e && !e.disabled && String(e.key || '') !== '')
          .map(e => ({ key: String(e.key), value: String(e.value ?? '') }));
      }
    }
    const hasContentType = headers.some(h => h.key.toLowerCase() === 'content-type');
    if (!hasContentType) {
      if (bodyMode === 'json' && bodyText !== '') {
        headers.push({ key: 'Content-Type', value: 'application/json' });
      } else if (bodyMode === 'raw' && bodyText !== '') {
        headers.push({ key: 'Content-Type', value: 'text/plain; charset=utf-8' });
      } else if (bodyMode === 'urlencoded' && form.length > 0) {
        headers.push({ key: 'Content-Type', value: 'application/x-www-form-urlencoded' });
      }
    }
    return makeInput(String(req.method || 'GET').toUpperCase(), url.trim(),
      headers, bodyMode, bodyText, bodyIsJson, form);
  }

  function inputFromParts(parts) {
    const headers = parts.headers.slice();
    let bodyMode = parts.bodyMode;
    let bodyText = parts.bodyText || '';
    let bodyIsJson = false;
    let form = parts.form || [];
    if (bodyMode === 'json') {
      const pretty = prettyJson(bodyText);
      bodyText = pretty.text;
      bodyIsJson = pretty.ok;
    } else if (bodyMode !== 'raw' && bodyMode !== 'urlencoded' && bodyMode !== 'formdata') {
      bodyMode = 'none';
    }
    const hasContentType = headers.some(h => h.key.toLowerCase() === 'content-type');
    if (!hasContentType) {
      if (bodyMode === 'json' && bodyText !== '') {
        headers.push({ key: 'Content-Type', value: 'application/json' });
      } else if (bodyMode === 'raw' && bodyText !== '') {
        headers.push({ key: 'Content-Type', value: 'text/plain; charset=utf-8' });
      } else if (bodyMode === 'urlencoded' && form.length > 0) {
        headers.push({ key: 'Content-Type', value: 'application/x-www-form-urlencoded' });
      }
    }
    return makeInput(parts.method.toUpperCase(), parts.url, headers, bodyMode, bodyText, bodyIsJson, form);
  }

  function curl(input) {
    const head = ['curl'];
    if (input.method === 'HEAD') {
      head.push('--head');
    } else if (input.method !== 'GET' || input.hasPayload) {
      if (!(input.method === 'POST' && input.hasPayload)) {
        head.push('--request ' + input.method);
      }
    }
    head.push('--location ' + shellQuote(input.url));
    const lines = [head.join(' ')];
    for (const header of input.headers) {
      lines.push('--header ' + shellQuote(header.key + ': ' + header.value));
    }
    if (input.bodyMode === 'formdata') {
      for (const entry of input.form) {
        lines.push('--form ' + shellQuote(entry.key + '="' + entry.value + '"'));
      }
    } else if (input.bodyMode === 'urlencoded') {
      for (const entry of input.form) {
        lines.push('--data-urlencode ' + shellQuote(entry.key + '=' + entry.value));
      }
    } else if (input.bodyText !== '') {
      const flag = input.bodyMode === 'json' ? '--data' : '--data-raw';
      lines.push(flag + ' ' + shellQuote(input.bodyText));
    }
    return lines.join(' \\\n');
  }

  function httpRaw(input) {
    const parts = splitUrl(input.url);
    let out = input.method + ' ' + parts.pathAndQuery + ' HTTP/1.1\n';
    const hostHeader = input.headerValue('Host');
    out += 'Host: ' + (hostHeader !== null ? hostHeader : parts.hostWithPort) + '\n';
    for (const header of input.headers) {
      if (header.key.toLowerCase() === 'host') continue;
      out += header.key + ': ' + header.value + '\n';
    }
    if (input.bodyMode === 'formdata' && input.headerValue('Content-Type') === null) {
      out += 'Content-Type: multipart/form-data; boundary=----postBabyBoundary\n';
    }
    out += '\n';
    if (input.bodyMode === 'formdata') {
      const boundary = '----postBabyBoundary';
      for (const entry of input.form) {
        out += '--' + boundary + '\n';
        out += 'Content-Disposition: form-data; name="' + entry.key + '"\n';
        out += '\n';
        out += entry.value + '\n';
      }
      out += '--' + boundary + '--\n';
    } else if (input.bodyMode === 'urlencoded') {
      out += input.formEncoded;
    } else {
      out += input.bodyText;
    }
    return out;
  }

  function wget(input) {
    const lines = [
      'wget --no-check-certificate --quiet',
      '--method ' + input.method,
      '--timeout=0',
    ];
    for (const header of input.headers) {
      lines.push('--header ' + shellQuote(header.key + ': ' + header.value));
    }
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      lines.push('--body-data ' + shellQuote(input.formEncoded));
    } else if (input.bodyText !== '') {
      lines.push('--body-data ' + shellQuote(input.bodyText));
    }
    lines.push(shellQuote(input.url));
    return lines.join(' \\\n');
  }

  function httpie(input) {
    const headerArgs = input.headers.map(h => shellQuote(h.key) + ':' + shellQuote(h.value));
    const target = 'http --follow --timeout 3600 ' + input.method + ' ' + shellQuote(input.url);
    if (input.bodyMode === 'urlencoded' || input.bodyMode === 'formdata') {
      const fields = input.form.map(e => shellQuote(e.key) + '=' + shellQuote(e.value));
      return [target + ' --form', ...headerArgs, ...fields].join(' \\\n');
    }
    if (input.bodyText !== '') {
      return ["printf '%s' " + shellQuote(input.bodyText) + ' | ' + target, ...headerArgs].join(' \\\n');
    }
    return [target, ...headerArgs].join(' \\\n');
  }

  function powershell(input) {
    let out = '';
    if (input.headers.length > 0) {
      out += '$headers = New-Object "System.Collections.Generic.Dictionary[[String],[String]]"\n';
      for (const header of input.headers) {
        out += '$headers.Add("' + header.key.split('"').join('`"') + '", "' + header.value.split('"').join('`"') + '")\n';
      }
    }
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      out += '$body = @{\n';
      for (const entry of input.form) {
        out += "  '" + entry.key.split("'").join("''") + "' = '" + entry.value.split("'").join("''") + "'\n";
      }
      out += '}\n';
    } else if (input.bodyText !== '') {
      out += "$body = @'\n";
      out += input.bodyText + '\n';
      out += "'@\n";
    }
    const args = ["Invoke-RestMethod " + psQuote(input.url), "-Method '" + input.method + "'"];
    if (input.headers.length > 0) args.push('-Headers $headers');
    if (input.hasPayload) args.push('-Body $body');
    out += '$response = ' + args.join(' ') + '\n';
    out += '$response | ConvertTo-Json';
    return out;
  }

  function jsFetch(input) {
    let out = '';
    const nonCtHeaders = input.bodyMode === 'formdata'
      ? input.headers.filter(h => h.key.toLowerCase() !== 'content-type')
      : input.headers;
    if (nonCtHeaders.length > 0) {
      out += 'const myHeaders = new Headers();\n';
      for (const header of nonCtHeaders) {
        out += 'myHeaders.append(' + dq(header.key) + ', ' + dq(header.value) + ');\n';
      }
      out += '\n';
    }
    let bodyVar = null;
    if (input.bodyMode === 'formdata') {
      out += 'const formdata = new FormData();\n';
      for (const entry of input.form) {
        out += 'formdata.append(' + dq(entry.key) + ', ' + dq(entry.value) + ');\n';
      }
      bodyVar = 'formdata';
    } else if (input.bodyMode === 'urlencoded') {
      out += 'const urlencoded = new URLSearchParams();\n';
      for (const entry of input.form) {
        out += 'urlencoded.append(' + dq(entry.key) + ', ' + dq(entry.value) + ');\n';
      }
      bodyVar = 'urlencoded';
    } else if (input.bodyText !== '') {
      out += 'const raw = ' + jsString(input) + ';\n';
      bodyVar = 'raw';
    }
    if (bodyVar !== null) out += '\n';
    out += 'const requestOptions = {\n';
    out += '  method: ' + dq(input.method) + ',\n';
    if (nonCtHeaders.length > 0) out += '  headers: myHeaders,\n';
    if (bodyVar !== null) out += '  body: ' + bodyVar + ',\n';
    out += "  redirect: 'follow'\n";
    out += '};\n';
    out += '\n';
    out += 'fetch(' + dq(input.url) + ', requestOptions)\n';
    out += '  .then((response) => response.text())\n';
    out += '  .then((result) => console.log(result))\n';
    out += '  .catch((error) => console.error(error));';
    return out;
  }

  function jsXhr(input) {
    let out = '';
    let dataVar = null;
    if (input.bodyMode === 'formdata') {
      out += 'var data = new FormData();\n';
      for (const entry of input.form) {
        out += 'data.append(' + dq(entry.key) + ', ' + dq(entry.value) + ');\n';
      }
      dataVar = 'data';
    } else if (input.bodyMode === 'urlencoded') {
      out += 'var data = new URLSearchParams();\n';
      for (const entry of input.form) {
        out += 'data.append(' + dq(entry.key) + ', ' + dq(entry.value) + ');\n';
      }
      dataVar = 'data';
    } else if (input.bodyText !== '') {
      out += 'var data = ' + jsString(input) + ';\n';
      dataVar = 'data';
    }
    if (dataVar !== null) out += '\n';
    out += 'var xhr = new XMLHttpRequest();\n';
    out += 'xhr.withCredentials = true;\n';
    out += '\n';
    out += "xhr.addEventListener('readystatechange', function () {\n";
    out += '  if (this.readyState === 4) {\n';
    out += '    console.log(this.responseText);\n';
    out += '  }\n';
    out += '});\n';
    out += '\n';
    out += 'xhr.open(' + dq(input.method) + ', ' + dq(input.url) + ');\n';
    for (const header of input.headers) {
      if (input.bodyMode === 'formdata' && header.key.toLowerCase() === 'content-type') continue;
      out += 'xhr.setRequestHeader(' + dq(header.key) + ', ' + dq(header.value) + ');\n';
    }
    out += 'xhr.send(' + (dataVar !== null ? dataVar : '') + ');';
    return out;
  }

  function jquery(input) {
    let out = '';
    let dataExpr = null;
    if (input.bodyMode === 'formdata') {
      out += 'var form = new FormData();\n';
      for (const entry of input.form) {
        out += 'form.append(' + dq(entry.key) + ', ' + dq(entry.value) + ');\n';
      }
      out += '\n';
      dataExpr = 'form';
    } else if (input.bodyMode === 'urlencoded') {
      dataExpr = '{ ' + input.form.map(e => dq(e.key) + ': ' + dq(e.value)).join(', ') + ' }';
    } else if (input.bodyText !== '') {
      dataExpr = jsString(input);
    }
    out += 'var settings = {\n';
    out += '  "url": ' + dq(input.url) + ',\n';
    out += '  "method": ' + dq(input.method) + ',\n';
    out += '  "timeout": 0,\n';
    if (input.headers.length > 0) {
      out += '  "headers": {\n';
      for (let i = 0; i < input.headers.length; i++) {
        const header = input.headers[i];
        out += '    ' + dq(header.key) + ': ' + dq(header.value) + (i === input.headers.length - 1 ? '' : ',') + '\n';
      }
      out += '  },\n';
    }
    if (input.bodyMode === 'formdata') {
      out += '  "processData": false,\n';
      out += '  "mimeType": "multipart/form-data",\n';
      out += '  "contentType": false,\n';
    }
    if (dataExpr !== null) out += '  "data": ' + dataExpr + '\n';
    out += '};\n';
    out += '\n';
    out += '$.ajax(settings).done(function (response) {\n  console.log(response);\n});';
    return out;
  }

  function nodeAxios(input) {
    let out = "const axios = require('axios');\n";
    out += '\n';
    let dataVar = null;
    if (input.bodyMode === 'formdata') {
      out += 'let data = new FormData();\n';
      for (const entry of input.form) {
        out += 'data.append(' + sq(entry.key) + ', ' + sq(entry.value) + ');\n';
      }
      dataVar = 'data';
    } else if (input.bodyMode === 'urlencoded') {
      out += 'let data = new URLSearchParams({\n';
      for (const entry of input.form) {
        out += '  ' + sq(entry.key) + ': ' + sq(entry.value) + ',\n';
      }
      out += '}).toString();\n';
      dataVar = 'data';
    } else if (input.bodyText !== '') {
      out += 'let data = ' + jsString(input) + ';\n';
      dataVar = 'data';
    }
    if (dataVar !== null) out += '\n';
    out += 'let config = {\n';
    out += '  method: ' + sq(input.method.toLowerCase()) + ',\n';
    out += '  maxBodyLength: Infinity,\n';
    out += '  url: ' + sq(input.url) + ',\n';
    if (input.headers.length > 0) {
      out += '  headers: {\n';
      for (let i = 0; i < input.headers.length; i++) {
        const header = input.headers[i];
        out += '    ' + sq(header.key) + ': ' + sq(header.value) + (i === input.headers.length - 1 ? '' : ',') + '\n';
      }
      out += '  },\n';
    }
    if (dataVar !== null) out += '  data: ' + dataVar + '\n';
    out += '};\n';
    out += '\n';
    out += 'axios.request(config)\n';
    out += '  .then((response) => {\n';
    out += '    console.log(JSON.stringify(response.data));\n';
    out += '  })\n';
    out += '  .catch((error) => {\n';
    out += '    console.log(error);\n';
    out += '  });';
    return out;
  }

  function nodeNative(input) {
    const parts = splitUrl(input.url);
    let out = "var " + parts.scheme + " = require('follow-redirects')." + parts.scheme + ';\n';
    out += '\n';
    out += 'var options = {\n';
    out += '  method: ' + sq(input.method) + ',\n';
    out += '  hostname: ' + sq(parts.host) + ',\n';
    if (parts.port !== '') out += '  port: ' + parts.port + ',\n';
    out += '  path: ' + sq(parts.pathAndQuery) + ',\n';
    out += '  headers: {\n';
    for (let i = 0; i < input.headers.length; i++) {
      const header = input.headers[i];
      out += '    ' + sq(header.key) + ': ' + sq(header.value) + (i === input.headers.length - 1 ? '' : ',') + '\n';
    }
    out += '  },\n';
    out += '  maxRedirects: 20\n';
    out += '};\n';
    out += '\n';
    out += 'var req = ' + parts.scheme + '.request(options, function (res) {\n';
    out += '  var chunks = [];\n';
    out += '\n';
    out += "  res.on('data', function (chunk) {\n";
    out += '    chunks.push(chunk);\n';
    out += '  });\n';
    out += '\n';
    out += "  res.on('end', function () {\n";
    out += '    var body = Buffer.concat(chunks);\n';
    out += '    console.log(body.toString());\n';
    out += '  });\n';
    out += '});\n';
    out += '\n';
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      out += 'var postData = ' + dq(input.formEncoded) + ';\n';
      out += 'req.write(postData);\n';
    } else if (input.bodyText !== '') {
      out += 'var postData = ' + jsString(input) + ';\n';
      out += 'req.write(postData);\n';
    }
    out += 'req.end();';
    return out;
  }

  function dartHttp(input) {
    let out = "import 'package:http/http.dart' as http;\n";
    out += '\n';
    out += 'void main() async {\n';
    if (input.headers.length > 0) {
      out += '  var headers = {\n';
      for (const header of input.headers) {
        out += '    ' + sq(header.key) + ': ' + sq(header.value) + ',\n';
      }
      out += '  };\n';
    }
    out += '  var request = http.Request(' + sq(input.method) + ', Uri.parse(' + sq(input.url) + '));\n';
    if (input.bodyMode === 'formdata') {
      out += '  request.fields.addAll({\n';
      for (const entry of input.form) {
        out += '    ' + sq(entry.key) + ': ' + sq(entry.value) + ',\n';
      }
      out += '  });\n';
    } else if (input.bodyMode === 'urlencoded') {
      out += '  request.bodyFields = {\n';
      for (const entry of input.form) {
        out += '    ' + sq(entry.key) + ': ' + sq(entry.value) + ',\n';
      }
      out += '  };\n';
    } else if (input.bodyText !== '') {
      out += '  request.body = ' + sq(input.bodyText) + ';\n';
    }
    if (input.headers.length > 0) out += '  request.headers.addAll(headers);\n';
    out += '\n';
    out += '  http.StreamedResponse response = await request.send();\n';
    out += '\n';
    out += '  if (response.statusCode == 200) {\n';
    out += '    print(await response.stream.bytesToString());\n';
    out += '  } else {\n';
    out += '    print(response.reasonPhrase);\n';
    out += '  }\n';
    out += '}';
    return out;
  }

  function pythonRequests(input) {
    let out = 'import requests\n';
    out += '\n';
    out += 'url = ' + dq(input.url) + '\n';
    out += '\n';
    const args = ['headers=headers'];
    if (input.bodyMode === 'formdata') {
      out += 'files = [\n';
      for (const entry of input.form) {
        out += '  (' + sq(entry.key) + ', (None, ' + sq(entry.value) + ')),\n';
      }
      out += ']\n';
      args.push('files=files');
    } else if (input.bodyMode === 'urlencoded') {
      out += 'payload = {\n';
      for (const entry of input.form) {
        out += '  ' + sq(entry.key) + ': ' + sq(entry.value) + ',\n';
      }
      out += '}\n';
      args.push('data=payload');
    } else if (input.bodyText !== '') {
      out += 'payload = ' + dq(input.bodyText) + '\n';
      args.push('data=payload');
    }
    out += 'headers = {\n';
    for (const header of input.headers) {
      if (input.bodyMode === 'formdata' && header.key.toLowerCase() === 'content-type') continue;
      out += '  ' + sq(header.key) + ': ' + sq(header.value) + ',\n';
    }
    out += '}\n';
    out += '\n';
    out += 'response = requests.request(' + dq(input.method) + ', url, ' + args.join(', ') + ')\n';
    out += '\n';
    out += 'print(response.text)';
    return out;
  }

  function pythonHttpClient(input) {
    const parts = splitUrl(input.url);
    const connClass = parts.scheme === 'https' ? 'http.client.HTTPSConnection' : 'http.client.HTTPConnection';
    const connArgs = parts.port === '' ? dq(parts.host) : dq(parts.host) + ', ' + parts.port;
    let out = 'import http.client\n';
    out += '\n';
    out += 'conn = ' + connClass + '(' + connArgs + ')\n';
    let payloadVar = "''";
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      out += 'payload = ' + dq(input.formEncoded) + '\n';
      payloadVar = 'payload';
    } else if (input.bodyText !== '') {
      out += 'payload = ' + dq(input.bodyText) + '\n';
      payloadVar = 'payload';
    }
    out += 'headers = {\n';
    for (const header of input.headers) {
      out += '  ' + sq(header.key) + ': ' + sq(header.value) + ',\n';
    }
    out += '}\n';
    out += 'conn.request(' + dq(input.method) + ', ' + dq(parts.pathAndQuery) + ', ' + payloadVar + ', headers)\n';
    out += 'res = conn.getresponse()\n';
    out += 'data = res.read()\n';
    out += 'print(data.decode("utf-8"))';
    return out;
  }

  function go(input) {
    let out = 'package main\n';
    out += '\n';
    out += 'import (\n';
    out += '  "fmt"\n';
    out += '  "io"\n';
    out += '  "net/http"\n';
    const usesPayload = input.hasPayload;
    if (usesPayload) out += '  "strings"\n';
    out += ')\n';
    out += '\n';
    out += 'func main() {\n';
    out += '  url := ' + dq(input.url) + '\n';
    out += '  method := ' + dq(input.method) + '\n';
    out += '\n';
    if (usesPayload) {
      const payload = input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded'
        ? input.formEncoded : input.bodyText;
      out += '  payload := strings.NewReader(' + dq(payload) + ')\n';
      out += '\n';
      out += '  client := &http.Client{}\n';
      out += '  req, err := http.NewRequest(method, url, payload)\n';
    } else {
      out += '  client := &http.Client{}\n';
      out += '  req, err := http.NewRequest(method, url, nil)\n';
    }
    out += '\n';
    out += '  if err != nil {\n';
    out += '    fmt.Println(err)\n';
    out += '    return\n';
    out += '  }\n';
    for (const header of input.headers) {
      out += '  req.Header.Add(' + dq(header.key) + ', ' + dq(header.value) + ')\n';
    }
    out += '\n';
    out += '  res, err := client.Do(req)\n';
    out += '  if err != nil {\n';
    out += '    fmt.Println(err)\n';
    out += '    return\n';
    out += '  }\n';
    out += '  defer res.Body.Close()\n';
    out += '\n';
    out += '  body, err := io.ReadAll(res.Body)\n';
    out += '  if err != nil {\n';
    out += '    fmt.Println(err)\n';
    out += '    return\n';
    out += '  }\n';
    out += '  fmt.Println(string(body))\n';
    out += '}';
    return out;
  }

  function javaOkHttp(input) {
    let out = 'OkHttpClient client = new OkHttpClient().newBuilder()\n';
    out += '  .build();\n';
    const mediaType = input.headerValue('Content-Type');
    if (input.bodyMode === 'formdata') {
      out += 'RequestBody body = new MultipartBody.Builder()\n';
      out += '  .setType(MultipartBody.FORM)\n';
      for (const entry of input.form) {
        out += '  .addFormDataPart(' + dq(entry.key) + ', ' + dq(entry.value) + ')\n';
      }
      out += '  .build();\n';
    } else if (input.bodyMode === 'urlencoded') {
      out += 'RequestBody body = new FormBody.Builder()\n';
      for (const entry of input.form) {
        out += '  .add(' + dq(entry.key) + ', ' + dq(entry.value) + ')\n';
      }
      out += '  .build();\n';
    } else if (input.hasPayload) {
      out += 'MediaType mediaType = MediaType.parse(' + dq(mediaType !== null ? mediaType : 'text/plain') + ');\n';
      out += 'RequestBody body = RequestBody.create(mediaType, ' + dq(input.bodyText) + ');\n';
    } else {
      out += 'RequestBody body = RequestBody.create("", null);\n';
    }
    out += 'Request request = new Request.Builder()\n';
    out += '  .url(' + dq(input.url) + ')\n';
    out += '  .method(' + dq(input.method) + ', body)\n';
    for (const header of input.headers) {
      out += '  .addHeader(' + dq(header.key) + ', ' + dq(header.value) + ')\n';
    }
    out += '  .build();\n';
    out += 'Response response = client.newCall(request).execute();';
    return out;
  }

  function javaUnirest(input) {
    let out = 'Unirest.setTimeouts(0, 0);\n';
    out += 'HttpResponse<String> response = Unirest.' + input.method.toLowerCase() + '(' + dq(input.url) + ')';
    for (const header of input.headers) {
      out += '\n  .header(' + dq(header.key) + ', ' + dq(header.value) + ')';
    }
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      for (const entry of input.form) {
        out += '\n  .field(' + dq(entry.key) + ', ' + dq(entry.value) + ')';
      }
    } else if (input.bodyText !== '') {
      out += '\n  .body(' + dq(input.bodyText) + ')';
    }
    out += '\n  .asString();';
    return out;
  }

  function csharpMethod(method) {
    const map = {
      GET: 'Get', POST: 'Post', PUT: 'Put', PATCH: 'Patch',
      DELETE: 'Delete', HEAD: 'Head', OPTIONS: 'Options',
    };
    return map[method] || 'Get';
  }

  function csharpRestSharp(input) {
    const verbatim = value => '@"' + value.split('"').join('""') + '"';
    let out = 'var options = new RestClientOptions(' + verbatim(input.url) + ');\n';
    out += 'var client = new RestClient(options);\n';
    out += 'var request = new RestRequest("", Method.' + csharpMethod(input.method) + ');\n';
    for (const header of input.headers) {
      if (input.bodyMode === 'formdata' && header.key.toLowerCase() === 'content-type') continue;
      out += 'request.AddHeader(' + verbatim(header.key) + ', ' + verbatim(header.value) + ');\n';
    }
    if (input.bodyMode === 'formdata') {
      for (const entry of input.form) {
        out += 'request.AddParameter(' + verbatim(entry.key) + ', ' + verbatim(entry.value) + ');\n';
      }
      out += 'request.AlwaysMultipartFormData = true;\n';
    } else if (input.bodyMode === 'urlencoded') {
      for (const entry of input.form) {
        out += 'request.AddParameter(' + verbatim(entry.key) + ', ' + verbatim(entry.value) + ');\n';
      }
    } else if (input.bodyText !== '') {
      const format = input.bodyIsJson ? 'DataFormat.Json' : 'DataFormat.None';
      out += 'request.AddStringBody(' + verbatim(input.bodyText) + ', ' + format + ');\n';
    }
    out += 'RestResponse response = await client.ExecuteAsync(request);\n';
    out += 'Console.WriteLine(response.Content);';
    return out;
  }

  function cLibcurl(input) {
    let out = 'CURL *curl;\n';
    out += 'CURLcode res;\n';
    out += 'curl = curl_easy_init();\n';
    out += 'if(curl) {\n';
    out += '  curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, ' + dq(input.method) + ');\n';
    out += '  curl_easy_setopt(curl, CURLOPT_URL, ' + dq(input.url) + ');\n';
    out += '  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);\n';
    out += '  curl_easy_setopt(curl, CURLOPT_DEFAULT_PROTOCOL, "https");\n';
    out += '  struct curl_slist *headers = NULL;\n';
    for (const header of input.headers) {
      out += '  headers = curl_slist_append(headers, ' + dq(header.key + ': ' + header.value) + ');\n';
    }
    out += '  curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);\n';
    if (input.bodyMode === 'formdata') {
      out += '  curl_mime *mime;\n';
      out += '  curl_mimepart *part;\n';
      out += '  mime = curl_mime_init(curl);\n';
      for (const entry of input.form) {
        out += '  part = curl_mime_addpart(mime);\n';
        out += '  curl_mime_name(part, ' + dq(entry.key) + ');\n';
        out += '  curl_mime_data(part, ' + dq(entry.value) + ', CURL_ZERO_TERMINATED);\n';
      }
      out += '  curl_easy_setopt(curl, CURLOPT_MIMEPOST, mime);\n';
    } else if (input.hasPayload) {
      const payload = input.bodyMode === 'urlencoded' ? input.formEncoded : input.bodyText;
      out += '  const char *data = ' + dq(payload) + ';\n';
      out += '  curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);\n';
    }
    out += '  res = curl_easy_perform(curl);\n';
    out += '}\n';
    out += 'curl_easy_cleanup(curl);';
    return out;
  }

  function phpCurl(input) {
    let out = '<?php\n';
    out += '$curl = curl_init();\n';
    out += '\n';
    out += 'curl_setopt_array($curl, array(\n';
    out += '  CURLOPT_URL => ' + sq(input.url) + ',\n';
    out += '  CURLOPT_RETURNTRANSFER => true,\n';
    out += "  CURLOPT_ENCODING => '',\n";
    out += '  CURLOPT_MAXREDIRS => 10,\n';
    out += '  CURLOPT_TIMEOUT => 0,\n';
    out += '  CURLOPT_FOLLOWLOCATION => true,\n';
    out += '  CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_1_1,\n';
    out += '  CURLOPT_CUSTOMREQUEST => ' + sq(input.method) + ',\n';
    if (input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded') {
      out += '  CURLOPT_POSTFIELDS => array(\n';
      for (const entry of input.form) {
        out += '    ' + sq(entry.key) + ' => ' + sq(entry.value) + ',\n';
      }
      out += '  ),\n';
    } else if (input.bodyText !== '') {
      out += '  CURLOPT_POSTFIELDS => ' + sq(input.bodyText) + ',\n';
    }
    if (input.headers.length > 0) {
      out += '  CURLOPT_HTTPHEADER => array(\n';
      for (const header of input.headers) {
        out += '    ' + sq(header.key + ': ' + header.value) + ',\n';
      }
      out += '  ),\n';
    }
    out += '));\n';
    out += '\n';
    out += '$response = curl_exec($curl);\n';
    out += '\n';
    out += 'curl_close($curl);\n';
    out += 'echo $response;';
    return out;
  }

  function phpGuzzle(input) {
    let out = '<?php\n';
    out += '$client = new \\GuzzleHttp\\Client();\n';
    out += '\n';
    out += '$response = $client->request(' + sq(input.method) + ', ' + sq(input.url) + ', [\n';
    if (input.headers.length > 0) {
      out += "  'headers' => [\n";
      for (const header of input.headers) {
        out += '    ' + sq(header.key) + ' => ' + sq(header.value) + ',\n';
      }
      out += '  ],\n';
    }
    if (input.bodyMode === 'formdata') {
      out += "  'multipart' => [\n";
      for (const entry of input.form) {
        out += "    ['name' => " + sq(entry.key) + ", 'contents' => " + sq(entry.value) + '],\n';
      }
      out += '  ],\n';
    } else if (input.bodyMode === 'urlencoded') {
      out += "  'form_params' => [\n";
      for (const entry of input.form) {
        out += '    ' + sq(entry.key) + ' => ' + sq(entry.value) + ',\n';
      }
      out += '  ],\n';
    } else if (input.bodyText !== '') {
      out += "  'body' => " + sq(input.bodyText) + ',\n';
    }
    out += ']);\n';
    out += '\n';
    out += 'echo $response->getBody();';
    return out;
  }

  function rubyMethod(method) {
    const map = {
      GET: 'Get', POST: 'Post', PUT: 'Put', PATCH: 'Patch',
      DELETE: 'Delete', HEAD: 'Head', OPTIONS: 'Options',
    };
    return map[method] || 'Get';
  }

  function ruby(input) {
    const parts = splitUrl(input.url);
    let out = 'require "uri"\n';
    out += 'require "net/http"\n';
    out += '\n';
    out += 'url = URI(' + dq(input.url) + ')\n';
    out += '\n';
    out += 'http = Net::HTTP.new(url.host, url.port);\n';
    if (parts.scheme === 'https') out += 'http.use_ssl = true\n';
    out += '\n';
    out += 'request = Net::HTTP::' + rubyMethod(input.method) + '.new(url)\n';
    for (const header of input.headers) {
      if (input.bodyMode === 'formdata' && header.key.toLowerCase() === 'content-type') continue;
      out += 'request[' + dq(header.key) + '] = ' + dq(header.value) + '\n';
    }
    if (input.bodyMode === 'formdata') {
      out += 'request.set_form([\n';
      for (const entry of input.form) {
        out += '  [' + dq(entry.key) + ', ' + dq(entry.value) + '],\n';
      }
      out += "], 'multipart/form-data')\n";
    } else if (input.bodyMode === 'urlencoded') {
      out += 'request.set_form_data({\n';
      for (const entry of input.form) {
        out += '  ' + dq(entry.key) + ' => ' + dq(entry.value) + ',\n';
      }
      out += '})\n';
    } else if (input.bodyText !== '') {
      out += 'request.body = ' + dq(input.bodyText) + '\n';
    }
    out += '\n';
    out += 'response = http.request(request)\n';
    out += 'puts response.read_body';
    return out;
  }

  function swift(input) {
    let out = 'import Foundation\n';
    out += '#if canImport(FoundationNetworking)\n';
    out += 'import FoundationNetworking\n';
    out += '#endif\n';
    out += '\n';
    out += 'var request = URLRequest(url: URL(string: ' + dq(input.url) + ')!,\n';
    out += '  timeoutInterval: Double.infinity)\n';
    for (const header of input.headers) {
      out += 'request.addValue(' + dq(header.value) + ', forHTTPHeaderField: ' + dq(header.key) + ')\n';
    }
    out += '\n';
    out += 'request.httpMethod = ' + dq(input.method) + '\n';
    if (input.hasPayload) {
      const payload = input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded'
        ? input.formEncoded : input.bodyText;
      out += '\n';
      out += 'let parameters = ' + dq(payload) + '\n';
      out += 'request.httpBody = parameters.data(using: .utf8)\n';
    }
    out += '\n';
    out += 'let task = URLSession.shared.dataTask(with: request) { data, response, error in\n';
    out += '  guard let data = data else {\n';
    out += '    print(String(describing: error))\n';
    out += '    return\n';
    out += '  }\n';
    out += '  print(String(data: data, encoding: .utf8)!)\n';
    out += '}\n';
    out += '\n';
    out += 'task.resume()';
    return out;
  }

  function objc(input) {
    const ns = value => '@' + dq(value);
    let out = '#import <Foundation/Foundation.h>\n';
    out += '\n';
    if (input.headers.length > 0) {
      out += 'NSDictionary *headers = @{\n';
      for (let i = 0; i < input.headers.length; i++) {
        const header = input.headers[i];
        out += '  ' + ns(header.key) + ': ' + ns(header.value) + (i === input.headers.length - 1 ? '' : ',') + '\n';
      }
      out += '};\n';
      out += '\n';
    }
    if (input.hasPayload) {
      const payload = input.bodyMode === 'formdata' || input.bodyMode === 'urlencoded'
        ? input.formEncoded : input.bodyText;
      out += 'NSData *postData = [[NSData alloc] initWithData:[' + ns(payload) + ' dataUsingEncoding:NSUTF8StringEncoding]];\n';
      out += '\n';
    }
    out += 'NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:' + ns(input.url) + ']\n';
    out += '  cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:10.0];\n';
    out += '[request setHTTPMethod:' + ns(input.method) + '];\n';
    if (input.headers.length > 0) out += '[request setAllHTTPHeaderFields:headers];\n';
    if (input.hasPayload) out += '[request setHTTPBody:postData];\n';
    out += '\n';
    out += 'NSURLSession *session = [NSURLSession sharedSession];\n';
    out += 'NSURLSessionDataTask *dataTask = [session dataTaskWithRequest:request\n';
    out += '  completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {\n';
    out += '    if (error) {\n';
    out += '      NSLog(@"%@", error);\n';
    out += '    } else {\n';
    out += '      NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;\n';
    out += '      NSLog(@"%@", httpResponse);\n';
    out += '    }\n';
    out += '}];\n';
    out += '[dataTask resume];';
    return out;
  }

  const languages = [
    { id: 'curl', label: 'cURL', generate: curl },
    { id: 'http', label: 'HTTP', generate: httpRaw },
    { id: 'wget', label: 'Shell (wget)', generate: wget },
    { id: 'httpie', label: 'Shell (HTTPie)', generate: httpie },
    { id: 'powershell', label: 'PowerShell (RestMethod)', generate: powershell },
    { id: 'js-fetch', label: 'JavaScript (Fetch)', generate: jsFetch },
    { id: 'js-xhr', label: 'JavaScript (XHR)', generate: jsXhr },
    { id: 'jquery', label: 'jQuery (Ajax)', generate: jquery },
    { id: 'node-axios', label: 'NodeJS (Axios)', generate: nodeAxios },
    { id: 'node-native', label: 'NodeJS (Native)', generate: nodeNative },
    { id: 'dart-http', label: 'Dart (http)', generate: dartHttp },
    { id: 'python-requests', label: 'Python (Requests)', generate: pythonRequests },
    { id: 'python-http', label: 'Python (http.client)', generate: pythonHttpClient },
    { id: 'go', label: 'Go (Native)', generate: go },
    { id: 'java-okhttp', label: 'Java (OkHttp)', generate: javaOkHttp },
    { id: 'java-unirest', label: 'Java (Unirest)', generate: javaUnirest },
    { id: 'csharp', label: 'C# (RestSharp)', generate: csharpRestSharp },
    { id: 'c-libcurl', label: 'C (libcurl)', generate: cLibcurl },
    { id: 'php-curl', label: 'PHP (cURL)', generate: phpCurl },
    { id: 'php-guzzle', label: 'PHP (Guzzle)', generate: phpGuzzle },
    { id: 'ruby', label: 'Ruby (Net::HTTP)', generate: ruby },
    { id: 'swift', label: 'Swift (URLSession)', generate: swift },
    { id: 'objc', label: 'Objective-C (NSURLSession)', generate: objc },
  ];

  function languageById(id) {
    return languages.find(l => l.id === id) || null;
  }

  return { languages, languageById, inputFromPostman, inputFromParts, splitUrl, makeInput };
})();

if (typeof module !== 'undefined' && module.exports) module.exports = PbSnippets;