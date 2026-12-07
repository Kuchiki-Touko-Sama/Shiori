import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/core/updater/update_checker.dart';
import 'package:shiori/features/settings/widgets/release_notes_view.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';

/// 「关于」模块共享交互动作（复制、外链跳转、检查更新、免责声明与开源许可）。
abstract final class AboutActions {
  /// 复制文本至剪贴板并弹出 SnackBar 提示。
  static Future<void> copyTextWithFeedback(
    BuildContext context, {
    required String text,
    required String message,
  }) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// 优先在系统浏览器中打开链接；若环境不支持浏览器则自动复制链接并提示。
  static Future<void> openOrCopyUrl(
    BuildContext context,
    WidgetRef ref, {
    required String url,
    required String copyMessage,
  }) async {
    final opened = await ref
        .read(appPlatformServiceProvider)
        .openExternalUrl(url);
    if (!context.mounted) return;
    if (!opened) {
      await copyTextWithFeedback(context, text: url, message: copyMessage);
    }
  }

  /// 检查 GitHub Releases 最新版本并展示结果。
  static Future<void> checkForUpdate(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final messenger = ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('正在检查 GitHub 最新版本...'),
          duration: Duration(seconds: 1),
        ),
      );

    final info = await ref.read(updateCheckerProvider).check();
    if (!context.mounted) return;

    if (info.hasUpdate) {
      messenger.hideCurrentSnackBar();
      final targetUrl =
          info.downloadUrl ?? info.releaseUrl ?? ShioriMetadata.releasesUrl;
      final publishedLabel = _formatPublishedAt(info.publishedAt);

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final theme = Theme.of(dialogContext);
          final scheme = theme.colorScheme;
          final isDark = theme.brightness == Brightness.dark;

          return AlertDialog(
            scrollable: true,
            title: Text('发现新版本 v${info.latestVersion}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _UpdateMetaChip(
                      label: 'v${info.currentVersion} → v${info.latestVersion}',
                      backgroundColor: scheme.secondaryContainer,
                      foregroundColor: scheme.onSecondaryContainer,
                    ),
                    if (publishedLabel != null)
                      _UpdateMetaChip(
                        label: '发布于 $publishedLabel',
                        backgroundColor: scheme.surfaceContainerHighest,
                        foregroundColor: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '更新内容',
                  style: SettingsUiTokens.sectionHeaderStyle(dialogContext),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(
                        alpha: isDark ? 0.35 : 0.45,
                      ),
                      width: 0.8,
                    ),
                  ),
                  child: ReleaseNotesView(
                    notes: info.releaseNotes,
                    latestVersion: info.latestVersion,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('稍后'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  unawaited(
                    openOrCopyUrl(
                      context,
                      ref,
                      url: targetUrl,
                      copyMessage: '已复制新版本下载链接',
                    ),
                  );
                },
                child: const Text('前往更新'),
              ),
            ],
          );
        },
      );
      return;
    }

    switch (info.status) {
      case UpdateCheckStatus.noReleases:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('当前为 v${info.currentVersion}，GitHub 暂未发布正式版本'),
              action: SnackBarAction(
                label: '查看仓库',
                onPressed: () {
                  unawaited(
                    openOrCopyUrl(
                      context,
                      ref,
                      url: info.releaseUrl ?? ShioriMetadata.releasesUrl,
                      copyMessage: '已复制 GitHub Releases 地址',
                    ),
                  );
                },
              ),
            ),
          );
      case UpdateCheckStatus.error:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('检查更新失败，请检查网络或前往 GitHub Releases 查看'),
              action: SnackBarAction(
                label: '打开页面',
                onPressed: () {
                  unawaited(
                    openOrCopyUrl(
                      context,
                      ref,
                      url: info.releaseUrl ?? ShioriMetadata.releasesUrl,
                      copyMessage: '已复制 GitHub Releases 地址',
                    ),
                  );
                },
              ),
            ),
          );
      case UpdateCheckStatus.upToDate:
      case UpdateCheckStatus.updateAvailable:
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('已是最新版本 (v${info.currentVersion})')),
          );
    }
  }

  /// 展示隐私与免责声明弹窗。
  static Future<void> showDisclaimer(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('隐私与免责声明'),
        content: const Text(
          'Shiori 栞（${ShioriMetadata.repoSlug}）是面向河北大学（HBU）教务系统的第三方开源客户端，与河北大学官方及教务处无任何隶属或授权关系，仅供学习交流与日常查询使用。\n\n'
          '· 纯本地直连架构：应用不设任何第三方后端服务器，所有网络请求仅在设备与学校 WebVPN / 教务系统（以及主动检查更新时的 GitHub API）之间发生，开发者不收集、不存储、不上传任何个人数据；\n'
          '· 本地安全存储：若选择记住密码，学号与 CAS 密码将经 Android Keystore 加密保存；会话 Cookie 与离线课程缓存仅保存在应用私有存储目录，可在「退出登录 → 切换账号」时一键彻底清除；\n'
          '· 合理使用约定：请勿将本应用用于抢课、刷课等高频自动化请求操作，使用本应用产生的一切后果由使用者自行承担。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  /// 展示 Flutter 依赖库第三方开源许可页。
  static void openLicenses(BuildContext context, AppPackageInfo packageInfo) {
    showLicensePage(
      context: context,
      applicationName: packageInfo.appName,
      applicationVersion: packageInfo.fullVersion,
      applicationLegalese:
          '${ShioriMetadata.appSubtitle}\n${ShioriMetadata.repoUrl}',
    );
  }

  static String? _formatPublishedAt(String? rawIso) {
    if (rawIso == null || rawIso.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(rawIso.trim())?.toLocal();
    if (parsed == null) return null;
    return DateFormat('yyyy-MM-dd HH:mm').format(parsed);
  }
}

class _UpdateMetaChip extends StatelessWidget {
  const _UpdateMetaChip({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foregroundColor,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
