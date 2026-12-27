import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';

class _MemorySettingsStore extends AppSettingsStore {
  Map<String, dynamic> data = {'autoUpdate': false};

  @override
  Future<AppSettings> read() async => AppSettings.fromJson(data);

  @override
  Future<void> save(AppSettings settings) async {
    data = settings.toJson();
  }
}

class _SignedIn extends AuthController {
  @override
  AuthState build() => AuthAuthenticated(
    AuthSession(
      studentId: 'win-miuix-test',
      displayName: '桌面测试',
      cookies: const {},
      createdAt: DateTime.utc(2026, 12, 26),
      source: 'cas',
    ),
  );
}

void main() {
  testWidgets(
    'Windows uses MIUIX surfaces, hides e码通 and dynamic color, and exposes palette presets',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 780);
      addTearDown(tester.view.reset);

      final store = _MemorySettingsStore();
      final controller = AppSettingsController(
        store: store,
        initial: const AppSettings(autoUpdate: false),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith((_) => controller),
            authControllerProvider.overrideWith(_SignedIn.new),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await tester.pumpAndSettle();

      // MIUIX 浅色令牌 + 默认小米蓝，且 PC 端不显示 e码通
      expect(AppColors.isDesktop, isTrue);
      expect(AppColors.canvas, const Color(0xFFF7F7F7));
      expect(AppColors.surface, const Color(0xFFFFFFFF));
      expect(AppColors.campusBlue, const Color(0xFF3482FF));
      expect(find.text('e码通'), findsNothing);
      expect(find.text('首页'), findsWidgets);
      expect(find.text('课表'), findsWidgets);
      expect(tester.takeException(), isNull);

      // 打开 PC 两栏设置弹窗：显示调色板、主题色、字体设置，不显示动态取色
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.text('调色板'), findsOneWidget);
      expect(find.text('主题色'), findsOneWidget);
      expect(find.text('界面字体'), findsOneWidget);
      expect(find.text('字体大小'), findsOneWidget);
      expect(find.text('动态取色'), findsNothing);

      // 切换主题色预设（东大蓝 = 索引 1）
      await tester.tap(find.text('东大蓝'));
      await tester.pumpAndSettle();
      expect(controller.themeColorValue, 1);
      expect(AppColors.campusBlue, isNot(const Color(0xFF3482FF)));

      // 切换深色模式：验证纯黑 OLED 画布 #000000 与深灰卡片 #1C1C1E
      await tester.tap(find.text('深色'));
      await tester.pumpAndSettle();
      expect(AppColors.isDark, isTrue);
      expect(AppColors.canvas, const Color(0xFF000000));
      expect(AppColors.surface, const Color(0xFF1C1C1E));

      // 切回默认主题色与浅色模式，确保静态状态干净
      controller.setThemeColorValue(0);
      controller.setThemePreference(ThemePreference.light);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
