import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/features/settings/widgets/about_actions.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';
import 'package:shiori/shared/widgets/frosted_app_bar.dart';

/// 独立的「关于 Shiori 栞」详情页：应用名片、更新、开源链接、核心特性、致谢与许可声明。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final packageInfo =
        ref.watch(appPackageInfoProvider).value ??
        const AppPackageInfo.fallback();

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: frostedFlexibleSpace(context),
        title: const Text('关于 Shiori 栞'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          _AppIdentityCard(packageInfo: packageInfo),
          const SizedBox(height: 18),
          SettingsSectionCard(
            title: '版本与更新',
            icon: Icons.system_update_alt_rounded,
            children: [
              SettingsItemTile(
                icon: Icons.tag_rounded,
                title: '当前版本',
                subtitle: packageInfo.packageName,
                tapHint: '复制版本信息',
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    packageInfo.fullVersion,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                onTap: () => AboutActions.copyTextWithFeedback(
                  context,
                  text:
                      '${packageInfo.appName} ${packageInfo.fullVersion} (${packageInfo.packageName})',
                  message: '已复制版本信息',
                ),
              ),
              const SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.refresh_rounded,
                title: '检查更新',
                subtitle: '从 GitHub Releases 检查最新版本',
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onTap: () => AboutActions.checkForUpdate(context, ref),
              ),
              const SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.history_rounded,
                title: '发布历史与更新日志',
                subtitle: '查看全部版本与 APK 下载',
                tapHint: '打开 GitHub Releases',
                trailing: IconButton(
                  icon: Icon(
                    Icons.content_copy_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: '复制 Releases 地址',
                  onPressed: () => AboutActions.copyTextWithFeedback(
                    context,
                    text: ShioriMetadata.releasesUrl,
                    message: '已复制 GitHub Releases 地址',
                  ),
                ),
                onTap: () => AboutActions.openOrCopyUrl(
                  context,
                  ref,
                  url: ShioriMetadata.releasesUrl,
                  copyMessage: '已复制 GitHub Releases 地址',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsSectionCard(
            title: '开源仓库与反馈',
            icon: Icons.code_rounded,
            children: [
              SettingsItemTile(
                icon: Icons.folder_open_rounded,
                title: 'GitHub 仓库',
                subtitle: ShioriMetadata.repoUrl,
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
                title: '问题反馈与建议',
                subtitle: '前往 GitHub Issues 提交 Bug 或功能建议',
                tapHint: '打开 GitHub Issues',
                trailing: IconButton(
                  icon: Icon(
                    Icons.content_copy_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: '复制 Issues 地址',
                  onPressed: () => AboutActions.copyTextWithFeedback(
                    context,
                    text: ShioriMetadata.issuesUrl,
                    message: '已复制问题反馈地址',
                  ),
                ),
                onTap: () => AboutActions.openOrCopyUrl(
                  context,
                  ref,
                  url: ShioriMetadata.issuesUrl,
                  copyMessage: '已复制问题反馈地址',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const SettingsSectionCard(
            title: '核心特性',
            icon: Icons.auto_awesome_outlined,
            children: [
              SettingsItemTile(
                icon: Icons.vpn_lock_outlined,
                title: '双模式教务接入',
                subtitle: '支持校外 WebVPN（AES-128-CFB 网关改写）与校园网直连一键切换',
              ),
              SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.calendar_month_outlined,
                title: '周课表与日历导出',
                subtitle: '自动锚定当前教学周，支持导出标准 .ics（RFC 5545）日历事件',
              ),
              SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.calculate_outlined,
                title: '多制式 GPA 核算',
                subtitle: '默认内置河北大学官方 5.0 制，支持标准 4.0 / 北大 4.0 / WES 4.0 对比',
              ),
              SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.shield_outlined,
                title: '本地离线缓存与凭据加密',
                subtitle: '无任何自建后端，课表成绩本地持久化缓存，密码经 Android Keystore 加密',
              ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsSectionCard(
            title: '致谢与开源许可',
            icon: Icons.favorite_outline_rounded,
            children: [
              for (var i = 0; i < kAcknowledgedProjects.length; i++) ...[
                if (i > 0) const SettingsTileDivider(),
                SettingsItemTile(
                  icon: Icons.link_rounded,
                  title:
                      '${kAcknowledgedProjects[i].name}（${kAcknowledgedProjects[i].repoSlug}）',
                  subtitle: kAcknowledgedProjects[i].description,
                  tapHint: '打开 ${kAcknowledgedProjects[i].name} GitHub 仓库',
                  trailing: Icon(
                    Icons.open_in_new_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  onTap: () => AboutActions.openOrCopyUrl(
                    context,
                    ref,
                    url: kAcknowledgedProjects[i].url,
                    copyMessage: '已复制 ${kAcknowledgedProjects[i].name} 仓库地址',
                  ),
                ),
              ],
              const SettingsTileDivider(),
              SettingsItemTile(
                icon: Icons.description_outlined,
                title: '第三方开源许可',
                subtitle: '查看 Flutter 与第三方依赖组件许可证',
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
                subtitle: '了解数据存储边界与使用约定',
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onTap: () => AboutActions.showDisclaimer(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AppIdentityCard extends StatelessWidget {
  const _AppIdentityCard({required this.packageInfo});

  final AppPackageInfo packageInfo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.bookmarks_rounded,
                    size: 28,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        packageInfo.appName,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        ShioriMetadata.appSubtitle,
                        style: SettingsUiTokens.itemBodyStyle(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _AboutTagChip(
                  label: packageInfo.fullVersion,
                  backgroundColor: scheme.secondaryContainer,
                  foregroundColor: scheme.onSecondaryContainer,
                ),
                _AboutTagChip(
                  label: '纯客户端 · 本地直连',
                  backgroundColor: scheme.surfaceContainerHighest,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
                _AboutTagChip(
                  label: 'Flutter · Material 3',
                  backgroundColor: scheme.surfaceContainerHighest,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              ShioriMetadata.appDescription,
              style: SettingsUiTokens.itemBodyStyle(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutTagChip extends StatelessWidget {
  const _AboutTagChip({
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
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: foregroundColor, fontWeight: FontWeight.w500),
      ),
    );
  }
}
