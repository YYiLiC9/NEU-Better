import 'package:flex_seed_scheme/flex_seed_scheme.dart' show FlexSchemeVariant;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, LengthLimitingTextInputFormatter;

import '../../../app/theme/app_motion.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/theme_palette.dart';
import '../../../app/widgets/m3_surfaces.dart';
import '../../../core/settings/app_settings.dart';

/// 移动端「设置 · 主题」调色板配置区域：
/// - 动态取色（Android 12+ Material You，默认开启）
/// - 调色板风格（完整支持 PiliPlus 的 21 种 [FlexSchemeVariant]）
/// - 20 种内置主题色预设（东大蓝 + PiliPlus `colorThemeTypes` 19 色）与自定义 RGB/Hex 取色器
class ThemePaletteSection extends StatelessWidget {
  const ThemePaletteSection({
    super.key,
    required this.controller,
    this.showDynamicColor = true,
  });

  final AppSettingsController controller;
  final bool showDynamicColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final dynamicEnabled = showDynamicColor && controller.dynamicColor;
    final supported = DynamicPalette.isSupported;
    final effectiveDynamic = dynamicEnabled && supported;
    final activeSeed = resolveSeedColor(controller.themeColorValue);
    final isCustom = isCustomThemeColor(controller.themeColorValue);

    final dynamicSubtitle = effectiveDynamic
        ? '已启用 · 提取壁纸强调色（保持 MIUIX 纯净背景）'
        : (dynamicEnabled && !supported
              ? '当前设备不支持动态取色，已回退内置调色板'
              : '跟随系统壁纸提取强调色（保持 MIUIX 纯净背景）');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            children: [
              Icon(Icons.color_lens_outlined, size: 13.5, color: AppColors.muted),
              const SizedBox(width: 6),
              Text(
                '调色板',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        M3SurfaceCard(
          radius: 18,
          child: Column(
            children: [
              if (showDynamicColor) ...[
                _PaletteActionRow(
                  icon: Icons.auto_awesome_outlined,
                  title: '动态取色',
                  subtitle: dynamicSubtitle,
                  trailing: Switch(
                    value: dynamicEnabled,
                    onChanged: (value) => _handleDynamicToggle(context, value),
                  ),
                  onTap: () => _handleDynamicToggle(context, !dynamicEnabled),
                ),
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 52,
                  color: AppColors.lineSoft,
                ),
              ],
              _PaletteActionRow(
                icon: Icons.palette_outlined,
                title: '调色板风格',
                subtitle: effectiveDynamic
                    ? '动态取色开启时由系统壁纸决定'
                    : paletteVariantSubtitle(controller.paletteVariant),
                enabled: !effectiveDynamic,
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: ShapeDecoration(
                    color: effectiveDynamic
                        ? scheme.surfaceContainerHighest.withValues(alpha: 0.6)
                        : scheme.secondaryContainer,
                    shape: const StadiumBorder(),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        controller.paletteVariant.variantName,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: effectiveDynamic
                              ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
                              : scheme.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: effectiveDynamic
                            ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
                            : scheme.onSecondaryContainer,
                      ),
                    ],
                  ),
                ),
                onTap: effectiveDynamic
                    ? null
                    : () => _showVariantSheet(context, activeSeed, brightness),
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: AppMotion.short4,
          curve: AppMotion.emphasizedDecelerate,
          alignment: Alignment.topCenter,
          child: effectiveDynamic
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: RepaintBoundary(
                    child: M3SurfaceCard(
                      radius: 18,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '主题色',
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Center(
                            child: Wrap(
                              spacing: 14,
                              runSpacing: 14,
                              alignment: WrapAlignment.center,
                              children: [
                                _SwatchItem(
                                  label: '自定义',
                                  selected: isCustom,
                                  colorScheme: buildSeedColorScheme(
                                    activeSeed,
                                    controller.paletteVariant,
                                    brightness,
                                  ),
                                  onTap: () =>
                                      _showCustomColorDialog(context, activeSeed),
                                ),
                                for (var i = 0; i < kThemeColorPresets.length; i++)
                                  _SwatchItem(
                                    label: kThemeColorPresets[i].label,
                                    selected: controller.themeColorValue == i,
                                    colorScheme: buildSeedColorScheme(
                                      kThemeColorPresets[i].color,
                                      controller.paletteVariant,
                                      brightness,
                                    ),
                                    onTap: () => controller.setThemeColorValue(i),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _handleDynamicToggle(BuildContext context, bool value) async {
    if (value && !DynamicPalette.isSupported) {
      final ok = await DynamicPalette.refresh();
      if (!context.mounted) return;
      if (!ok) {
        controller.setDynamicColor(false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前设备不支持系统动态取色，已回退内置调色板')),
        );
        return;
      }
    }
    controller.setDynamicColor(value);
  }

  Future<void> _showVariantSheet(
    BuildContext context,
    Color activeSeed,
    Brightness brightness,
  ) {
    final scheme = Theme.of(context).colorScheme;
    Widget buildVariantContent(BuildContext sheetContext, {required bool dialog}) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.72;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialog ? 440 : double.infinity,
          maxHeight: maxHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, dialog ? 20 : 4, dialog ? 12 : 20, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '调色板风格',
                      style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (dialog)
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  16 + (dialog ? 0 : MediaQuery.paddingOf(sheetContext).bottom),
                ),
                itemCount: FlexSchemeVariant.values.length,
                itemBuilder: (context, index) {
                  final variant = FlexSchemeVariant.values[index];
                  final selected = controller.paletteVariant == variant;
                  final preview = buildSeedColorScheme(
                    activeSeed,
                    variant,
                    brightness,
                  );
                  return Material(
                    color: selected
                        ? scheme.secondaryContainer.withValues(alpha: 0.55)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: PiliColorPalette(
                        colorScheme: preview,
                        selected: false,
                        size: 34,
                        showBgColor: false,
                      ),
                      title: Text(
                        variant.variantName,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? scheme.onSecondaryContainer
                              : scheme.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        paletteVariantSubtitle(variant),
                        style: TextStyle(
                          fontSize: 12,
                          color: selected
                              ? scheme.onSecondaryContainer.withValues(
                                  alpha: 0.8,
                                )
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: selected
                          ? Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: scheme.primary,
                            )
                          : null,
                      onTap: () {
                        controller.setPaletteVariant(variant);
                        Navigator.of(sheetContext).pop();
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    if (AppColors.isDesktop) {
      return showM3Dialog<void>(
        context: context,
        builder: (dialogContext) => Dialog(
          backgroundColor: scheme.surfaceContainerLow,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: AppColors.isDark
                ? BorderSide(color: AppColors.line, width: 0.6)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: buildVariantContent(dialogContext, dialog: true),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: scheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => buildVariantContent(sheetContext, dialog: false),
    );
  }

  Future<void> _showCustomColorDialog(BuildContext context, Color initial) {
    final scheme = Theme.of(context).colorScheme;
    return showM3Dialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 20, 0, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    '自定义主题色',
                    style: Theme.of(dialogContext).textTheme.headlineSmall
                        ?.copyWith(color: scheme.onSurface),
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: SlideColorPicker(
                    color: initial,
                    onChanged: (color) {
                      if (color != null) {
                        controller.setThemeColorValue(
                          color.toARGB32() | 0xFF000000,
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteActionRow extends StatelessWidget {
  const _PaletteActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = enabled
        ? scheme.onSurface
        : scheme.onSurface.withValues(alpha: 0.45);
    final sub = enabled
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.5);
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: enabled ? scheme.primary : sub),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11.5, color: sub, height: 1.35),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _SwatchItem extends StatelessWidget {
  const _SwatchItem({
    required this.label,
    required this.selected,
    required this.colorScheme,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return M3Pressable(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 56,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PiliColorPalette(colorScheme: colorScheme, selected: selected),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 移植自 PiliPlus 的三色圆盘调色板色块。
class PiliColorPalette extends StatelessWidget {
  const PiliColorPalette({
    super.key,
    required this.colorScheme,
    required this.selected,
    this.showBgColor = true,
    this.size = 50,
  });

  final ColorScheme colorScheme;
  final bool selected;
  final bool showBgColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final primary = colorScheme.primary;
    final tertiary = colorScheme.tertiary;
    final primaryContainer = colorScheme.primaryContainer;
    Widget child = ClipOval(
      child: Column(
        children: [
          _coloredBox(primary),
          Expanded(
            child: Row(
              children: [
                _coloredBox(tertiary),
                _coloredBox(primaryContainer),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected) {
      child = Stack(
        alignment: Alignment.center,
        children: [
          child,
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, color: primary, size: 13),
          ),
        ],
      );
    }
    if (!showBgColor) {
      return SizedBox(width: size, height: size, child: child);
    }
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.onInverseSurface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  static Widget _coloredBox(Color color) => Expanded(
    child: ColoredBox(color: color, child: const SizedBox.expand()),
  );
}

/// 移植自 PiliPlus 的 RGB / Hex 滑块取色器（无 GetX 依赖）。
class SlideColorPicker extends StatefulWidget {
  const SlideColorPicker({
    super.key,
    required this.color,
    required this.onChanged,
  });

  final Color color;
  final ValueChanged<Color?> onChanged;

  @override
  State<SlideColorPicker> createState() => _SlideColorPickerState();
}

class _SlideColorPickerState extends State<SlideColorPicker> {
  late int _rgb;
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _rgb = widget.color.toARGB32() & 0xFFFFFF;
    _textController = TextEditingController(text: _hex);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  String get _hex => _rgb.toRadixString(16).toUpperCase().padLeft(6, '0');

  int _setByte(int rgb, int value, int shift) =>
      (rgb & ~(0xFF << shift)) | ((value & 0xFF) << shift);

  void _syncHexText() {
    final next = _hex;
    _textController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Widget _slider({
    required String title,
    required int value,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 8,
                thumbSize: const WidgetStatePropertyAll(Size(4, 22)),
              ),
              child: Slider(
                min: 0,
                max: 255,
                divisions: 255,
                value: value.toDouble(),
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              value.toString(),
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              height: 88,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Color(0xFF000000 | _rgb),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 132,
            child: TextField(
              controller: _textController,
              textAlign: TextAlign.center,
              inputFormatters: [
                LengthLimitingTextInputFormatter(6),
                FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
              ],
              decoration: const InputDecoration(
                isDense: true,
                prefixText: '#',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              onChanged: (value) {
                final upper = value.toUpperCase();
                if (upper != value) {
                  _textController.value = TextEditingValue(
                    text: upper,
                    selection: TextSelection.collapsed(offset: upper.length),
                  );
                }
                if (upper.length == 6) {
                  final parsed = int.tryParse(upper, radix: 16);
                  if (parsed != null) {
                    setState(() => _rgb = parsed);
                  }
                }
              },
            ),
          ),
          const SizedBox(height: 10),
          _slider(
            title: 'R',
            value: (_rgb >> 16) & 0xFF,
            onChanged: (value) => setState(() {
              _rgb = _setByte(_rgb, value.round(), 16);
              _syncHexText();
            }),
          ),
          _slider(
            title: 'G',
            value: (_rgb >> 8) & 0xFF,
            onChanged: (value) => setState(() {
              _rgb = _setByte(_rgb, value.round(), 8);
              _syncHexText();
            }),
          ),
          _slider(
            title: 'B',
            value: _rgb & 0xFF,
            onChanged: (value) => setState(() {
              _rgb = _setByte(_rgb, value.round(), 0);
              _syncHexText();
            }),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    '取消',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onChanged(Color(0xFF000000 | _rgb));
                  },
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
