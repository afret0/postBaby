import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:postbaby/update/update_checker.dart';
import 'package:postbaby/update/update_download.dart';
import 'package:postbaby/update/update_mirror.dart';

const release = UpdateRelease(
  version: '9.9.9',
  pageUrl: 'https://example.com/release',
  assets: [
    UpdateAsset(name: 'postbaby_9.9.9.dmg', url: 'https://x/dmg', size: 100),
  ],
);

void main() {
  group('WebDAV 镜像', () {
    const asset = UpdateAsset(
        name: 'postbaby_9.9.9.dmg', url: 'https://github/x.dmg', size: 100);

    test('sha256 副文件自证不依赖 release; 无副文件回落大小比对; 404 回落', () async {
      var sidecarStatus = 200;
      var sidecarBody = 'a' * 64;
      var fileStatus = 200;
      var len = '100';
      final client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('.sha256')) {
          return http.Response(
              sidecarStatus == 200 ? sidecarBody : '', sidecarStatus);
        }
        expect(req.method, 'HEAD');
        expect(req.url.path, '/9.9.9/postbaby_9.9.9.dmg');
        return http.Response('', fileStatus,
            headers: fileStatus == 200 ? {'content-length': len} : {});
      });
      UpdateMirror.baseUrl = 'http://mirror.test';
      addTearDown(() => UpdateMirror.baseUrl = updateMirrorBase);
      const url = 'http://mirror.test/9.9.9/postbaby_9.9.9.dmg';

      len = '999';
      expect(await UpdateMirror.resolve('9.9.9', asset, client: client), url);

      sidecarStatus = 404;
      len = '100';
      expect(await UpdateMirror.resolve('9.9.9', asset, client: client), url);
      len = '99';
      expect(
          await UpdateMirror.resolve('9.9.9', asset, client: client), isNull);

      sidecarStatus = 200;
      sidecarBody = 'not-a-sha';
      len = '100';
      expect(await UpdateMirror.resolve('9.9.9', asset, client: client), url);

      fileStatus = 404;
      expect(
          await UpdateMirror.resolve('9.9.9', asset, client: client), isNull);
    });

    test('镜像命中时静默下载走镜像地址', () async {
      final urls = <String>[];
      final m = SilentUpdateDownload(
        installSupported: true,
        existingCheck: (n, s) async => null,
        mirrorResolve: (version, a) async => 'http://mirror/$version/${a.name}',
        downloader: (url, name, {required onProgress, required isCancelled}) {
          urls.add(url);
          onProgress(100, 100);
          return Future.value('/tmp/$name');
        },
      );
      m.ensureStarted(release);
      expect(await m.waitReady(), '/tmp/postbaby_9.9.9.dmg');
      expect(urls, ['http://mirror/9.9.9/postbaby_9.9.9.dmg']);
    });

    test('镜像下载失败自动回落 GitHub 直连', () async {
      final urls = <String>[];
      final m = SilentUpdateDownload(
        installSupported: true,
        existingCheck: (n, s) async => null,
        mirrorResolve: (version, a) async => 'http://mirror/$version/${a.name}',
        downloader: (url, name, {required onProgress, required isCancelled}) {
          urls.add(url);
          if (url.startsWith('http://mirror/')) {
            onProgress(40, 100);
            throw const HttpException('镜像断流');
          }
          onProgress(100, 100);
          return Future.value('/tmp/$name');
        },
      );
      m.ensureStarted(release);
      expect(await m.waitReady(), '/tmp/postbaby_9.9.9.dmg');
      expect(urls, ['http://mirror/9.9.9/postbaby_9.9.9.dmg', release.assets.first.url]);
      expect(m.error, isNull);
    });

    test('GitHub 直连也失败时错误 surfaced, 不无限重试', () async {
      var calls = 0;
      final m = SilentUpdateDownload(
        installSupported: true,
        existingCheck: (n, s) async => null,
        mirrorResolve: (version, a) async => 'http://mirror/$version/${a.name}',
        downloader: (url, name, {required onProgress, required isCancelled}) {
          calls++;
          throw const HttpException('都断了');
        },
      );
      m.ensureStarted(release);
      await expectLater(m.waitReady(), throwsA(isA<HttpException>()));
      expect(calls, 2);
      expect(m.error, isA<HttpException>());
    });

    group('版本检查', () {
      Map<String, dynamic> dirEntry(String type, String name, int size) =>
          {'path_type': type, 'name': name, 'size': size};

      MockClient mirrorClient({
        required List<Map<String, dynamic>> rootPaths,
        required Map<String, List<Map<String, dynamic>>> dirs,
        Map<String, dynamic>? githubLatest,
        int rootStatus = 200,
        List<String>? seen,
      }) {
        return MockClient((req) async {
          seen?.add(req.url.toString());
          if (req.url.host == 'api.github.com') {
            if (githubLatest == null) return http.Response('', 404);
            return http.Response.bytes(
                utf8.encode(jsonEncode(githubLatest)), 200);
          }
          final path = req.url.path;
          if (path == '/updates/postbaby/' || path == '/updates/postbaby') {
            if (rootStatus != 200) return http.Response('', rootStatus);
            return http.Response.bytes(
                utf8.encode(jsonEncode({'paths': rootPaths})), 200);
          }
          final ver = path.split('/').where((s) => s.isNotEmpty).last;
          final entries = dirs[ver];
          if (entries == null) return http.Response('', 404);
          return http.Response.bytes(
              utf8.encode(jsonEncode({'paths': entries})), 200);
        });
      }

      test('镜像最大版本目录+副文件齐全才成资产, URL 仍指 GitHub', () async {
        final seen = <String>[];
        final client = mirrorClient(
          seen: seen,
          rootPaths: [
            dirEntry('Dir', '1.0.9', 8),
            dirEntry('Dir', '1.0.80', 8),
            dirEntry('Dir', 'garbage', 8),
            dirEntry('File', 'notes.txt', 3),
          ],
          dirs: {
            '1.0.80': [
              dirEntry('File', 'postbaby_1.0.80.apk', 100),
              dirEntry('File', 'postbaby_1.0.80.apk.sha256', 65),
              dirEntry('File', 'postbaby_1.0.80.dmg', 200),
              dirEntry('File', 'postbaby_1.0.80.dmg.sha256', 65),
              dirEntry('File', 'postbaby_1.0.80_web.zip', 300),
              dirEntry('File', 'postbaby_1.0.80_windows.zip', 0),
              dirEntry('File', 'postbaby_1.0.80_windows.zip.sha256', 65),
            ],
          },
        );
        final mirrorRelease = await fetchLatestRelease(
            client: client, platform: 'macos');
        expect(mirrorRelease, isNotNull);
        expect(mirrorRelease!.version, '1.0.80');
        expect(mirrorRelease.assets.map((a) => a.name),
            ['postbaby_1.0.80.apk', 'postbaby_1.0.80.dmg']);
        expect(mirrorRelease.assetFor('macos')!.url,
            '$updateRepoDownloadBase/v1.0.80/postbaby_1.0.80.dmg');
        expect(mirrorRelease.assetFor('macos')!.size, 200);
        expect(seen.where((u) => u.contains('api.github.com')), isEmpty);
      });

      test('镜像缺当前平台完整包回落 GitHub', () async {
        final seen = <String>[];
        final client = mirrorClient(
          seen: seen,
          rootPaths: [dirEntry('Dir', '1.0.80', 8)],
          dirs: {
            '1.0.80': [
              dirEntry('File', 'postbaby_1.0.80.apk', 100),
              dirEntry('File', 'postbaby_1.0.80.apk.sha256', 65),
            ],
          },
          githubLatest: {
            'tag_name': 'v1.0.79',
            'assets': [
              {
                'name': 'postbaby_1.0.79_windows.zip',
                'browser_download_url': 'https://github/x.zip',
                'size': 5,
              }
            ],
          },
        );
        final mirrorRelease = await fetchLatestRelease(
            client: client, platform: 'windows');
        expect(mirrorRelease!.version, '1.0.79');
        expect(seen.last, contains('api.github.com'));
      });

      test('镜像列举失败回落 GitHub', () async {
        final client = mirrorClient(
          rootStatus: 500,
          rootPaths: const [],
          dirs: const {},
          githubLatest: {
            'tag_name': 'v1.0.79',
            'assets': [
              {
                'name': 'postbaby_1.0.79.dmg',
                'browser_download_url': 'https://github/x.dmg',
                'size': 5,
              }
            ],
          },
        );
        final mirrorRelease = await fetchLatestRelease(
            client: client, platform: 'macos');
        expect(mirrorRelease!.version, '1.0.79');
      });

      test('镜像无副文件不算完整包, 全缺回落 GitHub', () async {
        final client = mirrorClient(
          rootPaths: [dirEntry('Dir', '1.0.80', 8)],
          dirs: {
            '1.0.80': [dirEntry('File', 'postbaby_1.0.80.apk', 100)],
          },
          githubLatest: {'tag_name': 'v1.0.79', 'assets': []},
        );
        final mirrorRelease = await fetchLatestRelease(
            client: client, platform: 'macos');
        expect(mirrorRelease!.version, '1.0.79');
      });
    });
  });
}
