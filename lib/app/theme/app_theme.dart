import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

const _lightPalette = _Palette(
  campusBlue: Color(0xFF0B4F9C),
  campusBlueDeep: Color(0xFF083B75),
  ink: Color(0xFF14243B),
  muted: Color(0xFF5D7392),
  faint: Color(0xFF829AB1),
  canvas: Color(0xFFF6F8FB),
  line: Color(0xFFD9E2EE),
  lineSoft: Color(0xFFD9E2EE),
  surface: Colors.white,
  surfaceAlt: Color(0xFFF6F8FB),
  blueWash: Color(0xFFEAF2FA),
  accent: Color(0xFF2CB1BC),
  danger: Color(0xFFB42318),
  nowRed: Color(0xFFC2402A),
  cardShadow: Color(0x10000000),
);

/// 深色令牌：深蓝灰底 + 克制的亮蓝强调色。
/// 文字使用近白而不是纯白，减少长时间阅读的眩光。
const _darkPalette = _Palette(
  campusBlue: Color(0xFF5A97D6),
  campusBlueDeep: Color(0xFF2F6BA8),
  ink: Color(0xFFE6EDF6),
  muted: Color(0xFF9CAFC6),
  faint: Color(0xFF7589A2),
  canvas: Color(0xFF0D1520),
  line: Color(0xFF2A3A4E),
  lineSoft: Color(0xFF2A3A4E),
  surface: Color(0xFF161F2C),
  surfaceAlt: Color(0xFF111A26),
  blueWash: Color(0xFF1B2B3F),
  accent: Color(0xFF4CC8D1),
  danger: Color(0xFFF08A80),
  nowRed: Color(0xFFE46A52),
  cardShadow: Color(0x00000000),
);

abstract final class AppColors {
  static bool _isDark = false;

  /// 当前是否处于深色模式。由 [AppColors.setDark] 在应用根组件中维护。
  static bool get isDark => _isDark;

  static void setDark(bool value) {
    _isDark = value;
  }

  static _Palette get _palette => _isDark ? _darkPalette : _lightPalette;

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

  /// 传统色课程墨色组：每门课从这一组里按稳定哈希取色，
  /// 背景为同色纸调淡染，前景为对应墨色。整组在同一色温体系内，
  /// 避免随机色相造成的花哨感。
  static const _lightCoursePigments = <(Color, Color)>[
    (Color(0xFFEDF3FA), Color(0xFF2E5E8F)), // 靛蓝
    (Color(0xFFEAF4EE), Color(0xFF31734F)), // 竹青
    (Color(0xFFF7EFE7), Color(0xFF9A5A2B)), // 赭石
    (Color(0xFFF1ECF7), Color(0xFF6E4E8E)), // 绛紫
    (Color(0xFFF8ECE8), Color(0xFFA8432F)), // 砖红
    (Color(0xFFEAF0F6), Color(0xFF34506B)), // 黛青
  ];

  /// 深色课程卡：深色低饱和底 + 同色系浅墨字，保持六组色的辨识度。
  static const _darkCoursePigments = <(Color, Color)>[
    (Color(0xFF1E2F45), Color(0xFFA8C8F0)), // 靛蓝
    (Color(0xFF1C3328), Color(0xFF8FD0AB)), // 竹青
    (Color(0xFF362A1F), Color(0xFFE0B27C)), // 赭石
    (Color(0xFF2C2438), Color(0xFFC3A8E8)), // 绛紫
    (Color(0xFF382322), Color(0xFFE89A8A)), // 砖红
    (Color(0xFF222F3D), Color(0xFFA7BDD4)), // 黛青
  ];

  /// 当前模式下的课程色组。
  static List<(Color, Color)> get coursePigments =>
      _isDark ? _darkCoursePigments : _lightCoursePigments;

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

  static ThemeData forBrightness(
    Brightness brightness, {
    String? windowsFontFamily,
  }) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? _darkPalette : _lightPalette;
    final scheme = ColorScheme.fromSeed(
      seedColor: palette.campusBlue,
      brightness: brightness,
      surface: palette.surface,
    );

    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final onPrimary = isDark ? const Color(0xFF08131F) : Colors.white;
    // 数字统一等宽（tabular figures）：时间、周次、电量等数值在卡片里
    // 不会因比例数字宽度抖动。
    const numericFeatures = <FontFeature>[FontFeature.tabularFigures()];

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.canvas,
      splashFactory: InkSparkle.splashFactory,
      hoverColor: Colors.transparent,
      focusColor: palette.campusBlue.withValues(alpha: 0.10),
      highlightColor: Colors.transparent,
      splashColor: palette.campusBlue.withValues(alpha: 0.07),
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
          : const <String>[],
      textTheme: TextTheme(
        displaySmall: TextStyle(
          color: palette.ink,
          fontSize: isWindows ? 40 : 42,
          height: 1.18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.8,
          fontFeatures: numericFeatures,
        ),
        headlineSmall: TextStyle(
          color: palette.ink,
          fontSize: 24,
          height: 1.3,
          fontWeight: FontWeight.w700,
          fontFeatures: numericFeatures,
        ),
        titleMedium: TextStyle(
          color: palette.ink,
          fontSize: isWindows ? 16 : 15,
          height: 1.4,
          fontWeight: FontWeight.w600,
          fontFeatures: numericFeatures,
        ),
        bodyMedium: TextStyle(
          color: palette.muted,
          fontSize: 14,
          height: isWindows ? 1.55 : 1.7,
          fontWeight: FontWeight.w400,
          fontFeatures: numericFeatures,
        ),
        labelMedium: TextStyle(
          color: palette.muted,
          fontSize: 12,
          height: 1.4,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          fontFeatures: numericFeatures,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 16,
        ),
        hintStyle: TextStyle(
          color: palette.faint,
          fontSize: 13,
          fontWeight: FontWeight.w400,
        ),
        labelStyle: TextStyle(
          color: palette.muted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        prefixIconColor: palette.faint,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: palette.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: palette.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: palette.campusBlue, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: palette.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: palette.danger, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.campusBlue,
          foregroundColor: onPrimary,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          textStyle: TextStyle(
            fontSize: isWindows ? 14 : 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.campusBlue,
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.campusBlue,
          minimumSize: const Size(0, 40),
          side: BorderSide(color: palette.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.overlay),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: TextStyle(color: palette.ink, fontSize: 13),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark
            ? const Color(0xFF26384D)
            : const Color(0xFF17324F),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          height: 1.45,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.campusBlue;
          }
          return palette.line;
        }),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.campusBlue,
      ),
      dividerTheme: DividerThemeData(color: palette.line, thickness: 1),
    );
  }
}
