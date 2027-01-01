import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/update/update_service.dart';

void main() {
  group('normalizeVersion & compareSemVer', () {
    test('ignores leading v/V and +build metadata', () {
      expect(normalizeVersion('v1.2.3+45'), '1.2.3');
      expect(normalizeVersion('V2.0.0+1'), '2.0.0');
      expect(compareSemVer('v1.2.3+10', '1.2.3+99'), 0);
      expect(compareSemVer('V1.2.3', '1.2.3'), 0);
    });

    test('handles multi-digit minor and patch segments numerically', () {
      expect(compareSemVer('1.10.0', '1.2.0'), greaterThan(0));
      expect(compareSemVer('1.0.10', '1.0.2'), greaterThan(0));
      expect(compareSemVer('2.0.0', '1.99.99'), greaterThan(0));
      expect(compareSemVer('1.2.0', '1.10.0'), lessThan(0));
    });

    test('orders prerelease versions below stable and compares prerelease tags', () {
      expect(compareSemVer('1.0.0-beta.1', '1.0.0'), lessThan(0));
      expect(compareSemVer('1.0.0', '1.0.0-beta.1'), greaterThan(0));
      expect(compareSemVer('1.0.0-alpha', '1.0.0-alpha.1'), lessThan(0));
      expect(compareSemVer('1.0.0-alpha.1', '1.0.0-beta'), lessThan(0));
      expect(compareSemVer('1.0.0-beta.2', '1.0.0-beta.11'), lessThan(0));
      expect(compareSemVer('1.0.0-rc.1+5', '1.0.0-rc.1+9'), 0);
    });
  });

  group('parseGitHubReleaseJson', () {
    test('extracts tag, body, html_url and first verified .apk asset', () {
      final info = UpdateService.parseGitHubReleaseJson(
        {
          'tag_name': 'v1.2.0',
          'body': '- Bug fixes\n- Faster sync',
          'html_url': 'https://github.com/Any-craft/Dolo/releases/tag/v1.2.0',
          'assets': [
            {
              'name': 'checksums.txt',
              'browser_download_url':
                  'https://github.com/Any-craft/Dolo/releases/download/v1.2.0/checksums.txt',
            },
            {
              'name': 'Dolo-v1.2.0.apk',
              'browser_download_url':
                  'https://github.com/Any-craft/Dolo/releases/download/v1.2.0/Dolo-v1.2.0.apk',
            },
          ],
        },
        currentVersion: '1.0.0+1',
      );

      expect(info, isNotNull);
      expect(info!.currentVersion, '1.0.0');
      expect(info.latestVersion, '1.2.0');
      expect(info.tagName, 'v1.2.0');
      expect(info.releaseNotes, '- Bug fixes\n- Faster sync');
      expect(
        info.downloadUrl,
        'https://github.com/Any-craft/Dolo/releases/download/v1.2.0/Dolo-v1.2.0.apk',
      );
      expect(
        info.releaseUrl,
        'https://github.com/Any-craft/Dolo/releases/tag/v1.2.0',
      );
    });

    test('falls back to canonical GitHub APK URL when assets omit .apk or use untrusted host', () {
      final info = UpdateService.parseGitHubReleaseJson(
        {
          'tag_name': 'v1.3.0',
          'body': 'Release notes',
          'assets': [
            {
              'name': 'evil.apk',
              'browser_download_url': 'https://evil.example.com/evil.apk',
            },
          ],
        },
        currentVersion: '1.0.0',
      );

      expect(info, isNotNull);
      expect(
        info!.downloadUrl,
        'https://github.com/Any-craft/Dolo/releases/download/v1.3.0/Dolo-v1.3.0.apk',
      );
    });

    test('returns null when tag_name is missing', () {
      expect(
        UpdateService.parseGitHubReleaseJson(const {}, currentVersion: '1.0.0'),
        isNull,
      );
    });
  });

  group('parseRedirectLocation', () {
    test('parses tag from GitHub /releases/tag/<tag> Location header and builds APK URL', () {
      final info = UpdateService.parseRedirectLocation(
        'https://github.com/Any-craft/Dolo/releases/tag/v2.1.4',
        currentVersion: '1.0.0',
      );

      expect(info, isNotNull);
      expect(info!.tagName, 'v2.1.4');
      expect(info.latestVersion, '2.1.4');
      expect(
        info.downloadUrl,
        'https://github.com/Any-craft/Dolo/releases/download/v2.1.4/Dolo-v2.1.4.apk',
      );
      expect(
        info.releaseUrl,
        'https://github.com/Any-craft/Dolo/releases/tag/v2.1.4',
      );
    });

    test('rejects Location headers without /releases/tag/<tag>', () {
      expect(
        UpdateService.parseRedirectLocation(
          'https://github.com/Any-craft/Dolo/releases',
          currentVersion: '1.0.0',
        ),
        isNull,
      );
    });
  });

  group('UpdateService.checkForUpdate end-to-end', () {
    late HttpServer server;
    var apiStatusCode = 200;
    Map<String, dynamic> apiPayload = const {};
    String? redirectLocation;

    setUp(() async {
      apiStatusCode = 200;
      apiPayload = const {};
      redirectLocation = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/api/latest') {
          req.response.statusCode = apiStatusCode;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(apiPayload));
          await req.response.close();
        } else if (req.uri.path == '/web/latest' && req.method == 'HEAD') {
          if (redirectLocation != null) {
            req.response.statusCode = HttpStatus.found;
            req.response.headers.set(HttpHeaders.locationHeader, redirectLocation!);
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
        } else {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('returns updateAvailable, notifies once, and respects dismissal', () async {
      apiPayload = {
        'tag_name': 'v1.1.0',
        'body': 'Improved sync',
        'html_url': 'https://github.com/Any-craft/Dolo/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'Dolo-v1.1.0.apk',
            'browser_download_url':
                'https://github.com/Any-craft/Dolo/releases/download/v1.1.0/Dolo-v1.1.0.apk',
          },
        ],
      };

      final settings = <String, String>{};
      var notifyCount = 0;
      final service = UpdateService(
        versionProvider: () async => '1.0.0',
        readSetting: (k) async => settings[k],
        writeSetting: (k, v) async => settings[k] = v,
        notifyCallback: ({required title, required body}) async => notifyCount++,
        apiUri: Uri.http(server.address.host, '/api/latest').replace(port: server.port),
        webUri: Uri.http(server.address.host, '/web/latest').replace(port: server.port),
      );

      final first = await service.checkForUpdate(
        respectDismissed: true,
        notifyIfNew: true,
      );
      expect(first.hasUpdate, isTrue);
      expect(first.update!.latestVersion, '1.1.0');
      expect(notifyCount, 1);

      // Second check does not re-notify for the same version.
      await service.checkForUpdate(respectDismissed: true, notifyIfNew: true);
      expect(notifyCount, 1);

      // Dismissing suppresses automatic check but not manual check.
      await service.dismissVersion('v1.1.0');
      final afterDismissAuto = await service.checkForUpdate(
        respectDismissed: true,
        notifyIfNew: false,
      );
      expect(afterDismissAuto.status, UpdateCheckStatus.upToDate);

      final afterDismissManual = await service.checkForUpdate(
        respectDismissed: false,
        notifyIfNew: false,
      );
      expect(afterDismissManual.hasUpdate, isTrue);
    });

    test('falls back to HEAD redirect Location when GitHub API returns 403 rate limit', () async {
      apiStatusCode = HttpStatus.forbidden;
      apiPayload = {'message': 'API rate limit exceeded'};
      redirectLocation = 'https://github.com/Any-craft/Dolo/releases/tag/v1.4.0';

      final service = UpdateService(
        versionProvider: () async => '1.0.0',
        readSetting: (_) async => null,
        writeSetting: (_, __) async {},
        notifyCallback: ({required title, required body}) async {},
        apiUri: Uri.http(server.address.host, '/api/latest').replace(port: server.port),
        webUri: Uri.http(server.address.host, '/web/latest').replace(port: server.port),
      );

      final res = await service.checkForUpdate();
      expect(res.hasUpdate, isTrue);
      expect(res.update!.tagName, 'v1.4.0');
      expect(
        res.update!.downloadUrl,
        'https://github.com/Any-craft/Dolo/releases/download/v1.4.0/Dolo-v1.4.0.apk',
      );
    });
  });
}
