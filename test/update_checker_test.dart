import 'package:flutter_test/flutter_test.dart';
import 'package:postbaby/update/app_version.dart';
import 'package:postbaby/update/update_checker.dart';

void main() {
  test('版本解析与比较', () {
    expect(parseVersionParts('v1.0.14'), [1, 0, 14]);
    expect(parseVersionParts('1.2.3'), [1, 2, 3]);
    expect(parseVersionParts('1.2'), isNull);
    expect(parseVersionParts('1.2.x'), isNull);
    expect(compareVersions('1.0.14', 'v1.0.13'), greaterThan(0));
    expect(compareVersions('1.1.0', '1.0.99'), greaterThan(0));
    expect(compareVersions('v2.0.0', '2.0.0'), 0);
    expect(compareVersions('bad', '1.0.0'), 0);
  });

  test('只有更高版本才更新，坏值一律不更新', () {
    expect(shouldUpdate('v1.0.13', '1.0.14', null), isTrue);
    expect(shouldUpdate('1.0.14', '1.0.14', null), isFalse);
    expect(shouldUpdate('1.0.14', '1.0.13', null), isFalse);
    expect(shouldUpdate('', '1.0.14', null), isFalse);
    expect(shouldUpdate('1.0.14', '', null), isFalse);
  });

  test('跳过只压住该版本，更新的新版恢复提醒，坏跳过值忽略', () {
    expect(shouldUpdate('1.0.13', '1.0.14', '1.0.14'), isFalse);
    expect(shouldUpdate('1.0.13', '1.0.15', '1.0.14'), isTrue);
    expect(shouldUpdate('1.0.13', '1.0.14', '1.0.13'), isTrue);
    expect(shouldUpdate('1.0.13', '1.0.14', 'bad'), isTrue);
    expect(shouldUpdate('1.0.13', 'v1.0.14', 'v1.0.14'), isFalse);
  });

  test('pubspec 文本解析当前版本', () {
    expect(parseAppVersion('name: postbaby\nversion: 1.0.14+15\n'), 'v1.0.14');
    expect(parseAppVersion('name: postbaby\n'), '');
  });

  test('release json 解析与平台产物选择', () {
    final release = parseRelease({
      'tag_name': 'v1.0.14',
      'html_url': 'https://github.com/afret0/postBaby/releases/tag/v1.0.14',
      'assets': [
        {
          'name': 'postbaby_1.0.14.dmg',
          'browser_download_url': 'https://example.com/mac.dmg',
          'size': 100,
        },
        {
          'name': 'postbaby_1.0.14_windows.zip',
          'browser_download_url': 'https://example.com/win.zip',
          'size': 200,
        },
        {
          'name': 'postbaby_1.0.14_web.zip',
          'browser_download_url': 'https://example.com/web.zip',
          'size': 300,
        },
        {
          'name': 'postbaby_1.0.14_server_linux_amd64',
          'browser_download_url': 'https://example.com/server',
          'size': 400,
        },
      ],
    })!;
    expect(release.version, '1.0.14');
    expect(release.assetFor('macos')!.name, 'postbaby_1.0.14.dmg');
    expect(release.assetFor('windows')!.name, 'postbaby_1.0.14_windows.zip');
    expect(release.assetFor('linux'), isNull);
    expect(release.assetFor('web'), isNull);
    expect(parseRelease({'tag_name': 'nightly'}), isNull);
    expect(parseRelease({}), isNull);
  });
}