import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme_palette.dart' show applyMiuixNeutralSurfaces;

/// 浅色 / 深色两套令牌值。界面只通过 [AppColors] 取色，
/// 由 `AppColors.setDark` 在应用根部统一切换。
@immutable
class _Palette {
  const _Palette({
    required this.campusBlue,
    required this.campusBlueDeep,
    required this.ink,
    required this.muted,
    required this.faint,
    required this.canvas,
    required this.line,
    required this.lineSoft,
    required this.surface,
    required this.surfaceAlt,
    required this.blueWash,
    required this.accent,
    required this.danger,
    required this.nowRed,
    required this.cardShadow,
  });

  final Color campusBlue;
  final Color campusBlueDeep;
  final Color ink;
  final Color muted;
  final Color faint;
  final Color canvas;
  final Color line;
  final Color lineSoft;
  final Color surface;
  final Color surfaceAlt;
  final Color blueWash;
  final Color accent;
  final Color danger;
  final Color nowRed;
  final Color cardShadow;
}

/// 深色 / 浅色双端统一采用 HyperOS / MIUIX 中性表面令牌与 10 色柔和粉彩课程色板。
/// 强调色默认小米蓝 `#3482FF`（浅）/ `#277AF7`（深），支持通过调色板实时切换。
/// MIUIX / HyperOS 默认强调色（小米蓝）。
const Color _miuixLightPrimary = Color(0xFF3482FF);
const Color _miuixDarkPrimary = Color(0xFF277AF7);

/// MIUIX / HyperOS 默认浅色 / 深色 ColorScheme。
final ColorScheme _defaultM3LightScheme = applyMiuixNeutralSurfaces(
  ColorScheme.fromSeed(
    seedColor: _miuixLightPrimary,
    brightness: Brightness.light,
  ),
  Brightness.light,
  primaryOverride: _miuixLightPrimary,
);
final ColorScheme _defaultM3DarkScheme = applyMiuixNeutralSurfaces(
  ColorScheme.fromSeed(
    seedColor: _miuixDarkPrimary,
    brightness: Brightness.dark,
  ),
  Brightness.dark,
  primaryOverride: _miuixDarkPrimary,
);

ColorScheme _m3LightScheme = _defaultM3LightScheme;
ColorScheme _m3DarkScheme = _defaultM3DarkScheme;

_Palette _paletteFromM3(ColorScheme scheme) {
  final isDark = scheme.brightness == Brightness.dark;
  return _Palette(
    campusBlue: scheme.primary,
    campusBlueDeep: scheme.onPrimaryContainer,
    ink: scheme.onSurface,
    muted: scheme.onSurfaceVariant,
    faint: isDark ? const Color(0xFF636369) : const Color(0xFF9C9CA3),
    canvas: scheme.surface,
    line: scheme.outlineVariant,
    lineSoft: isDark ? const Color(0xFF242426) : const Color(0xFFEFEFF2),
    surface: scheme.surfaceContainerLow,
    surfaceAlt: scheme.surfaceContainerHigh,
    blueWash: scheme.primaryContainer,
    accent: scheme.tertiary,
    danger: scheme.error,
    nowRed: scheme.error,
    cardShadow: isDark ? Colors.transparent : const Color(0x0D000000),
  );
}

_Palette _m3LightPalette = _paletteFromM3(_m3LightScheme);
_Palette _m3DarkPalette = _paletteFromM3(_m3DarkScheme);

abstract final class AppColors {
  static bool _isDark = false;
  static bool _isDesktop = false;

  /// Android / Mobile 使用的纯正 Material Design 3 色彩方案。
  static ColorScheme get m3LightScheme => _m3LightScheme;
  static ColorScheme get m3DarkScheme => _m3DarkScheme;
  static ColorScheme get colorScheme =>
      _isDark ? _m3DarkScheme : _m3LightScheme;

  /// 更新移动端当前生效的浅色 / 深色 [ColorScheme]（支持动态取色与调色板风格切换）。
  static void setMobileSchemes(ColorScheme light, ColorScheme dark) {
    if (light != _m3LightScheme) {
      _m3LightScheme = light;
      _m3LightPalette = _paletteFromM3(light);
    }
    if (dark != _m3DarkScheme) {
      _m3DarkScheme = dark;
      _m3DarkPalette = _paletteFromM3(dark);
    }
  }

  /// 重置移动端配色为默认东大校色蓝 M3 方案（主要供测试清理静态状态）。
  static void resetMobileSchemes() {
    setMobileSchemes(_defaultM3LightScheme, _defaultM3DarkScheme);
  }

  /// 当前是否处于深色模式。由 [AppColors.setDark] 在应用根组件中维护。
  static bool get isDark => _isDark;

  /// 当前是否为桌面端（Windows）。由 [AppColors.setDesktop] 维护。
  static bool get isDesktop => _isDesktop;

  static void setDark(bool value) {
    _isDark = value;
  }

  static void setDesktop(bool value) {
    _isDesktop = value;
  }

  static _Palette get _palette => _isDark ? _m3DarkPalette : _m3LightPalette;

  static Color get campusBlue => _palette.campusBlue;
  static Color get campusBlueDeep => _palette.campusBlueDeep;
  static Color get ink => _palette.ink;
  static Color get muted => _palette.muted;
  static Color get canvas => _palette.canvas;
  static Color get line => _palette.line;
  static Color get lineSoft => _palette.lineSoft;
  static Color get faint => _palette.faint;
  static Color get accent => _palette.accent;
  static Color get danger => _palette.danger;
  static Color get cardShadow => _palette.cardShadow;

  /// 朱：只用于考试卡片与"当前时间线"，让红色在界面里始终意味着"此刻/紧要"。
  static Color get nowRed => _palette.nowRed;

  /// 卡片 / 侧栏 / 输入框等"抬升面"底色：浅色为白，深色为深色卡片面。
  static Color get surface => _palette.surface;

  /// 次级内容面：分组容器、侧栏底色、列表中的轻量分区。
  static Color get surfaceAlt => _palette.surfaceAlt;

  /// 品牌蓝的极淡洗色：选中态、未读胶囊、焦点卡底色。
  static Color get blueWash => _palette.blueWash;

  /// 移动端与桌面端统一使用柔和莫兰迪粉彩课程色板（浅色）。
  static const _m3LightCoursePigments = <(Color, Color)>[
    (Color(0xFFEAF2FE), Color(0xFF335C99)), // 雾霭蓝
    (Color(0xFFE8F5EE), Color(0xFF2D6A4F)), // 薄荷青
    (Color(0xFFF2ECFC), Color(0xFF5E4794)), // 薰衣紫
    (Color(0xFFFDF0E6), Color(0xFF9A5528)), // 蜜桃杏
    (Color(0xFFE6F5F8), Color(0xFF26687A)), // 海盐青
    (Color(0xFFFDEEF3), Color(0xFF994362)), // 樱花粉
    (Color(0xFFF0F6E4), Color(0xFF4E6E2A)), // 青柠酪
    (Color(0xFFFDEEEB), Color(0xFFA14B3C)), // 珊瑚橘
    (Color(0xFFECEFFB), Color(0xFF445299)), // 晴空靛
    (Color(0xFFFBF5E4), Color(0xFF85641E)), // 奶油琥
  ];

  /// 移动端柔和暗夜粉彩课程色板（深色，低饱和暗底 + 柔和粉彩浅字）。
  static const _m3DarkCoursePigments = <(Color, Color)>[
    (Color(0xFF1D293B), Color(0xFFB4D0FA)), // 雾霭蓝
    (Color(0xFF1B2C25), Color(0xFFA9DBC0)), // 薄荷青
    (Color(0xFF282238), Color(0xFFD2C2F5)), // 薰衣紫
    (Color(0xFF33261E), Color(0xFFF2C9A6)), // 蜜桃杏
    (Color(0xFF1A2B30), Color(0xFFA6D8E3)), // 海盐青
    (Color(0xFF332129), Color(0xFFF2BBD0)), // 樱花粉
    (Color(0xFF242C1D), Color(0xFFC5DDA6)), // 青柠酪
    (Color(0xFF342220), Color(0xFFF2BDB3)), // 珊瑚橘
    (Color(0xFF21253A), Color(0xFFBDC6F7)), // 晴空靛
    (Color(0xFF302A1D), Color(0xFFEDD49C)), // 奶油琥
  ];

  /// 当前模式下的课程色组（双端统一 10 色柔和莫兰迪粉彩）。
  static List<(Color, Color)> get coursePigments =>
      _isDark ? _m3DarkCoursePigments : _m3LightCoursePigments;

  /// 按课程名稳定取一组 (背景, 墨色)。
  static (Color, Color) pigmentFor(String key) {
    final pigments = coursePigments;
    return pigments[(key.hashCode & 0x7fffffff) % pigments.length];
  }
}

/// 统一的圆角尺度。控件、内容卡、浮层各有一个档位，避免页面间出现
/// 8/9/10/11/13/14/16/20/22 等互不相干的数值。
abstract final class AppRadii {
  static const double control = 11;
  static const double small = 12;
  static const double card = 18;
  static const double overlay = 22;
  static const double pill = 999;
}

/// 4px 基础间距尺度的常用档位。
abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

abstract final class AppTheme {
  static const windowsBundledFontFamily = 'NEU Noto Sans SC';
  static const windowsSystemFontFamily = 'Segoe UI Variable Text';
  static const _windowsFontDirectory = 'assets/fonts/noto-sans-sc';

  static Future<void> loadWindowsFont() async {
    final loader = FontLoader(windowsBundledFontFamily)
      ..addFont(rootBundle.load('$_windowsFontDirectory/NotoSansSC-VF.ttf'));
    await loader.load();
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(const [
        'Noto Sans SC',
      ], await rootBundle.loadString('$_windowsFontDirectory/OFL.txt'));
    });
  }

  static ThemeData get light => forBrightness(Brightness.light);

  static ThemeData get dark => forBrightness(Brightness.dark);

  /// 移动端全局 Edge-to-Edge 系统栏样式（透明状态栏与小白条，关闭厂商对比度遮罩）。
  static SystemUiOverlayStyle edgeToEdgeOverlayStyle({
    required bool isDark,
    bool? statusBarDarkIcons,
  }) {
    final darkStatus = statusBarDarkIcons ?? !isDark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: darkStatus ? Brightness.dark : Brightness.light,
      statusBarBrightness: darkStatus ? Brightness.light : Brightness.dark,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }

  static ThemeData forBrightness(
    Brightness brightness, {
    String? windowsFontFamily,
    ColorScheme? mobileColorScheme,
  }) {
    final isDark = brightness == Brightness.dark;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    // 数字统一等宽（tabular figures）：时间、周次、电量等数值在卡片里
    // 不会因比例数字宽度抖动。
    const numericFeatures = <FontFeature>[FontFeature.tabularFigures()];

    return _buildMiuixTheme(
      brightness: brightness,
      isDark: isDark,
      isWindows: isWindows,
      windowsFontFamily: windowsFontFamily,
      numericFeatures: numericFeatures,
      colorScheme:
          mobileColorScheme ?? (isDark ? _m3DarkScheme : _m3LightScheme),
    );
  }

  /// 双端统一的 HyperOS / MIUIX 主题：完整语义 ColorScheme、纯净中性底色、
  /// 无描边大圆角卡片与填充式输入框；Windows 端额外注入内置 Noto Sans SC /
  /// 系统默认 / 导入字体族与柔和悬停反馈。
  static ThemeData _buildMiuixTheme({
    required Brightness brightness,
    required bool isDark,
    required bool isWindows,
    required String? windowsFontFamily,
    required List<FontFeature> numericFeatures,
    required ColorScheme colorScheme,
  }) {
    final scheme = colorScheme;
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      fontFamily: isWindows
          ? windowsFontFamily ?? windowsBundledFontFamily
          : null,
      fontFamilyFallback: isWindows
          ? const [
              'Segoe UI',
              'Microsoft YaHei UI',
              'Microsoft YaHei',
              'Segoe UI Emoji',
            ]
          : null,
    );
    TextStyle? withTab(TextStyle? style) =>
        style?.copyWith(fontFeatures: numericFeatures);

    final defaultTypo = Typography.material2021(
      platform: isWindows ? TargetPlatform.windows : TargetPlatform.android,
    );
    final seededText = isWindows
        ? (isDark ? defaultTypo.white : defaultTypo.black)
              .apply(
                fontFamily: windowsFontFamily ?? windowsBundledFontFamily,
                fontFamilyFallback: const [
                  'Segoe UI',
                  'Microsoft YaHei UI',
                  'Microsoft YaHei',
                  'Segoe UI Emoji',
                ],
              )
              .merge(base.textTheme)
        : base.textTheme;

    final textTheme = seededText.copyWith(
      displayLarge: withTab(seededText.displayLarge),
      displayMedium: withTab(seededText.displayMedium),
      displaySmall: withTab(seededText.displaySmall),
      headlineLarge: withTab(seededText.headlineLarge),
      headlineMedium: withTab(seededText.headlineMedium),
      headlineSmall: withTab(seededText.headlineSmall)?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      titleLarge: withTab(seededText.titleLarge)?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      titleMedium: withTab(seededText.titleMedium)?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      titleSmall: withTab(seededText.titleSmall),
      bodyLarge: withTab(seededText.bodyLarge),
      bodyMedium: isWindows
          ? withTab(seededText.bodyMedium)?.copyWith(
              fontSize: 14,
              height: 1.55,
            )
          : withTab(seededText.bodyMedium),
      bodySmall: withTab(seededText.bodySmall),
      labelLarge: withTab(seededText.labelLarge)?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      labelMedium: withTab(seededText.labelMedium),
      labelSmall: withTab(seededText.labelSmall),
    );

    return base.copyWith(
      textTheme: textTheme,
      splashFactory: InkRipple.splashFactory,
      hoverColor: isWindows ? scheme.primary.withValues(alpha: 0.05) : null,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        systemOverlayStyle: edgeToEdgeOverlayStyle(isDark: isDark),
        titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        elevation: 0,
        backgroundColor: isDark ? const Color(0xFF101012) : Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return (textTheme.labelSmall ?? const TextStyle()).copyWith(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return isDark ? const Color(0xFF38383D) : const Color(0xFFD8D8DF);
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackOutlineWidth: const WidgetStatePropertyAll(0),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide.none,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHigh,
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(0, 44),
          side: BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 0,
        highlightElevation: 0,
        backgroundColor: scheme.primary,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        side: BorderSide.none,
        selectedColor: scheme.primaryContainer,
        backgroundColor: scheme.surfaceContainerHigh,
        checkmarkColor: scheme.onPrimaryContainer,
        labelStyle: textTheme.labelLarge?.copyWith(color: scheme.onSurface),
        secondaryLabelStyle: textTheme.labelLarge?.copyWith(
          color: scheme.onPrimaryContainer,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          side: const WidgetStatePropertyAll(BorderSide.none),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.surfaceContainerLow;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.onSurface;
            }
            return scheme.onSurfaceVariant;
          }),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
        ),
        labelStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        prefixIconColor: scheme.onSurfaceVariant,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
        ),
        titleTextStyle: textTheme.headlineSmall?.copyWith(
          color: scheme.onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: scheme.outlineVariant,
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(26),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: 2,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark
            ? const Color(0xFF2C2C2E)
            : const Color(0xFF1A1A1A),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
        actionTextColor: scheme.primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 0.6,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
