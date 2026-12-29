import 'package:flex_seed_scheme/flex_seed_scheme.dart' show FlexSchemeVariant;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/palettes/tonal_palette.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/app/theme/theme_palette.dart';
import 'package:neu_better_pro/app/widgets/miuix_widgets.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/auth/session_store.dart';
import 'package:neu_better_pro/core/plugins/plugin_models.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/home/home_page.dart';
import 'package:neu_better_pro/features/settings/widgets/theme_palette_section.dart';

class _MemorySettingsStore extends AppSettingsStore {
  _MemorySettingsStore(this.data);

  Map<String, dynamic> data;

  @override
  Future<AppSettings> read() async => AppSettings.fromJson(data);

  @override
  Future<void> save(AppSettings settings) async {
    data = settings.toJson();
  }
}

class _TestSessionStore implements SessionStore {
  _TestSessionStore(this.session);

  final AuthSession? session;

  @override
  Future<AuthSession?> read() async => session;

  @override
  Future<void> save(AuthSession session) async {}

  @override
  Future<void> clear() async {}
}

class _TestCredentialStore implements CredentialStore {
  @override
  Future<SavedCredentials?> read() async => null;

  @override
  Future<void> save(SavedCredentials value) async {}

  @override
  Future<void> clear() async {}
}

class _LocalPluginService extends PluginService {
  @override
  Future<PluginCatalog> fetchCatalog({bool force = false}) async =>
      const PluginCatalog(version: 1, plugins: []);
}

AuthSession _sampleSession() => AuthSession(
  studentId: '20260001',
  displayName: '测试同学',
  cookies: const {'pass.neu.edu.cn': 'JSESSIONID=abc'},
  createdAt: DateTime.utc(2026, 11, 8, 8),
  source: 'cas',
);

/// 构造一组 65 色（5 × 13 档）测试用 CorePalette（以暖橙/琥珀为主色）。
List<int> _sampleCorePalette({
  int accent1Hue = 30,
  int accent2Hue = 45,
  int accent3Hue = 120,
}) {
  const tones = <int>[
    0,
    10,
    20,
    30,
    40,
    50,
    60,
    70,
    80,
    90,
    95,
    99,
    100,
  ];
  assert(tones.length == TonalPalette.commonSize);
  final result = <int>[];
  final specs = <(double, double)>[
    (accent1Hue.toDouble(), 48),
    (accent2Hue.toDouble(), 16),
    (accent3Hue.toDouble(), 24),
    (accent1Hue.toDouble(), 6),
    (accent1Hue.toDouble(), 8),
  ];
  for (final (hue, chroma) in specs) {
    final palette = TonalPalette.of(hue, chroma);
    for (final tone in tones) {
      result.add(palette.get(tone));
    }
  }
  return result;
}

void main() {
  const dynamicChannel = MethodChannel('neu_better/dynamic_color');

  tearDown(() {
    AppColors.resetMobileSchemes();
    AppColors.setDark(false);
    AppColors.setDesktop(false);
    DynamicPalette.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dynamicChannel, null);
  });

  test('AppSettings defaults, JSON round-trip, and fallback for palette', () {
    const defaults = AppSettings();
    expect(defaults.dynamicColor, isFalse);
    expect(defaults.paletteVariant, FlexSchemeVariant.tonalSpot);
    expect(defaults.themeColorValue, 0);

    final custom = defaults.copyWith(
      dynamicColor: true,
      paletteVariant: FlexSchemeVariant.vibrant,
      themeColorValue: 2,
    );
    final decoded = AppSettings.fromJson(custom.toJson());
    expect(decoded.dynamicColor, isTrue);
    expect(decoded.paletteVariant, FlexSchemeVariant.vibrant);
    expect(decoded.themeColorValue, 2);

    final fallback = AppSettings.fromJson(const {
      'dynamicColor': 'invalid',
      'paletteVariant': 'unknown_variant',
      'themeColorValue': -5,
    });
    expect(fallback.dynamicColor, isFalse);
    expect(fallback.paletteVariant, FlexSchemeVariant.tonalSpot);
    expect(fallback.themeColorValue, 0);

    final legacyLastPreset = AppSettings.fromJson(const {
      'themeColorValue': 20,
    });
    expect(legacyLastPreset.themeColorValue, 19);
  });

  test('CorePalettesExt converts 65-int CorePalette into M3 ColorSchemes', () {
    final paletteInts = _sampleCorePalette();
    final palettes = CorePalettesExt.fromList(paletteInts);
    final light = palettes.toColorScheme(brightness: Brightness.light);
    final dark = palettes.toColorScheme(brightness: Brightness.dark);

    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(light.primary, isNot(equals(dark.primary)));
    expect(light.surface, isNot(equals(dark.surface)));
    expect(kThemeColorPresets.length, 20);
    expect(kThemeColorPresets.first.label, '东大蓝');
    expect(kThemeColorPresets[1].label, '默认绿');
    expect(kThemeColorPresets[2].label, '粉红色');
    expect(kThemeColorPresets.any((p) => p.label == '小米蓝'), isFalse);
  });

  test('buildSeedColorScheme memoizes identical inputs', () {
    final first = buildSeedColorScheme(
      kDefaultThemeSeed,
      FlexSchemeVariant.tonalSpot,
      Brightness.light,
    );
    final second = buildSeedColorScheme(
      kDefaultThemeSeed,
      FlexSchemeVariant.tonalSpot,
      Brightness.light,
    );
    expect(identical(first, second), isTrue);
  });

  testWidgets(
    'switching light and dark theme updates colors in place without remounting HomePage',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844)
        ..padding = const FakeViewPadding(top: 44, bottom: 28);
      addTearDown(tester.view.reset);

      final store = _MemorySettingsStore({
        'autoUpdate': false,
        'themePreference': ThemePreference.light.name,
      });
      final controller = AppSettingsController(
        store: store,
        initial: await store.read(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith((_) => controller),
            homePluginServiceProvider.overrideWithValue(_LocalPluginService()),
            sessionStoreProvider.overrideWithValue(
              _TestSessionStore(_sampleSession()),
            ),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await tester.pumpAndSettle();

      final initialHomeState = tester.state(find.byType(HomePage));
      expect(AppColors.isDark, isFalse);

      // 切换到深色：HomePage State 实例必须保持不变（无卸载重挂载），且配色立即切换。
      controller.setThemePreference(ThemePreference.dark);
      await tester.pump();
      expect(identical(tester.state(find.byType(HomePage)), initialHomeState), isTrue);
      expect(AppColors.isDark, isTrue);
      expect(
        Theme.of(tester.element(find.byType(MiuixBottomNavBar))).colorScheme.surface,
        const Color(0xFF000000),
      );

      // 切回浅色：同样保持同一 State 实例。
      controller.setThemePreference(ThemePreference.light);
      await tester.pump();
      expect(identical(tester.state(find.byType(HomePage)), initialHomeState), isTrue);
      expect(AppColors.isDark, isFalse);
      expect(
        Theme.of(tester.element(find.byType(MiuixBottomNavBar))).colorScheme.surface,
        const Color(0xFFF7F7F7),
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Android applies dynamic wallpaper palette by default and switches styles/colors',
    (tester) async {
      final wallpaperColors = _sampleCorePalette(accent1Hue: 25);
      final expectedDynamicLight = CorePalettesExt.fromList(
        wallpaperColors,
      ).toColorScheme(brightness: Brightness.light);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dynamicChannel, (call) async {
            if (call.method == 'getCorePalette') {
              return wallpaperColors;
            }
            return null;
          });

      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844)
        ..padding = const FakeViewPadding(top: 44, bottom: 28);
      addTearDown(tester.view.reset);

      final store = _MemorySettingsStore({
        'autoUpdate': false,
        'themePreference': ThemePreference.light.name,
      });
      final controller = AppSettingsController(
        store: store,
        initial: await store.read(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith((_) => controller),
            homePluginServiceProvider.overrideWithValue(_LocalPluginService()),
            sessionStoreProvider.overrideWithValue(
              _TestSessionStore(_sampleSession()),
            ),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 默认关闭动态取色，使用东大蓝强调色 + 纯净 MIUIX 中性背景。
      final expectedDefaultLight = applyMiuixNeutralSurfaces(
        buildSeedColorScheme(
          kDefaultThemeSeed,
          FlexSchemeVariant.tonalSpot,
          Brightness.light,
        ),
        Brightness.light,
      );
      final navContext = tester.element(find.byType(MiuixBottomNavBar));
      expect(
        Theme.of(navContext).colorScheme.primary,
        expectedDefaultLight.primary,
      );
      expect(Theme.of(navContext).colorScheme.surface, const Color(0xFFF7F7F7));
      expect(
        Theme.of(navContext).colorScheme.surfaceContainerLow,
        const Color(0xFFFFFFFF),
      );
      expect(AppColors.campusBlue, expectedDefaultLight.primary);

      // 进入「设置」页，验证开关初始关闭，且可开启壁纸动态取色（仅改强调色）。
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('动态取色'), findsOneWidget);
      expect(find.text('调色板风格'), findsOneWidget);
      await tester.tap(find.text('动态取色'));
      await tester.pumpAndSettle();
      expect(controller.dynamicColor, isTrue);
      expect(find.text('已启用 · 提取壁纸强调色（保持 MIUIX 纯净背景）'), findsOneWidget);
      final dynContext = tester.element(find.byType(ThemePaletteSection));
      expect(
        Theme.of(dynContext).colorScheme.primary,
        expectedDynamicLight.primary,
      );
      expect(Theme.of(dynContext).colorScheme.surface, const Color(0xFFF7F7F7));
      expect(
        Theme.of(dynContext).colorScheme.surfaceContainerLow,
        const Color(0xFFFFFFFF),
      );

      // 关闭「动态取色」，展开内置主题色与调色板风格。
      await tester.tap(find.text('动态取色'));
      await tester.pumpAndSettle();
      expect(controller.dynamicColor, isFalse);
      expect(find.text('小米蓝'), findsNothing);
      expect(find.text('东大蓝'), findsOneWidget);
      expect(find.text('默认绿'), findsOneWidget);
      expect(find.text('粉红色'), findsOneWidget);
      expect(find.text('自定义'), findsOneWidget);

      // 选择调色板风格「Vibrant」。
      await tester.tap(find.text('调色板风格'));
      await tester.pumpAndSettle();
      final vibrantTile = find.text('Vibrant');
      await tester.ensureVisible(vibrantTile);
      await tester.tap(vibrantTile);
      await tester.pumpAndSettle();
      expect(controller.paletteVariant, FlexSchemeVariant.vibrant);

      // 选择内置主题色「粉红色」。
      final pinkSwatch = find.text('粉红色');
      await tester.ensureVisible(pinkSwatch);
      await tester.tap(pinkSwatch);
      await tester.pumpAndSettle();
      final expectedPink = applyMiuixNeutralSurfaces(
        buildSeedColorScheme(
          kThemeColorPresets[2].color,
          FlexSchemeVariant.vibrant,
          Brightness.light,
        ),
        Brightness.light,
      );
      final settingsContext = tester.element(find.byType(ThemePaletteSection));
      expect(Theme.of(settingsContext).colorScheme.primary, expectedPink.primary);
      expect(AppColors.campusBlue, expectedPink.primary);

      // 打开自定义取色器并输入 Hex 确认生效。
      final customSwatch = find.text('自定义');
      await tester.ensureVisible(customSwatch);
      await tester.tap(customSwatch);
      await tester.pumpAndSettle();
      expect(find.byType(SlideColorPicker), findsOneWidget);
      await tester.enterText(find.byType(TextField), '00AA88');
      await tester.pump();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      final expectedCustom = applyMiuixNeutralSurfaces(
        buildSeedColorScheme(
          const Color(0xFF00AA88),
          FlexSchemeVariant.vibrant,
          Brightness.light,
        ),
        Brightness.light,
      );
      expect(controller.themeColorValue, 0xFF00AA88);
      final updatedContext = tester.element(find.byType(ThemePaletteSection));
      expect(
        Theme.of(updatedContext).colorScheme.primary,
        expectedCustom.primary,
      );
      expect(AppColors.campusBlue, expectedCustom.primary);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
