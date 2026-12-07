import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shiori/core/session/session_manager.dart';

/// 轻量非阻塞会话状态提示条。
///
/// 当处于会话休眠（`expired`）、离线缓存（`offlineCached`）或后台无感续期（`isSilentRenewing`）时，
/// 在页面顶部温和提醒并保留下方的本地缓存数据完整可读；提供一键无感重连与跳转重登入口。
class SessionStatusBanner extends ConsumerWidget {
  const SessionStatusBanner({
    required this.hasCachedData,
    this.lastSyncedAt,
    this.margin = const EdgeInsets.fromLTRB(12, 8, 12, 4),
    super.key,
  });

  final bool hasCachedData;
  final DateTime? lastSyncedAt;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    if (session.isSilentRenewing) {
      return _BannerCard(
        margin: margin,
        backgroundColor: scheme.secondaryContainer.withValues(alpha: 0.55),
        foregroundColor: scheme.onSecondaryContainer,
        leading: const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        message: '正在后台无感续期教务会话...',
      );
    }

    if (session.status == AuthStatus.offlineCached) {
      return _BannerCard(
        margin: margin,
        backgroundColor: scheme.secondaryContainer.withValues(alpha: 0.55),
        foregroundColor: scheme.onSecondaryContainer,
        leading: const Icon(Icons.cloud_off_rounded, size: 18),
        message: _withSyncHint('离线模式，正在查看本地缓存', lastSyncedAt),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onPressed: () {
              unawaited(
                ref
                    .read(sessionControllerProvider.notifier)
                    .ensureFreshSession(forceProbe: true),
              );
            },
            child: const Text('重试'),
          ),
        ],
      );
    }

    if (session.status == AuthStatus.expired && hasCachedData) {
      final rawReason = session.errorMessage?.trim();
      final baseMessage = (rawReason != null &&
              rawReason.isNotEmpty &&
              rawReason != '教务会话已过期，请重新登录')
          ? '本地缓存可读 · $rawReason'
          : '当前展示本地缓存（会话休眠）';
      return _BannerCard(
        margin: margin,
        backgroundColor: scheme.tertiaryContainer.withValues(alpha: 0.65),
        foregroundColor: scheme.onTertiaryContainer,
        leading: const Icon(Icons.schedule_rounded, size: 18),
        message: _withSyncHint(baseMessage, lastSyncedAt),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () {
              unawaited(
                ref
                    .read(sessionControllerProvider.notifier)
                    .ensureFreshSession(forceProbe: true),
              );
            },
            child: const Text('重连'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () {
              unawaited(GoRouter.maybeOf(context)?.push('/login'));
            },
            child: const Text('重登'),
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }

  static String _withSyncHint(String base, DateTime? syncedAt) {
    if (syncedAt == null || syncedAt.millisecondsSinceEpoch <= 0) {
      return base;
    }
    return '$base · ${DateFormat('MM-dd HH:mm').format(syncedAt)} 同步';
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.margin,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.leading,
    required this.message,
    this.actions = const <Widget>[],
  });

  final EdgeInsetsGeometry margin;
  final Color backgroundColor;
  final Color foregroundColor;
  final Widget leading;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              IconTheme(
                data: IconThemeData(color: foregroundColor, size: 18),
                child: leading,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: foregroundColor,
                        fontWeight: FontWeight.w500,
                      ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}
