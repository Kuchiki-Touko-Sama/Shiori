import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/network/dio_client.dart';
import 'package:shiori/core/platform/app_platform_service.dart';

/// 版本检查结果状态。
enum UpdateCheckStatus {
  /// 已是最新版本。
  upToDate,

  /// 检测到可更新的新版本。
  updateAvailable,

  /// 仓库暂未发布任何 Release。
  noReleases,

  /// 网络请求失败、限流或响应异常。
  error,
}

/// 版本更新信息。
@immutable
class UpdateInfo {
  const UpdateInfo({
    required this.hasUpdate,
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
    this.downloadUrl,
    this.releaseUrl,
    this.publishedAt,
    this.status = UpdateCheckStatus.upToDate,
    this.errorMessage,
  });

  final bool hasUpdate;
  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final String? downloadUrl;
  final String? releaseUrl;
  final String? publishedAt;
  final UpdateCheckStatus status;
  final String? errorMessage;
}

/// GitHub Releases 版本检查服务。
class UpdateChecker {
  const UpdateChecker({
    required this.dio,
    this.currentVersion = AppPackageInfo.fallbackVersion,
    this.repoOwner = ShioriMetadata.repoOwner,
    this.repoName = ShioriMetadata.repoName,
  });

  final Dio dio;
  final String currentVersion;
  final String repoOwner;
  final String repoName;

  /// GitHub Releases 列表页地址。
  String get releasesPageUrl =>
      'https://github.com/$repoOwner/$repoName/releases';

  /// 检查 GitHub Releases 最新版本。
  Future<UpdateInfo> check() async {
    final url =
        'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

    try {
      final response = await dio.get<Map<String, dynamic>>(
        url,
        options: Options(
          headers: const {'Accept': 'application/vnd.github.v3+json'},
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ),
      );

      final data = response.data;
      if (data != null) {
        final rawTag = (data['tag_name'] as String? ?? '').trim();
        final tagName = rawTag.replaceFirst(RegExp('^[vV]'), '');
        final rawBody = (data['body'] as String? ?? '').trim();
        final body = rawBody.isNotEmpty ? rawBody : '暂无更新日志';
        final publishedAt = data['published_at'] as String?;
        final htmlUrl = data['html_url'] as String?;

        String? apkDownloadUrl;
        final assets = data['assets'] as List<dynamic>?;
        if (assets != null && assets.isNotEmpty) {
          for (final asset in assets) {
            if (asset is Map<String, dynamic>) {
              final name = asset['name'] as String? ?? '';
              if (name.toLowerCase().endsWith('.apk')) {
                apkDownloadUrl = asset['browser_download_url'] as String?;
                break;
              }
            }
          }
          if (apkDownloadUrl == null && assets.first is Map<String, dynamic>) {
            apkDownloadUrl =
                (assets.first as Map<String, dynamic>)['browser_download_url']
                    as String?;
          }
        }
        apkDownloadUrl ??= htmlUrl ?? releasesPageUrl;

        final hasUpdate =
            tagName.isNotEmpty && compareVersion(tagName, currentVersion) > 0;

        return UpdateInfo(
          hasUpdate: hasUpdate,
          currentVersion: currentVersion,
          latestVersion: tagName.isNotEmpty ? tagName : currentVersion,
          releaseNotes: body,
          downloadUrl: apkDownloadUrl,
          releaseUrl: htmlUrl ?? releasesPageUrl,
          publishedAt: publishedAt,
          status: hasUpdate
              ? UpdateCheckStatus.updateAvailable
              : UpdateCheckStatus.upToDate,
        );
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return UpdateInfo(
          hasUpdate: false,
          currentVersion: currentVersion,
          latestVersion: currentVersion,
          releaseNotes: 'GitHub 仓库暂未发布正式版本',
          releaseUrl: releasesPageUrl,
          status: UpdateCheckStatus.noReleases,
        );
      }
      return UpdateInfo(
        hasUpdate: false,
        currentVersion: currentVersion,
        latestVersion: currentVersion,
        releaseNotes: '检查更新失败，请检查网络或稍后重试',
        releaseUrl: releasesPageUrl,
        status: UpdateCheckStatus.error,
        errorMessage: e.message ?? '网络请求异常',
      );
    } on Exception catch (e) {
      return UpdateInfo(
        hasUpdate: false,
        currentVersion: currentVersion,
        latestVersion: currentVersion,
        releaseNotes: '检查更新失败，请检查网络或稍后重试',
        releaseUrl: releasesPageUrl,
        status: UpdateCheckStatus.error,
        errorMessage: e.toString(),
      );
    }

    return UpdateInfo(
      hasUpdate: false,
      currentVersion: currentVersion,
      latestVersion: currentVersion,
      releaseNotes: '当前已是最新版本',
      releaseUrl: releasesPageUrl,
    );
  }

  /// 比较两个语义化版本号（支持 `v` 前缀、预发布标签 `-beta.1` 与忽略构建号 `+1`）。
  ///
  /// 返回 `1` 表示 `v1 > v2`，`-1` 表示 `v1 < v2`，`0` 表示相等。
  static int compareVersion(String v1, String v2) {
    final p1 = _ParsedSemver.parse(v1);
    final p2 = _ParsedSemver.parse(v2);

    final maxCore = p1.core.length > p2.core.length
        ? p1.core.length
        : p2.core.length;
    for (var i = 0; i < maxCore; i++) {
      final num1 = i < p1.core.length ? p1.core[i] : 0;
      final num2 = i < p2.core.length ? p2.core[i] : 0;
      if (num1 > num2) return 1;
      if (num1 < num2) return -1;
    }

    // 核心版本号一致时：正式版大于预发布版（如 1.0.1 > 1.0.1-beta.1）
    if (p1.preRelease.isEmpty && p2.preRelease.isEmpty) return 0;
    if (p1.preRelease.isEmpty) return 1;
    if (p2.preRelease.isEmpty) return -1;

    final maxPre = p1.preRelease.length > p2.preRelease.length
        ? p1.preRelease.length
        : p2.preRelease.length;
    for (var i = 0; i < maxPre; i++) {
      if (i >= p1.preRelease.length) return -1;
      if (i >= p2.preRelease.length) return 1;

      final seg1 = p1.preRelease[i];
      final seg2 = p2.preRelease[i];
      final int1 = int.tryParse(seg1);
      final int2 = int.tryParse(seg2);

      if (int1 != null && int2 != null) {
        if (int1 > int2) return 1;
        if (int1 < int2) return -1;
      } else if (int1 != null || int2 != null) {
        // SemVer 2.0.0：数字标识优先级低于非数字标识
        return int1 != null ? -1 : 1;
      } else {
        final cmp = seg1.compareTo(seg2);
        if (cmp != 0) return cmp > 0 ? 1 : -1;
      }
    }
    return 0;
  }
}

class _ParsedSemver {
  const _ParsedSemver({required this.core, required this.preRelease});

  factory _ParsedSemver.parse(String raw) {
    var cleaned = raw.trim().replaceFirst(RegExp('^[vV]'), '');
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      cleaned = cleaned.substring(0, plusIdx);
    }

    var preReleasePart = '';
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      preReleasePart = cleaned.substring(dashIdx + 1);
      cleaned = cleaned.substring(0, dashIdx);
    }

    final core = cleaned
        .split('.')
        .map((segment) => int.tryParse(segment) ?? 0)
        .toList(growable: false);
    final preRelease = preReleasePart.isEmpty
        ? const <String>[]
        : preReleasePart.split('.');

    return _ParsedSemver(core: core, preRelease: preRelease);
  }

  final List<int> core;
  final List<String> preRelease;
}

/// UpdateChecker Provider。
final updateCheckerProvider = Provider<UpdateChecker>((ref) {
  final dio = ref.watch(dioClientProvider);
  final packageInfo = ref.watch(appPackageInfoProvider).value;
  return UpdateChecker(
    dio: dio,
    currentVersion: packageInfo?.version ?? AppPackageInfo.fallbackVersion,
  );
});
