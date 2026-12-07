import 'package:flutter/material.dart';

/// 「我的」页面统一的字体层级与样式规范。
abstract final class SettingsUiTokens {
  static const double cardRadius = 16;
  static const double sectionHorizontalPadding = 16;
  static const double leadingIconSize = 22;
  static const double leadingIconGap = 16;
  static const double textIndent =
      sectionHorizontalPadding + leadingIconSize + leadingIconGap;

  static TextStyle? sectionHeaderStyle(BuildContext context) {
    final theme = Theme.of(context);
    return theme.textTheme.titleSmall?.copyWith(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    );
  }

  static TextStyle? itemTitleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return theme.textTheme.titleMedium?.copyWith(
      fontSize: 15.5,
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.onSurface,
      height: 1.3,
    );
  }

  static TextStyle? itemBodyStyle(BuildContext context, {Color? color}) {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w400,
      color: color ?? theme.colorScheme.onSurfaceVariant,
      height: 1.45,
    );
  }

  static ButtonStyle segmentedButtonStyle(BuildContext context) {
    final theme = Theme.of(context);
    return SegmentedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

/// 统一样式的卡片容器（无默认外边距、统一圆角与点击裁剪）。
class SettingsCard extends StatelessWidget {
  const SettingsCard({required this.child, this.color, super.key});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SettingsUiTokens.cardRadius),
        side: isDark
            ? BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.28),
                width: 0.6,
              )
            : BorderSide.none,
      ),
      child: child,
    );
  }
}

/// 带绿色板块子标题的统一设置卡片。
class SettingsSectionCard extends StatelessWidget {
  const SettingsSectionCard({
    required this.title,
    required this.children,
    this.bottomPadding = 4,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: SettingsUiTokens.sectionHeaderStyle(context),
              ),
            ),
          ),
          ...children,
          if (bottomPadding > 0) SizedBox(height: bottomPadding),
        ],
      ),
    );
  }
}

/// 与文字左边缘对齐的细分割线。
class SettingsTileDivider extends StatelessWidget {
  const SettingsTileDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Divider(
      height: 1,
      thickness: 0.5,
      indent: SettingsUiTokens.textIndent,
      endIndent: SettingsUiTokens.sectionHorizontalPadding,
      color: scheme.outlineVariant.withValues(alpha: 0.45),
    );
  }
}

/// 统一样式的可点击条目。
class SettingsItemTile extends StatelessWidget {
  const SettingsItemTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.tapHint,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final String? tapHint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      horizontalTitleGap: SettingsUiTokens.leadingIconGap,
      minLeadingWidth: SettingsUiTokens.leadingIconSize,
      leading: Icon(
        icon,
        size: SettingsUiTokens.leadingIconSize,
        color: scheme.onSurfaceVariant,
      ),
      title: Text(title, style: SettingsUiTokens.itemTitleStyle(context)),
      subtitle: subtitle != null
          ? Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle!,
                style: SettingsUiTokens.itemBodyStyle(context),
              ),
            )
          : null,
      trailing: trailing,
      onTap: onTap,
    );

    if (tapHint == null) return tile;
    return Semantics(onTapHint: tapHint, child: tile);
  }
}

/// 分段按钮中的统一样式标签（支持大字体隐藏图标、正常字号单行排版）。
class SettingsSegmentLabel extends StatelessWidget {
  const SettingsSegmentLabel({
    required this.icon,
    required this.text,
    required this.showIcon,
    this.iconGap = 4,
    super.key,
  });

  final IconData icon;
  final String text;
  final bool showIcon;
  final double iconGap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showIcon) ...[Icon(icon, size: 16), SizedBox(width: iconGap)],
        Flexible(child: Text(text, maxLines: 2)),
      ],
    );
  }
}

/// 统一样式的开关条目。
class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTileTheme.merge(
      horizontalTitleGap: SettingsUiTokens.leadingIconGap,
      minLeadingWidth: SettingsUiTokens.leadingIconSize,
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        secondary: Icon(
          icon,
          size: SettingsUiTokens.leadingIconSize,
          color: scheme.onSurfaceVariant,
        ),
        title: Text(title, style: SettingsUiTokens.itemTitleStyle(context)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(subtitle, style: SettingsUiTokens.itemBodyStyle(context)),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}
