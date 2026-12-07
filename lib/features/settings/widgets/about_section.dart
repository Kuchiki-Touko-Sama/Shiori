import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/features/settings/about_page.dart';
import 'package:shiori/features/settings/widgets/about_actions.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';

/// 「我的」页底部的「关于」板块。
class AboutSection extends ConsumerWidget {
  const AboutSection({super.key});

  Future<Object?> _openAboutPage(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      return router.push('/about');
    }
    return Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => const AboutPage()));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final packageInfo =
        ref.watch(appPackageInfoProvider).value ??
        const AppPackageInfo.fallback();

    return SettingsSectionCard(
      title: '关于',
      icon: Icons.info_outline_rounded,
      children: [
        SettingsItemTile(
          icon: Icons.bookmarks_outlined,
          title: '关于 ${packageInfo.appName}',
          subtitle: '查看应用简介、核心特性与致谢项目',
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => _openAboutPage(context),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.info_outline,
          title: '版本',
          tapHint: '检查更新',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              packageInfo.fullVersion,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          onTap: () => AboutActions.checkForUpdate(context, ref),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.system_update_alt_rounded,
          title: '检查更新',
          subtitle: '通过 GitHub Releases 获取最新版',
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => AboutActions.checkForUpdate(context, ref),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.code_rounded,
          title: '开源地址',
          subtitle: 'GitHub 仓库（${ShioriMetadata.repoSlug}）',
          tapHint: '打开 GitHub 仓库',
          trailing: IconButton(
            icon: Icon(
              Icons.content_copy_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            tooltip: '复制 GitHub 仓库地址',
            onPressed: () => AboutActions.copyTextWithFeedback(
              context,
              text: ShioriMetadata.repoUrl,
              message: '已复制 GitHub 仓库地址',
            ),
          ),
          onTap: () => AboutActions.openOrCopyUrl(
            context,
            ref,
            url: ShioriMetadata.repoUrl,
            copyMessage: '已复制 GitHub 仓库地址',
          ),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.bug_report_outlined,
          title: '问题反馈',
          subtitle: '前往 GitHub Issues 提交 Bug 或建议',
          trailing: Icon(
            Icons.open_in_new_rounded,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => AboutActions.openOrCopyUrl(
            context,
            ref,
            url: ShioriMetadata.issuesUrl,
            copyMessage: '已复制问题反馈地址',
          ),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.description_outlined,
          title: '第三方开源许可',
          subtitle: '查看依赖组件许可证信息',
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => AboutActions.openLicenses(context, packageInfo),
        ),
        const SettingsTileDivider(),
        SettingsItemTile(
          icon: Icons.privacy_tip_outlined,
          title: '隐私与免责声明',
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => AboutActions.showDisclaimer(context),
        ),
      ],
    );
  }
}
