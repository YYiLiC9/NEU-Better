import 'dart:io' show Platform;

import 'package:flex_seed_scheme/flex_seed_scheme.dart'
    show FlexSchemeVariant, SeedColorScheme;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, listEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_color_utilities/dynamiccolor/dynamic_color.dart';
import 'package:material_color_utilities/dynamiccolor/dynamic_scheme.dart';
import 'package:material_color_utilities/dynamiccolor/variant.dart';
import 'package:material_color_utilities/palettes/core_palettes.dart';
import 'package:material_color_utilities/palettes/tonal_palette.dart';

/// 移植自 PiliPlus 的 [CorePalettesExt]：将 Android 12+ 系统 65 色
/// CorePalette（5 组 × 13 档色调）转换为完整的 Material 3 [ColorScheme]。
extension CorePalettesExt on CorePalettes {
  static CorePalettes fromList(List<int> colors) {
    final size = TonalPalette.commonSize;
    assert(colors.length >= size * 5, 'CorePalette requires ${size * 5} ints');
    return CorePalettes(
      TonalPalette.fromList(colors.sublist(0, size)),
      TonalPalette.fromList(colors.sublist(size, size * 2)),
      TonalPalette.fromList(colors.sublist(size * 2, size * 3)),
      TonalPalette.fromList(colors.sublist(size * 3, size * 4)),
      TonalPalette.fromList(colors.sublist(size * 4, size * 5)),
    );
  }

  ColorScheme toColorScheme({
    Variant variant = Variant.tonalSpot,
    Brightness brightness = Brightness.light,
  }) {
    final scheme = DynamicScheme(
      sourceColorHct: primary.keyColor,
      variant: variant,
      isDark: brightness == Brightness.dark,
      primaryPalette: primary,
      secondaryPalette: secondary,
      tertiaryPalette: tertiary,
      neutralPalette: neutral,
      neutralVariantPalette: neutralVariant,
      errorPalette: TonalPalette.of(25, 84),
    );

    return ColorScheme(
      brightness: brightness,
      surface: Color(_MaterialLegacyDynamicColors.surface.getArgb(scheme)),
      surfaceDim: Color(scheme.surfaceDim),
      surfaceBright: Color(scheme.surfaceBright),
      surfaceContainerLowest: Color(scheme.surfaceContainerLowest),
      surfaceContainerLow: Color(scheme.surfaceContainerLow),
      surfaceContainer: Color(scheme.surfaceContainer),
      surfaceContainerHigh: Color(scheme.surfaceContainerHigh),
      surfaceContainerHighest: Color(scheme.surfaceContainerHighest),
      onSurface: Color(scheme.onSurface),
      onSurfaceVariant: Color(scheme.onSurfaceVariant),
      inverseSurface: Color(scheme.inverseSurface),
      onInverseSurface: Color(scheme.inverseOnSurface),
      outline: Color(scheme.outline),
      outlineVariant: Color(scheme.outlineVariant),
      shadow: Color(scheme.shadow),
      scrim: Color(scheme.scrim),
      surfaceTint: Color(scheme.surfaceTint),
      primary: Color(scheme.primary),
      onPrimary: Color(scheme.onPrimary),
      primaryContainer: Color(scheme.primaryContainer),
      onPrimaryContainer: Color(scheme.onPrimaryContainer),
      inversePrimary: Color(scheme.inversePrimary),
      secondary: Color(scheme.secondary),
      onSecondary: Color(scheme.onSecondary),
      secondaryContainer: Color(scheme.secondaryContainer),
      onSecondaryContainer: Color(scheme.onSecondaryContainer),
      tertiary: Color(scheme.tertiary),
      onTertiary: Color(scheme.onTertiary),
      tertiaryContainer: Color(scheme.tertiaryContainer),
      onTertiaryContainer: Color(scheme.onTertiaryContainer),
      error: Color(scheme.error),
      onError: Color(scheme.onError),
      errorContainer: Color(scheme.errorContainer),
      onErrorContainer: Color(scheme.onErrorContainer),
      primaryFixed: Color(scheme.primaryFixed),
      primaryFixedDim: Color(scheme.primaryFixedDim),
      onPrimaryFixed: Color(scheme.onPrimaryFixed),
      onPrimaryFixedVariant: Color(scheme.onPrimaryFixedVariant),
      secondaryFixed: Color(scheme.secondaryFixed),
      secondaryFixedDim: Color(scheme.secondaryFixedDim),
      onSecondaryFixed: Color(scheme.onSecondaryFixed),
      onSecondaryFixedVariant: Color(scheme.onSecondaryFixedVariant),
      tertiaryFixed: Color(scheme.tertiaryFixed),
      tertiaryFixedDim: Color(scheme.tertiaryFixedDim),
      onTertiaryFixed: Color(scheme.onTertiaryFixed),
      onTertiaryFixedVariant: Color(scheme.onTertiaryFixedVariant),
    );
  }
}

abstract final class _MaterialLegacyDynamicColors {
  static final surface = DynamicColor.fromPalette(
    name: 'surface',
    palette: (s) => s.neutralPalette,
    tone: (s) => s.isDark ? 10 : 99,
    isBackground: true,
  );
}

/// Android 12+ Material You 动态取色管理器（通过原生 `neu_better/dynamic_color` 读取）。
abstract final class DynamicPalette {
  static const MethodChannel _channel = MethodChannel(
    'neu_better/dynamic_color',
  );

  static ColorScheme? _light;
  static ColorScheme? _dark;
  static List<int>? _lastColors;
  static bool _loaded = false;
  static int _version = 0;

  static bool get isSupported => _light != null && _dark != null;
  static ColorScheme? get lightScheme => _light;
  static ColorScheme? get darkScheme => _dark;
  static int get version => _version;

  static Future<bool> init() async {
    if (_loaded) return isSupported;
    return refresh();
  }

  static Future<bool> refresh() async {
    _loaded = true;
    final isAndroid =
        defaultTargetPlatform == TargetPlatform.android || Platform.isAndroid;
    if (!isAndroid) {
      _clear();
      return false;
    }
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('getCorePalette');
      final expected = TonalPalette.commonSize * 5;
      if (raw == null || raw.length < expected) {
        _clear();
        return false;
      }
      final ints = <int>[
        for (var i = 0; i < expected; i++)
          if (raw[i] is int) raw[i]! as int,
      ];
      if (ints.length < expected) {
        _clear();
        return false;
      }
      if (_lastColors != null && listEquals(_lastColors, ints)) {
        return true;
      }
      final palettes = CorePalettesExt.fromList(ints);
      _light = palettes.toColorScheme(brightness: Brightness.light);
      _dark = palettes.toColorScheme(brightness: Brightness.dark);
      _lastColors = ints;
      _version++;
      return true;
    } on MissingPluginException {
      _clear();
      return false;
    } on PlatformException {
      _clear();
      return false;
    } catch (error) {
      debugPrint('[dynamic_color] failed to read system palette: $error');
      _clear();
      return false;
    }
  }

  static void _clear() {
    if (_light != null || _dark != null || _lastColors != null) {
      _light = null;
      _dark = null;
      _lastColors = null;
      _version++;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _light = null;
    _dark = null;
    _lastColors = null;
    _loaded = false;
    _version = 0;
    _resolvedSchemesKey = null;
    _resolvedSchemesValue = null;
  }
}

/// 内置主题色预设：首项为小米蓝（HyperOS / MIUIX），次项为东大蓝，
/// 其余 19 项完整移植自 PiliPlus `colorThemeTypes`。
const List<({Color color, String label})> kThemeColorPresets = [
  (color: Color(0xFF3482FF), label: '小米蓝'),
  (color: Color(0xFF0057B8), label: '东大蓝'),
  (color: Color(0xFF5CB67B), label: '默认绿'),
  (color: Color(0xFFFF7299), label: '粉红色'),
  (color: Colors.red, label: '红色'),
  (color: Colors.orange, label: '橙色'),
  (color: Colors.amber, label: '琥珀色'),
  (color: Colors.yellow, label: '黄色'),
  (color: Colors.lime, label: '酸橙色'),
  (color: Colors.lightGreen, label: '浅绿色'),
  (color: Colors.green, label: '绿色'),
  (color: Colors.teal, label: '青色'),
  (color: Colors.cyan, label: '蓝绿色'),
  (color: Colors.lightBlue, label: '浅蓝色'),
  (color: Colors.blue, label: '蓝色'),
  (color: Colors.indigo, label: '靛蓝色'),
  (color: Colors.purple, label: '紫色'),
  (color: Colors.deepPurple, label: '深紫色'),
  (color: Colors.blueGrey, label: '蓝灰色'),
  (color: Colors.brown, label: '棕色'),
  (color: Colors.grey, label: '灰色'),
];

bool isCustomThemeColor(int themeColorValue) =>
    themeColorValue < 0 || themeColorValue >= kThemeColorPresets.length;

Color resolveSeedColor(int themeColorValue) {
  if (!isCustomThemeColor(themeColorValue)) {
    return kThemeColorPresets[themeColorValue].color;
  }
  return Color(themeColorValue | 0xFF000000);
}

final Map<(int, int, int), ColorScheme> _seedSchemeCache =
    <(int, int, int), ColorScheme>{};

(bool, int, int, int)? _resolvedSchemesKey;
({ColorScheme light, ColorScheme dark})? _resolvedSchemesValue;

/// 与 PiliPlus `ColorExtension.asColorSchemeSeed` 一致的 SeedColorScheme 生成方法。
/// 带容量上限的内存缓存，避免设置页重绘/动画期间重复执行 22 次 HCT/CAM16 计算。
ColorScheme buildSeedColorScheme(
  Color seed,
  FlexSchemeVariant variant,
  Brightness brightness,
) {
  final key = (seed.toARGB32(), variant.index, brightness.index);
  final cached = _seedSchemeCache[key];
  if (cached != null) return cached;
  if (_seedSchemeCache.length >= 256) {
    _seedSchemeCache.clear();
  }
  final built = SeedColorScheme.fromSeeds(
    primaryKey: seed,
    variant: variant,
    brightness: brightness,
    useExpressiveOnContainerColors: false,
  );
  _seedSchemeCache[key] = built;
  return built;
}

/// 将任意强调色方案套入纯正 HyperOS / MIUIX 中性背景与卡片层级：
/// 浅色 `#F7F7F7` 灰底 + `#FFFFFF` 纯白卡片，深色 `#000000` 纯黑底 + `#1C1C1E` 卡片。
/// 动态取色与主题色预设仅影响强调色与容器洗色，不污染中性底色。
ColorScheme applyMiuixNeutralSurfaces(
  ColorScheme accent,
  Brightness brightness, {
  Color? primaryOverride,
}) {
  final isDark = brightness == Brightness.dark;
  final primary = primaryOverride ?? accent.primary;
  final onPrimary = primaryOverride != null
      ? Colors.white
      : (primary.computeLuminance() > 0.55 ? Colors.black : Colors.white);
  if (isDark) {
    return accent.copyWith(
      brightness: Brightness.dark,
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primary.withValues(alpha: 0.20),
      onPrimaryContainer: primary,
      secondary: primary,
      onSecondary: onPrimary,
      secondaryContainer: primary.withValues(alpha: 0.20),
      onSecondaryContainer: primary,
      surface: const Color(0xFF000000),
      surfaceDim: const Color(0xFF000000),
      surfaceBright: const Color(0xFF242426),
      surfaceContainerLowest: const Color(0xFF141416),
      surfaceContainerLow: const Color(0xFF1C1C1E),
      surfaceContainer: const Color(0xFF1C1C1E),
      surfaceContainerHigh: const Color(0xFF28282B),
      surfaceContainerHighest: const Color(0xFF343438),
      onSurface: const Color(0xFFF2F2F7),
      onSurfaceVariant: const Color(0xFF9A9AA0),
      outline: const Color(0xFF48484E),
      outlineVariant: const Color(0xFF2C2C2E),
      error: const Color(0xFFFF453A),
      onError: Colors.white,
      surfaceTint: Colors.transparent,
    );
  }
  return accent.copyWith(
    brightness: Brightness.light,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: primary.withValues(alpha: 0.12),
    onPrimaryContainer: primary,
    secondary: primary,
    onSecondary: onPrimary,
    secondaryContainer: primary.withValues(alpha: 0.12),
    onSecondaryContainer: primary,
    surface: const Color(0xFFF7F7F7),
    surfaceDim: const Color(0xFFEFEFF2),
    surfaceBright: const Color(0xFFFFFFFF),
    surfaceContainerLowest: const Color(0xFFFFFFFF),
    surfaceContainerLow: const Color(0xFFFFFFFF),
    surfaceContainer: const Color(0xFFFFFFFF),
    surfaceContainerHigh: const Color(0xFFEFEFF2),
    surfaceContainerHighest: const Color(0xFFE5E5EA),
    onSurface: const Color(0xFF1A1A1A),
    onSurfaceVariant: const Color(0xFF6E6E73),
    outline: const Color(0xFFC7C7CC),
    outlineVariant: const Color(0xFFE5E5EA),
    error: const Color(0xFFF22424),
    onError: Colors.white,
    surfaceTint: Colors.transparent,
  );
}

/// 按当前设置解析移动端浅色 / 深色 [ColorScheme]。
///
/// 无论是否开启动态取色或切换种子色，均保持 MIUIX 纯净中性底色与卡片层级；
/// 开启 `dynamicColor` 且设备支持系统动态取色时仅从壁纸提取强调色。
({ColorScheme light, ColorScheme dark}) resolveMobileSchemes({
  required bool dynamicColor,
  required FlexSchemeVariant variant,
  required int themeColorValue,
}) {
  final cacheKey = (
    dynamicColor && DynamicPalette.isSupported,
    variant.index,
    themeColorValue,
    DynamicPalette.version,
  );
  if (_resolvedSchemesKey == cacheKey && _resolvedSchemesValue != null) {
    return _resolvedSchemesValue!;
  }
  final ({ColorScheme light, ColorScheme dark}) resolved;
  if (dynamicColor && DynamicPalette.isSupported) {
    resolved = (
      light: applyMiuixNeutralSurfaces(
        DynamicPalette.lightScheme!,
        Brightness.light,
      ),
      dark: applyMiuixNeutralSurfaces(
        DynamicPalette.darkScheme!,
        Brightness.dark,
      ),
    );
  } else {
    final isDefaultMiuix =
        themeColorValue == 0 && variant == FlexSchemeVariant.tonalSpot;
    final seed = resolveSeedColor(themeColorValue);
    resolved = (
      light: applyMiuixNeutralSurfaces(
        buildSeedColorScheme(seed, variant, Brightness.light),
        Brightness.light,
        primaryOverride: isDefaultMiuix ? const Color(0xFF3482FF) : null,
      ),
      dark: applyMiuixNeutralSurfaces(
        buildSeedColorScheme(seed, variant, Brightness.dark),
        Brightness.dark,
        primaryOverride: isDefaultMiuix ? const Color(0xFF277AF7) : null,
      ),
    );
  }
  _resolvedSchemesKey = cacheKey;
  _resolvedSchemesValue = resolved;
  return resolved;
}

/// 为 21 种 [FlexSchemeVariant] 提供简洁的中文说明。
String paletteVariantSubtitle(FlexSchemeVariant variant) => switch (variant) {
  FlexSchemeVariant.tonalSpot => 'Material 3 默认柔和色调，低饱和均衡',
  FlexSchemeVariant.fidelity => '忠实保留种子色，容器贴近原色',
  FlexSchemeVariant.monochrome => '极简黑白灰单色阶方案',
  FlexSchemeVariant.neutral => '低彩度中性灰蓝基调，安静耐看',
  FlexSchemeVariant.vibrant => '高活力鲜明主色与撞色搭配',
  FlexSchemeVariant.expressive => '富表现力的色相旋转与对比组合',
  FlexSchemeVariant.content => '围绕内容主色展开的自适应配色',
  FlexSchemeVariant.rainbow => '多彩鲜艳的彩虹色系层次',
  FlexSchemeVariant.fruitSalad => '清新跳跃的双色相碰撞',
  FlexSchemeVariant.material => '标准 Material 3 色彩算法',
  FlexSchemeVariant.material3Legacy => 'Flutter 3.22 之前经典 M3 色板',
  FlexSchemeVariant.soft => '柔和温润、低对比度的舒缓色系',
  FlexSchemeVariant.vivid => '高饱和明快色彩，视觉冲击更强',
  FlexSchemeVariant.vividSurfaces => '背景与卡片表面带更明显主题染色',
  FlexSchemeVariant.highContrast => '增强对比度，轮廓与层次更清晰',
  FlexSchemeVariant.ultraContrast => '超高对比度，极致辨识度',
  FlexSchemeVariant.jolly => '轻快活泼的明亮色调',
  FlexSchemeVariant.vividBackground => '背景色更具主题色倾向',
  FlexSchemeVariant.oneHue => '单一色相延伸的统一色阶',
  FlexSchemeVariant.candyPop => '高对比糖果系鲜明配色',
  FlexSchemeVariant.chroma => '严格跟随种子色本身彩度',
};
