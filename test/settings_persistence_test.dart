import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flex_seed_scheme/flex_seed_scheme.dart' show FlexSchemeVariant;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/palettes/tonal_palette.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/app/theme/app_theme.dart';
import 'package:neu_better_pro/app/theme/theme_palette.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/auth/session_store.dart';
import 'package:neu_better_pro/core/plugins/plugin_models.dart';
import 'package:neu_better_pro/core/plugins/plugin_registry.dart';
import 'package:neu_better_pro/core/plugins/plugin_service.dart';
import 'package:neu_better_pro/core/settings/app_font.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/core/storage/account_scope.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/home/home_page.dart';
import 'package:neu_better_pro/features/settings/widgets/theme_palette_section.dart';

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

class _FakePluginRegistry extends PluginRegistry {
  _FakePluginRegistry(this._versions);

  final Map<String, String> _versions;

  @override
  Map<String, String> get installed => _versions;

  @override
  Future<void> load() async {}
}

class _FakePluginService extends PluginService {
  _FakePluginService({
    this.manifests = const <PluginManifest>[],
    Map<String, String> installed = const <String, String>{},
  }) : super(registry: _FakePluginRegistry(installed), appVersion: 'test');

  final List<PluginManifest> manifests;

  @override
  Future<PluginCatalog> fetchCatalog({bool force = false}) async =>
      PluginCatalog(version: 1, plugins: manifests);

  @override
  Future<List<PluginManifest>> readInstalledManifests() async => manifests;
}

class _DelayedSequenceStore extends AppSettingsStore {
  _DelayedSequenceStore(this._reads);

  final List<Completer<AppSettings>> _reads;
  int _index = 0;

  @override
  Future<AppSettings> read() {
    final idx = _index++;
    return _reads[idx].future;
  }

  @override
  Future<void> save(AppSettings settings) async {}
}

class _ThrowingOnceStore extends AppSettingsStore {
  bool throwNext = true;
  AppSettings? saved;

  @override
  Future<AppSettings> read() async => saved ?? const AppSettings();

  @override
  Future<void> save(AppSettings settings) async {
    if (throwNext) {
      throwNext = false;
      throw const FileSystemException('transient disk error');
    }
    saved = settings;
  }
}

PluginManifest _demoManifest() => const PluginManifest(
  id: 'demo',
  name: '演示插件',
  description: '演示插件',
  version: '1.0.0',
  minAppVersion: '1.0.0',
  rendererVersion: 1,
  startPage: 'home',
  pages: <String, PluginPageSpec>{
    'home': PluginPageSpec(title: '首页', body: <PluginComponentSpec>[]),
  },
  raw: <String, Object?>{},
);

AuthSession _session(String studentId) => AuthSession(
  studentId: studentId,
  displayName: '测试同学',
  cookies: const <String, String>{'pass.neu.edu.cn': 'JSESSIONID=abc'},
  createdAt: DateTime.utc(2026, 12, 27, 8),
  source: 'cas',
);

List<int> _sampleCorePalette({int accent1Hue = 28}) {
  const tones = <int>[0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 95, 99, 100];
  final specs = <(double, double)>[
    (accent1Hue.toDouble(), 48),
    ((accent1Hue + 15).toDouble(), 16),
    ((accent1Hue + 90).toDouble(), 24),
    (accent1Hue.toDouble(), 6),
    (accent1Hue.toDouble(), 8),
  ];
  final result = <int>[];
  for (final (hue, chroma) in specs) {
    final palette = TonalPalette.of(hue, chroma);
    for (final tone in tones) {
      result.add(palette.get(tone));
    }
  }
  return result;
}

Future<void> _waitIo(WidgetTester tester, {int ms = 120}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _pumpUntilCardReady(
  WidgetTester tester, {
  String readyCardId = 'dorm',
}) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final card = find.byKey(ValueKey<String>('card-$readyCardId'));
  for (var i = 0; i < 40 && card.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(card, findsOneWidget);
}

Future<void> _flushController(
  WidgetTester tester,
  AppSettingsController controller,
) async {
  var done = false;
  controller.flush().whenComplete(() => done = true);
  for (var i = 0; i < 80 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done, isTrue, reason: 'settings flush did not complete in time');
}

void main() {
  const dynamicChannel = MethodChannel('neu_better/dynamic_color');
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('neu_better_persist_test_');
    AccountScope.setStorageRootForTest(tempDir.path);
    AccountScope.clear();
  });

  tearDown(() {
    AppColors.resetMobileSchemes();
    AppColors.setDark(false);
    AppColors.setDesktop(false);
    DynamicPalette.resetForTest();
    AccountScope.setStorageRootForTest(null);
    AccountScope.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dynamicChannel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('AccountScope and atomic writes', () {
    test('empty or cleared scope normalizes to guest', () {
      AccountScope.clear();
      expect(AccountScope.id, 'guest');
      expect(AccountScope.scopedName('settings.json'), 'settings_guest.json');
      AccountScope.setAccount('   ');
      expect(AccountScope.id, 'guest');
      expect(AccountScope.scopedName('settings.json'), 'settings_guest.json');
      AccountScope.setAccount('2026/0001');
      expect(AccountScope.scopedName('settings.json'), 'settings_2026_0001.json');
      expect(
        AccountScope.emptyScopeLegacyFiles('settings.json').first.path,
        endsWith('settings_.json'),
      );
    });

    test('writeStringAtomic writes valid JSON without leaving .tmp files', () async {
      final target = File('${tempDir.path}${Platform.pathSeparator}sample.json');
      await AccountScope.writeStringAtomic(target, '{"ok":true,"label":"中文"}');
      expect(target.existsSync(), isTrue);
      expect(jsonDecode(await target.readAsString()), {'ok': true, 'label': '中文'});
      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('AppSettingsStore migrates legacy settings.json and broken settings_.json', () async {
      final legacy = File(
        '${tempDir.path}${Platform.pathSeparator}settings.json',
      );
      await legacy.writeAsString(
        jsonEncode(
          const AppSettings(
            dynamicColor: true,
            themePreference: ThemePreference.dark,
            themeColorValue: 4,
          ).toJson(),
        ),
      );
      final migrated = await const AppSettingsStore().readForAccount('20260009');
      expect(migrated.dynamicColor, isTrue);
      expect(migrated.themePreference, ThemePreference.dark);
      expect(migrated.themeColorValue, 4);
      final scopedFile = AccountScope.scopedFiles(
        'settings.json',
        account: '20260009',
      ).first;
      expect(scopedFile.existsSync(), isTrue);

      final emptyLegacy = File(
        '${tempDir.path}${Platform.pathSeparator}settings_.json',
      );
      await emptyLegacy.writeAsString(
        jsonEncode(
          const AppSettings(
            weekStart: WeekStart.monday,
            paletteVariant: FlexSchemeVariant.vibrant,
          ).toJson(),
        ),
      );
      final guestTarget = AccountScope.scopedFiles(
        'settings.json',
        account: 'guest',
      ).first;
      if (guestTarget.existsSync()) guestTarget.deleteSync();
      // Remove legacy file so emptyScopeLegacyFiles is picked.
      if (legacy.existsSync()) legacy.deleteSync();
      final guestLoaded = await const AppSettingsStore().readForAccount('guest');
      expect(guestLoaded.weekStart, WeekStart.monday);
      expect(guestLoaded.paletteVariant, FlexSchemeVariant.vibrant);
      expect(guestTarget.existsSync(), isTrue);
    });
  });

  group('AppSettingsController concurrency and recovery', () {
    test('stale guest load completing after reload(account) cannot overwrite settings', () async {
      final guestRead = Completer<AppSettings>();
      final accountRead = Completer<AppSettings>();
      final store = _DelayedSequenceStore([guestRead, accountRead]);
      final controller = AppSettingsController(
        store: store,
        initialAccount: 'guest',
      );
      final guestFuture = controller.load(account: 'guest');
      // Yield so guest load actually enters _store.read() before reload supersedes it.
      await Future<void>.delayed(Duration.zero);
      final acctFuture = controller.reload(account: '20260001');
      await Future<void>.delayed(Duration.zero);

      accountRead.complete(
        const AppSettings(
          dynamicColor: true,
          themePreference: ThemePreference.dark,
          themeColorValue: 3,
          paletteVariant: FlexSchemeVariant.vibrant,
        ),
      );
      await acctFuture;

      // Now the stale guest load finishes late.
      guestRead.complete(
        const AppSettings(dynamicColor: false, themeColorValue: 0),
      );
      await guestFuture;

      expect(controller.account, '20260001');
      expect(controller.dynamicColor, isTrue);
      expect(controller.themePreference, ThemePreference.dark);
      expect(controller.themeColorValue, 3);
      expect(controller.paletteVariant, FlexSchemeVariant.vibrant);
    });

    test('ensureNotifySource during in-flight reload does not wipe disk settings', () async {
      const account = '20260002';
      await const AppSettingsStore().saveForAccount(
        const AppSettings(
          dynamicColor: true,
          themePreference: ThemePreference.dark,
          weekStart: WeekStart.monday,
          themeColorValue: 2,
        ),
        account,
      );
      final controller = AppSettingsController(initialAccount: 'guest');
      final reloadFuture = controller.reload(account: account);
      // Trigger plugin notify source while reload is still in-flight.
      controller.ensureNotifySource('plugin:news');
      await reloadFuture;
      await controller.flush();

      expect(controller.dynamicColor, isTrue);
      expect(controller.themePreference, ThemePreference.dark);
      expect(controller.weekStart, WeekStart.monday);
      expect(controller.themeColorValue, 2);
      expect(controller.notifySources['plugin:news'], isFalse);

      final reread = await const AppSettingsStore().readForAccount(account);
      expect(reread.dynamicColor, isTrue);
      expect(reread.themePreference, ThemePreference.dark);
      expect(reread.weekStart, WeekStart.monday);
      expect(reread.themeColorValue, 2);
      expect(reread.notifySources['plugin:news'], isFalse);
    });

    test('user mutation during in-flight load is preserved', () async {
      const account = '20260003';
      await const AppSettingsStore().saveForAccount(
        const AppSettings(dynamicColor: false, themeColorValue: 1),
        account,
      );
      final controller = AppSettingsController(initialAccount: account);
      final loadFuture = controller.load(account: account);
      controller.setDynamicColor(true);
      await loadFuture;
      await controller.flush();

      expect(controller.dynamicColor, isTrue);
      final reread = await const AppSettingsStore().readForAccount(account);
      expect(reread.dynamicColor, isTrue);
    });

    test('failed save does not poison subsequent saves', () async {
      final store = _ThrowingOnceStore();
      final controller = AppSettingsController(store: store);
      controller.setDynamicColor(true);
      await controller.flush();
      expect(store.saved, isNull);

      controller.setThemePreference(ThemePreference.dark);
      await controller.flush();
      expect(store.saved, isNotNull);
      expect(store.saved!.dynamicColor, isTrue);
      expect(store.saved!.themePreference, ThemePreference.dark);
    });

    test('multi-account switching isolates saved settings per account', () async {
      final controller = AppSettingsController(initialAccount: '20260001');
      await controller.load(account: '20260001');
      controller.setDynamicColor(true);
      controller.setThemeColorValue(3);
      controller.setAutoStart(false);

      // Switch immediately without manually awaiting flush first.
      await controller.reload(account: '20260002');
      controller.setDynamicColor(false);
      controller.setThemeColorValue(5);
      await controller.flush();

      final acctA = await const AppSettingsStore().readForAccount('20260001');
      final acctB = await const AppSettingsStore().readForAccount('20260002');
      expect(acctA.dynamicColor, isTrue);
      expect(acctA.themeColorValue, 3);
      expect(acctB.dynamicColor, isFalse);
      expect(acctB.themeColorValue, 5);

      await controller.reload(account: '20260001');
      expect(controller.dynamicColor, isTrue);
      expect(controller.themeColorValue, 3);
    });
  });

  testWidgets(
    'Android dynamicColor survives cold restart with installed plugins (unpreloaded and preloaded)',
    (tester) async {
      final wallpaperColors = _sampleCorePalette(accent1Hue: 25);
      final expectedDynamicPrimary = applyMiuixNeutralSurfaces(
        CorePalettesExt.fromList(
          wallpaperColors,
        ).toColorScheme(brightness: Brightness.dark),
        Brightness.dark,
      ).primary;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dynamicChannel, (call) async {
            if (call.method == 'getCorePalette') return wallpaperColors;
            return null;
          });

      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844)
        ..padding = const FakeViewPadding(top: 44, bottom: 28);
      addTearDown(tester.view.reset);

      const studentId = '20260088';
      final pluginService = _FakePluginService(
        manifests: <PluginManifest>[_demoManifest()],
        installed: const <String, String>{'demo': '1.0.0'},
      );
      final session = _session(studentId);

      // Session 1: user enables dynamic wallpaper color, dark mode, Monday start.
      AccountScope.clear();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            homePluginServiceProvider.overrideWithValue(pluginService),
            sessionStoreProvider.overrideWithValue(_TestSessionStore(session)),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await _pumpUntilCardReady(tester);
      await _waitIo(tester);

      final container1 = ProviderScope.containerOf(
        tester.element(find.byType(NeuBetterApp)),
      );
      final controller1 = container1.read(appSettingsProvider.notifier);
      controller1.setAutoUpdate(false);
      controller1.setThemePreference(ThemePreference.dark);
      controller1.setWeekStart(WeekStart.monday);

      await tester.tap(find.text('设置'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.tap(find.text('动态取色'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await _flushController(tester, controller1);
      await _waitIo(tester);

      expect(controller1.dynamicColor, isTrue);
      expect(controller1.notifySources['plugin:demo'], isFalse);

      // Session 2: cold restart WITHOUT preloading controller (worst-case race).
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      AccountScope.clear();
      DynamicPalette.resetForTest();
      AppColors.resetMobileSchemes();

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            homePluginServiceProvider.overrideWithValue(pluginService),
            sessionStoreProvider.overrideWithValue(_TestSessionStore(session)),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await _pumpUntilCardReady(tester);
      await _waitIo(tester);

      final container2 = ProviderScope.containerOf(
        tester.element(find.byType(NeuBetterApp)),
      );
      final controller2 = container2.read(appSettingsProvider.notifier);
      await _flushController(tester, controller2);
      expect(controller2.dynamicColor, isTrue);
      expect(controller2.themePreference, ThemePreference.dark);
      expect(controller2.weekStart, WeekStart.monday);
      expect(controller2.autoUpdate, isFalse);
      expect(controller2.notifySources['plugin:demo'], isFalse);

      final persisted2 = await tester.runAsync(
        () => const AppSettingsStore().readForAccount(studentId),
      );
      expect(persisted2!.dynamicColor, isTrue);
      expect(persisted2.themePreference, ThemePreference.dark);
      expect(persisted2.weekStart, WeekStart.monday);
      expect(persisted2.notifySources['plugin:demo'], isFalse);

      // Session 3: cold restart WITH preloaded controller (matching main.dart).
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      DynamicPalette.resetForTest();
      AppColors.resetMobileSchemes();
      await tester.runAsync(() => DynamicPalette.init());
      AccountScope.setAccount(studentId);
      final preloaded = await tester.runAsync(
        () => const AppSettingsStore().readForAccount(studentId),
      );
      final controller3 = AppSettingsController(
        initial: preloaded!,
        initialAccount: studentId,
        initialLoaded: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appSettingsProvider.overrideWith((_) => controller3),
            homePluginServiceProvider.overrideWithValue(pluginService),
            sessionStoreProvider.overrideWithValue(_TestSessionStore(session)),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await _pumpUntilCardReady(tester);
      await _waitIo(tester);

      expect(controller3.dynamicColor, isTrue);
      expect(
        Theme.of(tester.element(find.byType(HomePage))).colorScheme.primary,
        expectedDynamicPrimary,
      );
      await tester.tap(find.text('设置'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.byType(ThemePaletteSection), findsOneWidget);
      expect(find.text('已启用 · 提取壁纸强调色（保持 MIUIX 纯净背景）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Windows persisted settings survive full restart with installed plugins',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);

      const studentId = '20260099';
      const expected = AppSettings(
        themePreference: ThemePreference.dark,
        paletteVariant: FlexSchemeVariant.vibrant,
        themeColorValue: 3,
        fontPreference: AppFontPreference.system,
        fontSizePreference: FontSizePreference.large,
        weekStart: WeekStart.monday,
        timetableWeekView: false,
        autoStart: true,
        startMinimizedToTray: true,
        showTrayIcon: false,
        minimizeOnClose: false,
        autoUpdate: false,
        notifySources: <String, bool>{'dorm': false, 'mail': false},
      );
      await tester.runAsync(
        () => const AppSettingsStore().saveForAccount(expected, studentId),
      );

      final pluginService = _FakePluginService(
        manifests: <PluginManifest>[_demoManifest()],
        installed: const <String, String>{'demo': '1.0.0'},
      );
      final session = _session(studentId);

      // Restart WITHOUT preloading controller to exercise startup race path.
      AccountScope.clear();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            homePluginServiceProvider.overrideWithValue(pluginService),
            sessionStoreProvider.overrideWithValue(_TestSessionStore(session)),
            credentialStoreProvider.overrideWithValue(_TestCredentialStore()),
          ],
          child: const NeuBetterApp(),
        ),
      );
      await _pumpUntilCardReady(tester);
      await _waitIo(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(NeuBetterApp)),
      );
      final controller = container.read(appSettingsProvider.notifier);
      await _flushController(tester, controller);

      expect(controller.themePreference, ThemePreference.dark);
      expect(controller.paletteVariant, FlexSchemeVariant.vibrant);
      expect(controller.themeColorValue, 3);
      expect(controller.fontPreference, AppFontPreference.system);
      expect(controller.fontSizePreference, FontSizePreference.large);
      expect(controller.weekStart, WeekStart.monday);
      expect(controller.timetableWeekView, isFalse);
      expect(controller.autoStart, isTrue);
      expect(controller.startMinimizedToTray, isTrue);
      expect(controller.showTrayIcon, isFalse);
      expect(controller.minimizeOnClose, isFalse);
      expect(controller.autoUpdate, isFalse);
      expect(controller.notifySources['dorm'], isFalse);
      expect(controller.notifySources['mail'], isFalse);
      expect(controller.notifySources['plugin:demo'], isFalse);

      final reread = await tester.runAsync(
        () => const AppSettingsStore().readForAccount(studentId),
      );
      expect(reread!.themePreference, ThemePreference.dark);
      expect(reread.paletteVariant, FlexSchemeVariant.vibrant);
      expect(reread.themeColorValue, 3);
      expect(reread.fontPreference, AppFontPreference.system);
      expect(reread.fontSizePreference, FontSizePreference.large);
      expect(reread.weekStart, WeekStart.monday);
      expect(reread.timetableWeekView, isFalse);
      expect(reread.autoStart, isTrue);
      expect(reread.startMinimizedToTray, isTrue);
      expect(reread.showTrayIcon, isFalse);
      expect(reread.minimizeOnClose, isFalse);
      expect(reread.autoUpdate, isFalse);
      expect(reread.notifySources['dorm'], isFalse);
      expect(reread.notifySources['mail'], isFalse);
      expect(reread.notifySources['plugin:demo'], isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
