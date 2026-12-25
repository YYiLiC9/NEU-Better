import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:neu_better_pro/features/timetable/timetable_models.dart';
import 'package:neu_better_pro/features/timetable/timetable_page.dart';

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

TimetableData _sampleTimetable() {
  final now = DateTime.now();
  final todayStart = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(Duration(days: now.weekday - 1));
  return TimetableData(
    termName: '2026-2027 秋季学期',
    totalWeeks: 16,
    currentWeek: 1,
    termStartDate: todayStart,
    sessions: [
      CourseSession(
        id: 'c1',
        name: '机器学习与模式识别',
        teacher: '李老师',
        room: '浑南校区一号教学楼 305',
        className: '计算机硕 1 班',
        day: now.weekday,
        startPeriod: 1,
        endPeriod: 2,
        weeks: const {1, 2, 3, 4},
      ),
    ],
    exams: const [],
  );
}

void main() {
  for (final scenario in [
    (
      name: 'mobile 390x844 light',
      size: const Size(390, 844),
      theme: ThemePreference.light,
    ),
    (
      name: 'mobile 390x844 dark',
      size: const Size(390, 844),
      theme: ThemePreference.dark,
    ),
    (
      name: 'mobile 360x780 light',
      size: const Size(360, 780),
      theme: ThemePreference.light,
    ),
  ]) {
    testWidgets(
      'Android Material Design 3 UI renders cleanly (${scenario.name})',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = scenario.size
          ..padding = const FakeViewPadding(top: 44, bottom: 28);
        addTearDown(() {
          tester.view.reset();
          AppColors.setDark(false);
          AppColors.setDesktop(false);
          AppColors.resetMobileSchemes();
          DynamicPalette.resetForTest();
        });

        final loginStore = _MemorySettingsStore({
          'autoUpdate': false,
          'themePreference': scenario.theme.name,
        });
        final loginController = AppSettingsController(
          store: loginStore,
          initial: await loginStore.read(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith((_) => loginController),
              sessionStoreProvider.overrideWithValue(_TestSessionStore(null)),
              credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
            ],
            child: const NeuBetterApp(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('自强不息　知行合一'), findsOneWidget);
        expect(find.text('登录你的校园账号'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();

        final appStore = _MemorySettingsStore({
          'autoUpdate': false,
          'themePreference': scenario.theme.name,
        });
        final appController = AppSettingsController(
          store: appStore,
          initial: await appStore.read(),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWith((_) => appController),
              homePluginServiceProvider.overrideWithValue(_LocalPluginService()),
              sessionStoreProvider.overrideWithValue(
                _TestSessionStore(_sampleSession()),
              ),
              credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
              timetableDataProvider.overrideWith((_) => _sampleTimetable()),
            ],
            child: const NeuBetterApp(),
          ),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 20 && find.text('余额中心').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('余额中心'), findsOneWidget);
        expect(find.byType(MiuixBottomNavBar), findsOneWidget);
        final homeContext = tester.element(find.byType(MiuixBottomNavBar));
        final homeTheme = Theme.of(homeContext);
        expect(homeTheme.useMaterial3, isTrue);
        expect(
          homeTheme.colorScheme.primary,
          scenario.theme == ThemePreference.dark
              ? AppColors.m3DarkScheme.primary
              : AppColors.m3LightScheme.primary,
        );
        expect(
          homeTheme.colorScheme.surface,
          scenario.theme == ThemePreference.dark
              ? const Color(0xFF000000)
              : const Color(0xFFF7F7F7),
        );
        expect(
          homeTheme.colorScheme.surfaceContainerLow,
          scenario.theme == ThemePreference.dark
              ? const Color(0xFF1C1C1E)
              : const Color(0xFFFFFFFF),
        );
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('余额中心'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('返回首页'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('返回首页'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('添加卡片'));
        await tester.pumpAndSettle();
        expect(find.text('插件库'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('课表'));
        await tester.pumpAndSettle();
        expect(find.text('机器学习与模式识别'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('日视图'));
        await tester.pumpAndSettle();
        expect(find.text('机器学习与模式识别'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('设置'));
        await tester.pumpAndSettle();
        expect(find.text('跟随系统'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('课表').first);
        await tester.pumpAndSettle();
        expect(find.text('每周起始日'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('通知').first);
        await tester.pumpAndSettle();
        expect(find.text('校园通知'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('通用'));
        await tester.pumpAndSettle();
        expect(find.text('自动检查更新（来源 GitHub）'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }
}
