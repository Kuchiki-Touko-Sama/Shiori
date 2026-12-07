import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/features/settings/widgets/about_section.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';
import 'package:shiori/features/settings/widgets/theme_settings_section.dart';
import 'package:shiori/shared/widgets/frosted_app_bar.dart';

/// 「我的」页：账号入口、账号安全、教务功能、网络模式、外观设置、关于。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: frostedFlexibleSpace(context),
        title: const Text('我的'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 112),
        children: [
          _AccountCard(session: session),
          const SizedBox(height: 18),
          const _CredentialStatusCard(),
          const SizedBox(height: 18),
          const _AcademicToolsCard(),
          const SizedBox(height: 18),
          _NetworkSettingsCard(session: session),
          const SizedBox(height: 18),
          const ThemeSettingsSection(),
          const SizedBox(height: 18),
          const AboutSection(),
        ],
      ),
    );
  }
}

class _AcademicToolsCard extends StatelessWidget {
  const _AcademicToolsCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SettingsSectionCard(
      title: '教务功能',
      icon: Icons.school_outlined,
      children: [
        SettingsItemTile(
          icon: Icons.rate_review_outlined,
          title: '教学质量评价',
          subtitle: '期末一键好评与问卷提交',
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => context.push('/evaluation'),
        ),
      ],
    );
  }
}

class _AccountStatusBadge extends StatelessWidget {
  const _AccountStatusBadge({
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foregroundColor, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.session});

  final SessionState session;

  ButtonStyle _outlinedActionStyle() => OutlinedButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 16),
  );

  ButtonStyle _tonalActionStyle() => FilledButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 16),
  );

  String _resolvedDisplayTitle({required String fallback}) {
    final name = session.displayName?.trim();
    final sid = session.studentId?.trim();
    if (name != null && name.isNotEmpty && name != sid) {
      return name;
    }
    return fallback;
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('退出登录'),
        content: const Text(
          '· 普通退出：清理业务会话 Cookie，保留已记住的学号密码与 CAS 设备信任（减少下次短信验证）；\n'
          '· 切换账号：彻底清空浏览器 Cookie、信任设备及全部本地凭据。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('switch'),
            child: Text(
              '切换账号（彻底清除）',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('normal'),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );

    if (action == null) return;
    final switchAccount = action == 'switch';
    await ref
        .read(sessionControllerProvider.notifier)
        .logout(switchAccount: switchAccount);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switchAccount ? '已彻底清除所有账号凭据与浏览器缓存' : '已退出业务会话'),
        ),
      );
    }
  }

  Widget _buildResponsiveRow(
    BuildContext context, {
    required Widget leading,
    required Widget body,
    required List<Widget> actions,
    Color? cardColor,
    Color? borderColor,
  }) {
    final isLargeText = MediaQuery.textScalerOf(context).scale(1) >= 1.4;

    return SettingsCard(
      color: cardColor,
      borderColor: borderColor,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: isLargeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      leading,
                      const SizedBox(width: 12),
                      Expanded(child: body),
                    ],
                  ),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                    ),
                  ],
                ],
              )
            : Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: body),
                  ...actions,
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final titleStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 16.5,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );
    final hasStudentId =
        session.studentId != null && session.studentId!.isNotEmpty;

    if (session.status == AuthStatus.checking) {
      return _buildResponsiveRow(
        context,
        leading: const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            semanticsLabel: '正在核验教务会话',
          ),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _resolvedDisplayTitle(fallback: '正在核验教务会话'),
              style: titleStyle,
            ),
            const SizedBox(height: 2),
            Text(
              '正在实时探测教务系统登录状态...',
              style: SettingsUiTokens.itemBodyStyle(context),
            ),
          ],
        ),
        actions: const [],
      );
    }

    if (session.isAuthenticated) {
      final verifiedTimeStr = session.lastVerifiedTime != null
          ? DateFormat('HH:mm').format(session.lastVerifiedTime!)
          : (session.lastLoginTime != null
                ? DateFormat('MM-dd HH:mm').format(session.lastLoginTime!)
                : '刚刚');

      return _buildResponsiveRow(
        context,
        leading: CircleAvatar(
          radius: 22,
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
          child: const Icon(Icons.school_rounded),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_resolvedDisplayTitle(fallback: '河大学子'), style: titleStyle),
            if (hasStudentId) ...[
              const SizedBox(height: 2),
              Text(
                '学号 ${session.studentId}',
                style: SettingsUiTokens.itemBodyStyle(context),
              ),
            ],
            const SizedBox(height: 2),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '前台保活中 · 最近核验 $verifiedTimeStr',
                    style: SettingsUiTokens.itemBodyStyle(context),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '立即保活核验',
            icon: const Icon(Icons.sync_rounded),
            onPressed: session.isSilentRenewing
                ? null
                : () {
                    unawaited(
                      ref
                          .read(sessionControllerProvider.notifier)
                          .ensureFreshSession(forceProbe: true),
                    );
                  },
          ),
          OutlinedButton(
            style: _outlinedActionStyle(),
            onPressed: () => _confirmLogout(context, ref),
            child: const Text('退出'),
          ),
        ],
      );
    }

    if (session.isOfflineCached) {
      return SettingsCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: scheme.secondaryContainer,
                    foregroundColor: scheme.onSecondaryContainer,
                    child: const Icon(Icons.cloud_off_rounded),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              _resolvedDisplayTitle(fallback: '河大学子'),
                              style: titleStyle,
                            ),
                            _AccountStatusBadge(
                              label: '离线缓存',
                              backgroundColor: scheme.secondaryContainer,
                              foregroundColor: scheme.onSecondaryContainer,
                            ),
                          ],
                        ),
                        if (hasStudentId) ...[
                          const SizedBox(height: 2),
                          Text(
                            '学号 ${session.studentId}',
                            style: SettingsUiTokens.itemBodyStyle(context),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '当前网络不可达，本地缓存仍可查看；可点击重连探活或重新登录',
                style: SettingsUiTokens.itemBodyStyle(context),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  style: _outlinedActionStyle(),
                  onPressed: () {
                    unawaited(
                      ref
                          .read(sessionControllerProvider.notifier)
                          .checkInitialSession(),
                    );
                  },
                  child: const Text('重连'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (session.status == AuthStatus.expired) {
      final detailMessage = session.isSilentRenewing
          ? '正在尝试后台无感续期（本地缓存仍可查看）...'
          : ((session.errorMessage != null &&
                    session.errorMessage!.trim().isNotEmpty)
                ? session.errorMessage!
                : '本地缓存仍可查看；可先点重连尝试免密续期');

      return SettingsCard(
        borderColor: scheme.error.withValues(alpha: 0.35),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: scheme.errorContainer,
                    foregroundColor: scheme.onErrorContainer,
                    child: const Icon(Icons.warning_amber_rounded),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              _resolvedDisplayTitle(fallback: '河大学子'),
                              style: titleStyle,
                            ),
                            _AccountStatusBadge(
                              label: '会话休眠',
                              backgroundColor: scheme.errorContainer,
                              foregroundColor: scheme.onErrorContainer,
                            ),
                          ],
                        ),
                        if (hasStudentId) ...[
                          const SizedBox(height: 2),
                          Text(
                            '学号 ${session.studentId}',
                            style: SettingsUiTokens.itemBodyStyle(context),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  detailMessage,
                  style: SettingsUiTokens.itemBodyStyle(
                    context,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      style: _outlinedActionStyle(),
                      onPressed: session.isSilentRenewing
                          ? null
                          : () {
                              unawaited(
                                ref
                                    .read(sessionControllerProvider.notifier)
                                    .ensureFreshSession(forceProbe: true),
                              );
                            },
                      child: session.isSilentRenewing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                semanticsLabel: '正在重连',
                              ),
                            )
                          : const Text('重连'),
                    ),
                    FilledButton.tonal(
                      style: _tonalActionStyle(),
                      onPressed: () => context.push('/login'),
                      child: const Text('重登'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _buildResponsiveRow(
      context,
      leading: CircleAvatar(
        radius: 22,
        backgroundColor: scheme.secondaryContainer,
        foregroundColor: scheme.onSecondaryContainer,
        child: const Icon(Icons.person_outline),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('未登录', style: titleStyle),
          const SizedBox(height: 2),
          Text(
            '登录后同步课表、成绩与考试安排',
            style: SettingsUiTokens.itemBodyStyle(context),
          ),
        ],
      ),
      actions: [
        FilledButton.tonal(
          style: _tonalActionStyle(),
          onPressed: () => context.push('/login'),
          child: const Text('去登录'),
        ),
      ],
    );
  }
}

class _CredentialStatusCard extends ConsumerStatefulWidget {
  const _CredentialStatusCard();

  @override
  ConsumerState<_CredentialStatusCard> createState() =>
      _CredentialStatusCardState();
}

class _CredentialStatusCardState extends ConsumerState<_CredentialStatusCard> {
  UserCredentials? _creds;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final creds = await ref.read(secretStoreProvider).readCredentials();
    if (mounted) {
      setState(() {
        _creds = creds;
      });
    }
  }

  Future<void> _clearSavedPassword() async {
    await ref.read(secretStoreProvider).clearPasswordOnly();
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已清除加密保存的 CAS 密码')));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionControllerProvider, (prev, next) {
      if (prev?.status != next.status || prev?.studentId != next.studentId) {
        unawaited(_load());
      }
    });

    final creds = _creds;
    final hasSaved = creds?.hasCredentials ?? false;
    final scheme = Theme.of(context).colorScheme;

    return SettingsSectionCard(
      title: '账号与安全',
      icon: Icons.shield_outlined,
      topPadding: 14,
      bottomPadding: hasSaved ? 8 : 14,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.verified_user_outlined,
                  size: SettingsUiTokens.leadingIconSize,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: SettingsUiTokens.leadingIconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本地凭据与设备信任',
                      style: SettingsUiTokens.itemTitleStyle(context),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      hasSaved
                          ? '已加密保存学号 ${creds!.username} 与 CAS 密码；公网 CAS 设备信任与前台保活已启用'
                          : '未保存密码；已启用公网 CAS 设备信任与前台保活（重登时建议勾选记住密码）',
                      style: SettingsUiTokens.itemBodyStyle(context),
                    ),
                    if (hasSaved)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _clearSavedPassword,
                          child: const Text('清除密码'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NetworkSettingsCard extends ConsumerWidget {
  const _NetworkSettingsCard({required this.session});

  final SessionState session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsSectionCard(
      title: '网络访问链路',
      icon: Icons.wifi_tethering_rounded,
      topPadding: 14,
      bottomPadding: 14,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            '校外请选择 WebVPN 隧道访问；若连接了 HBU 校园 Wi-Fi，可选择直连模式降低延迟。',
            style: SettingsUiTokens.itemBodyStyle(context),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: M3EConnectedButtonGroup<NetworkMode>(
            selectedValue: session.networkMode,
            onSelected: (mode) {
              unawaited(
                ref
                    .read(sessionControllerProvider.notifier)
                    .setNetworkMode(mode),
              );
            },
            options: const [
              M3EButtonGroupOption(
                value: NetworkMode.webVpn,
                label: '校外 WebVPN',
                icon: Icons.vpn_lock_outlined,
              ),
              M3EButtonGroupOption(
                value: NetworkMode.direct,
                label: '校园网直连',
                icon: Icons.wifi,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
