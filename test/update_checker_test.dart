import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/core/updater/update_checker.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

void main() {
  group('UpdateChecker 版本比对与检查测试', () {
    test('默认仓库配置指向 Kuchiki-Touko-Sama/Shiori', () {
      final checker = UpdateChecker(dio: Dio());
      expect(checker.repoOwner, ShioriMetadata.repoOwner);
      expect(checker.repoOwner, 'Kuchiki-Touko-Sama');
      expect(checker.repoName, 'Shiori');
      expect(
        checker.releasesPageUrl,
        'https://github.com/Kuchiki-Touko-Sama/Shiori/releases',
      );
    });

    test('语义化版本号比较覆盖多位数、v 前缀、构建号与预发布标签', () {
      expect(UpdateChecker.compareVersion('1.0.1', '1.0.0'), 1);
      expect(UpdateChecker.compareVersion('v1.0.10', '1.0.2'), 1);
      expect(UpdateChecker.compareVersion('v1.0.0+2', '1.0.0'), 0);
      expect(UpdateChecker.compareVersion('1.0.0', '1.0.1'), -1);
      expect(UpdateChecker.compareVersion('1.0.1', '1.0.1-beta.1'), 1);
      expect(UpdateChecker.compareVersion('1.0.1-beta.1', '1.0.1'), -1);
      expect(UpdateChecker.compareVersion('1.0.1-beta.2', '1.0.1-beta.1'), 1);
      expect(UpdateChecker.compareVersion('1.0.1-rc.1', '1.0.1-beta.9'), 1);
    });

    test('检测到新版本时优先提取 .apk 下载链接并解析更新日志', () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) {
          expect(
            options.path,
            'https://api.github.com/repos/Kuchiki-Touko-Sama/Shiori/releases/latest',
          );
          final body = jsonEncode({
            'tag_name': 'v1.2.0',
            'body': '新增关于页与自动构建工作流',
            'published_at': '2026-12-07T08:00:00Z',
            'html_url': 'https://github.com/Kuchiki-Touko-Sama/Shiori/releases/tag/v1.2.0',
            'assets': [
              {
                'name': 'Shiori-v1.2.0-arm64-v8a.apk.sha256',
                'browser_download_url': 'https://example.com/app.sha256',
              },
              {
                'name': 'Shiori-v1.2.0-arm64-v8a.apk',
                'browser_download_url': 'https://example.com/Shiori-v1.2.0.apk',
              },
            ],
          });
          return ResponseBody.fromString(
            body,
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      final checker = UpdateChecker(dio: dio);
      final result = await checker.check();

      expect(result.hasUpdate, isTrue);
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.currentVersion, '1.0.0');
      expect(result.latestVersion, '1.2.0');
      expect(result.releaseNotes, '新增关于页与自动构建工作流');
      expect(result.downloadUrl, 'https://example.com/Shiori-v1.2.0.apk');
      expect(
        result.releaseUrl,
        'https://github.com/Kuchiki-Touko-Sama/Shiori/releases/tag/v1.2.0',
      );
    });

    test('远端版本不高于本地版本时返回已是最新', () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((_) {
          return ResponseBody.fromString(
            jsonEncode({'tag_name': 'v1.0.0', 'body': 'Initial release'}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      final checker = UpdateChecker(dio: dio);
      final result = await checker.check();

      expect(result.hasUpdate, isFalse);
      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.latestVersion, '1.0.0');
    });

    test('仓库尚无 Release（404）时返回 noReleases 状态', () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) {
          throw DioException.badResponse(
            statusCode: 404,
            requestOptions: options,
            response: Response(requestOptions: options, statusCode: 404),
          );
        });

      final checker = UpdateChecker(dio: dio);
      final result = await checker.check();

      expect(result.hasUpdate, isFalse);
      expect(result.status, UpdateCheckStatus.noReleases);
      expect(result.currentVersion, '1.0.0');
      expect(result.latestVersion, '1.0.0');
    });

    test('正确处理网络异常时的默认返回值与 error 状态', () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter((options) {
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'offline',
          );
        });

      final checker = UpdateChecker(dio: dio);
      final result = await checker.check();

      expect(result.hasUpdate, isFalse);
      expect(result.status, UpdateCheckStatus.error);
      expect(result.currentVersion, '1.0.0');
      expect(result.latestVersion, '1.0.0');
      expect(result.errorMessage, isNotNull);
    });
  });
}
