import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 应用基础元数据与 GitHub 仓库常量。
abstract final class ShioriMetadata {
  static const String appName = 'Shiori 栞';
  static const String appSubtitle = '河北大学（HBU）URP 综合教务系统第三方客户端';
  static const String appDescription =
      '纯本地直连架构的河北大学教务辅助客户端：支持校外 WebVPN 与校园网直连双模式、课表周视图与 .ics 日历导出、多制式 GPA 核算、考试倒计时、期末教学评价与本地离线缓存。';
  static const String repoOwner = 'Kuchiki-Touko-Sama';
  static const String repoName = 'Shiori';
  static const String repoSlug = '$repoOwner/$repoName';
  static const String repoUrl = 'https://github.com/$repoOwner/$repoName';
  static const String releasesUrl = '$repoUrl/releases';
  static const String issuesUrl = '$repoUrl/issues';
}

/// 开源致谢项目条目。
@immutable
class AckProject {
  const AckProject({
    required this.name,
    required this.repoSlug,
    required this.description,
    required this.url,
  });

  final String name;
  final String repoSlug;
  final String description;
  final String url;
}

/// 参考与致谢的开源项目清单。
const List<AckProject> kAcknowledgedProjects = <AckProject>[
  AckProject(
    name: 'Kazumi',
    repoSlug: 'Predidit/Kazumi',
    description: 'UI 交互与 Material 3 主题风格参考',
    url: 'https://github.com/Predidit/Kazumi',
  ),
  AckProject(
    name: 'webvpn-dlut',
    repoSlug: 'ESWZY/webvpn-dlut',
    description: '网瑞达 WebVPN AES-128-CFB URL 加密算法参考',
    url: 'https://github.com/ESWZY/webvpn-dlut',
  ),
  AckProject(
    name: 'JLU_schedule',
    repoSlug: 'JFyuhong/JLU_schedule',
    description: '高校客户端会话状态与认证链路管理思路参考',
    url: 'https://github.com/JFyuhong/JLU_schedule',
  ),
  AckProject(
    name: 'sachet',
    repoSlug: 'wyvern1723/sachet',
    description: 'Flutter 教务客户端分层架构参考',
    url: 'https://github.com/wyvern1723/sachet',
  ),
];

/// 应用安装包版本信息。
@immutable
class AppPackageInfo {
  const AppPackageInfo({
    required this.appName,
    required this.packageName,
    required this.version,
    required this.buildNumber,
  });

  const AppPackageInfo.fallback()
    : appName = ShioriMetadata.appName,
      packageName = fallbackPackageName,
      version = fallbackVersion,
      buildNumber = fallbackBuildNumber;

  static const String fallbackPackageName = 'dev.shiori.shiori';
  static const String fallbackVersion = '1.0.0';
  static const String fallbackBuildNumber = '1';

  final String appName;
  final String packageName;
  final String version;
  final String buildNumber;

  /// 形如 `v1.0.0+1` 的完整展示版本号。
  String get fullVersion => 'v$version+$buildNumber';

  /// 形如 `v1.0.0` 的语义化版本号。
  String get shortVersion => 'v$version';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppPackageInfo &&
          runtimeType == other.runtimeType &&
          appName == other.appName &&
          packageName == other.packageName &&
          version == other.version &&
          buildNumber == other.buildNumber;

  @override
  int get hashCode => Object.hash(appName, packageName, version, buildNumber);
}

/// 原生平台能力桥接：获取真实安装包版本、调用系统浏览器打开外链。
class AppPlatformService {
  AppPlatformService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'dev.shiori.shiori/app_info';

  final MethodChannel _channel;

  /// 从宿主平台读取安装包版本，在桌面/测试环境中安全回退至默认值。
  Future<AppPackageInfo> getPackageInfo() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (raw == null) return const AppPackageInfo.fallback();

      final appName = (raw['appName'] as String?)?.trim() ?? '';
      final packageName = (raw['packageName'] as String?)?.trim() ?? '';
      final version = (raw['version'] as String?)?.trim() ?? '';
      final buildNumber = (raw['buildNumber'] as String?)?.trim() ?? '';

      return AppPackageInfo(
        appName: appName.isNotEmpty ? appName : ShioriMetadata.appName,
        packageName: packageName.isNotEmpty
            ? packageName
            : AppPackageInfo.fallbackPackageName,
        version: version.isNotEmpty ? version : AppPackageInfo.fallbackVersion,
        buildNumber: buildNumber.isNotEmpty
            ? buildNumber
            : AppPackageInfo.fallbackBuildNumber,
      );
    } on MissingPluginException {
      return const AppPackageInfo.fallback();
    } on PlatformException {
      return const AppPackageInfo.fallback();
    }
  }

  /// 调用系统浏览器打开外部 HTTP(S) 链接；若无法打开返回 `false`。
  Future<bool> openExternalUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }

    try {
      final opened = await _channel.invokeMethod<bool>(
        'openUrl',
        <String, String>{'url': uri.toString()},
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 平台能力服务 Provider。
final appPlatformServiceProvider = Provider<AppPlatformService>((ref) {
  return AppPlatformService();
});

/// 当前应用版本信息 Provider。
final appPackageInfoProvider = FutureProvider<AppPackageInfo>((ref) {
  return ref.watch(appPlatformServiceProvider).getPackageInfo();
});
