import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';
import 'package:shiori/shared/theme/app_theme.dart';
import 'package:shiori/shared/theme/theme_controller.dart';

/// 外观设置：主题模式、动态取色、OLED 纯黑、主题色。
class ThemeSettingsSection extends ConsumerWidget {
  const ThemeSettingsSection({super.key});

  static const _presetNames = <int, String>{
    0xFF4CAF50: '默认绿',
    0xFF2E7D32: '松柏绿',
    0xFF66BB6A: '叶绿',
    0xFF00897B: '青碧',
    0xFF8BC34A: '嫩芽绿',
    0xFF00C853: '亮绿',
  };

  Future<void> _showCustomColorDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final color = await showDialog<Color>(
      context: context,
      builder: (dialogContext) => const _CustomColorDialog(),
    );
    if (color != null) {
      await ref.read(themeControllerProvider.notifier).setSeedColor(color);
    }
  }

  static String _formatHex(Color color) =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeControllerProvider);
    final notifier = ref.read(themeControllerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final isLargeText = textScale >= 1.4;
    final isPresetSelected = kSeedColorPresets.any(
      (color) => color.toARGB32() == settings.seedColor.toARGB32(),
    );
    final activeHex = _formatHex(settings.seedColor);

    final colorBadge = Semantics(
      label: '当前主题色 $activeHex',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: settings.seedColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              activeHex,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    return SettingsSectionCard(
      title: '外观',
      bottomPadding: 12,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<AppThemeMode>(
              showSelectedIcon: false,
              style: SettingsUiTokens.segmentedButtonStyle(context),
              segments: [
                ButtonSegment(
                  value: AppThemeMode.system,
                  label: SettingsSegmentLabel(
                    icon: settings.mode == AppThemeMode.system
                        ? Icons.check_rounded
                        : Icons.brightness_auto,
                    text: '跟随系统',
                    showIcon: !isLargeText,
                  ),
                ),
                ButtonSegment(
                  value: AppThemeMode.light,
                  label: SettingsSegmentLabel(
                    icon: settings.mode == AppThemeMode.light
                        ? Icons.check_rounded
                        : Icons.light_mode_outlined,
                    text: '浅色',
                    showIcon: !isLargeText,
                  ),
                ),
                ButtonSegment(
                  value: AppThemeMode.dark,
                  label: SettingsSegmentLabel(
                    icon: settings.mode == AppThemeMode.dark
                        ? Icons.check_rounded
                        : Icons.dark_mode_outlined,
                    text: '深色',
                    showIcon: !isLargeText,
                  ),
                ),
              ],
              selected: {settings.mode},
              onSelectionChanged: (selection) =>
                  notifier.setMode(selection.first),
            ),
          ),
        ),
        SettingsSwitchTile(
          icon: Icons.color_lens_outlined,
          title: 'Material You 动态取色',
          subtitle: '跟随系统壁纸配色（Android 12+）',
          value: settings.useDynamicColor,
          onChanged: (value) => notifier.setUseDynamicColor(value: value),
        ),
        const SettingsTileDivider(),
        SettingsSwitchTile(
          icon: Icons.contrast_rounded,
          title: 'OLED 纯黑背景',
          subtitle: '深色模式下使用纯黑背景，省电',
          value: settings.oledDark,
          onChanged: (value) => notifier.setOledDark(value: value),
        ),
        const SettingsTileDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.palette_outlined,
                  size: SettingsUiTokens.leadingIconSize,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: SettingsUiTokens.leadingIconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '主题色',
                            style: SettingsUiTokens.itemTitleStyle(context),
                          ),
                        ),
                        if (!isLargeText) ...[
                          const SizedBox(width: 8),
                          colorBadge,
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '默认为绿色',
                      style: SettingsUiTokens.itemBodyStyle(context),
                    ),
                    if (isLargeText) ...[const SizedBox(height: 6), colorBadge],
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            children: [
              for (final color in kSeedColorPresets)
                _ColorDot(
                  color: color,
                  semanticLabel:
                      '${_presetNames[color.toARGB32()] ?? '预设主题色'} (${_formatHex(color)})',
                  selected: settings.seedColor.toARGB32() == color.toARGB32(),
                  onTap: () => notifier.setSeedColor(color),
                ),
              _ColorDot.custom(
                color: isPresetSelected ? null : settings.seedColor,
                semanticLabel: isPresetSelected
                    ? '自定义主题色'
                    : '自定义主题色 $activeHex',
                selected: !isPresetSelected,
                onTap: () => _showCustomColorDialog(context, ref),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog();

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final input = _controller.text.trim().replaceFirst('#', '');
    if (input.length != 6) {
      setState(() => _errorText = '请输入 6 位十六进制颜色值');
      return;
    }
    final value = int.tryParse(input, radix: 16);
    if (value == null) {
      setState(() => _errorText = '颜色值格式不正确，请使用 0-9 或 A-F');
      return;
    }
    Navigator.of(context).pop(Color(0xFF000000 | value));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('自定义主题色'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: '十六进制颜色值',
          hintText: '如 2E7D32',
          prefixText: '#',
          errorText: _errorText,
        ),
        onChanged: (_) {
          if (_errorText != null) {
            setState(() => _errorText = null);
          }
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}

class _ColorDot extends StatefulWidget {
  const _ColorDot({
    required this.color,
    required this.semanticLabel,
    required this.onTap,
    this.selected = false,
  }) : icon = null;

  const _ColorDot.custom({
    required this.semanticLabel,
    required this.onTap,
    this.color,
    this.selected = false,
  }) : icon = Icons.edit_outlined;

  final Color? color;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final String semanticLabel;

  @override
  State<_ColorDot> createState() => _ColorDotState();
}

class _ColorDotState extends State<_ColorDot> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fillColor = widget.color ?? scheme.surfaceContainerHighest;
    final isLightFill = fillColor.computeLuminance() > 0.179;
    final foreground = widget.color != null
        ? (isLightFill ? Colors.black87 : Colors.white)
        : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: InkResponse(
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _focused = focused),
        radius: 24,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: _focused
                    ? Border.all(color: scheme.primary, width: 2.5)
                    : widget.selected
                    ? Border.all(color: scheme.onSurface, width: 2)
                    : Border.all(
                        color: scheme.outline.withValues(alpha: 0.7),
                        width: 1,
                      ),
              ),
              padding: EdgeInsets.all(widget.selected ? 2.5 : 0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fillColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  widget.icon ?? (widget.selected ? Icons.check_rounded : null),
                  size: 16,
                  color: foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
