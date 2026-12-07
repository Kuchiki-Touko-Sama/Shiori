import 'package:flutter/material.dart';

/// 「我的」页面统一的字体层级与样式规范。
abstract final class SettingsUiTokens {
  static const double cardRadius = 18;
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
}

/// 统一样式的卡片容器（扁平轻描边风格，无默认外边距、统一圆角与点击裁剪）。
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    required this.child,
    this.color,
    this.borderColor,
    super.key,
  });

  final Widget child;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      color: color ?? scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SettingsUiTokens.cardRadius),
        side: BorderSide(
          color:
              borderColor ??
              scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.45),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }
}

/// 卡片上方独立的绿色板块子标题 + 圆角卡片容器（参考设置页分组布局）。
class SettingsSectionCard extends StatelessWidget {
  const SettingsSectionCard({
    required this.title,
    required this.icon,
    required this.children,
    this.topPadding = 4,
    this.bottomPadding = 4,
    super.key,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;
  final double topPadding;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Semantics(
            header: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    title,
                    style: SettingsUiTokens.sectionHeaderStyle(context),
                  ),
                ),
              ],
            ),
          ),
        ),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (topPadding > 0) SizedBox(height: topPadding),
              ...children,
              if (bottomPadding > 0) SizedBox(height: bottomPadding),
            ],
          ),
        ),
      ],
    );
  }
}

/// 卡片内部条目间的细分割线。
class SettingsTileDivider extends StatelessWidget {
  const SettingsTileDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Divider(
      height: 1,
      thickness: 0.6,
      color: scheme.outlineVariant.withValues(alpha: 0.4),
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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

/// Material 3 Expressive Connected Button Group 的单选项定义。
class M3EButtonGroupOption<T> {
  const M3EButtonGroupOption({
    required this.value,
    required this.label,
    required this.icon,
  });

  final T value;
  final String label;
  final IconData icon;
}

/// 遵循 Material 3 Expressive Connected Button Group 规范的连接式按钮组。
///
/// 特点：
/// - 选项间保留 `2dp` 连接间隙，外侧两端为全圆角胶囊，未选中内侧使用 `8dp` 过渡圆角；
/// - 选中项通过圆角形变动画平滑过渡为全圆角胶囊并高亮展示，不挤压相邻项宽度；
/// - 保持最低 `48dp` 触控高度并在大字体缩放时自动简化图标以确保文字完整可读。
class M3EConnectedButtonGroup<T> extends StatelessWidget {
  const M3EConnectedButtonGroup({
    required this.options,
    required this.selectedValue,
    required this.onSelected,
    super.key,
  });

  final List<M3EButtonGroupOption<T>> options;
  final T selectedValue;
  final ValueChanged<T> onSelected;

  BorderRadius _borderRadiusForIndex({
    required int index,
    required int count,
    required bool isSelected,
  }) {
    if (isSelected || count == 1) {
      return BorderRadius.circular(24);
    }
    const outer = Radius.circular(24);
    const inner = Radius.circular(8);
    if (index == 0) {
      return const BorderRadius.horizontal(left: outer, right: inner);
    }
    if (index == count - 1) {
      return const BorderRadius.horizontal(left: inner, right: outer);
    }
    return const BorderRadius.all(inner);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isLargeText = MediaQuery.textScalerOf(context).scale(1) >= 1.4;

    return Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          Expanded(
            child: _M3EConnectedSegmentButton(
              option: options[i],
              isSelected: options[i].value == selectedValue,
              showIcon: !isLargeText,
              borderRadius: _borderRadiusForIndex(
                index: i,
                count: options.length,
                isSelected: options[i].value == selectedValue,
              ),
              unselectedBackground: isDark
                  ? scheme.surfaceContainerHigh
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
              onTap: () => onSelected(options[i].value),
            ),
          ),
        ],
      ],
    );
  }
}

class _M3EConnectedSegmentButton<T> extends StatelessWidget {
  const _M3EConnectedSegmentButton({
    required this.option,
    required this.isSelected,
    required this.showIcon,
    required this.borderRadius,
    required this.unselectedBackground,
    required this.onTap,
  });

  final M3EButtonGroupOption<T> option;
  final bool isSelected;
  final bool showIcon;
  final BorderRadius borderRadius;
  final Color unselectedBackground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final backgroundColor = isSelected
        ? scheme.secondaryContainer
        : unselectedBackground;
    final foregroundColor = isSelected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: borderRadius,
            border: isSelected
                ? Border.all(
                    color: scheme.primary.withValues(alpha: 0.3),
                    width: 0.8,
                  )
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: borderRadius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              borderRadius: borderRadius,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showIcon) ...[
                      Icon(
                        isSelected ? Icons.check_rounded : option.icon,
                        size: 16,
                        color: foregroundColor,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        option.label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 13,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: foregroundColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
