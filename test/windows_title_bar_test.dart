import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/app/app.dart';
import 'package:neu_better_pro/app/widgets/windows_title_bar.dart';
import 'package:neu_better_pro/core/auth/auth_session.dart';
import 'package:neu_better_pro/core/auth/credential_store.dart';
import 'package:neu_better_pro/core/auth/saved_credentials.dart';
import 'package:neu_better_pro/core/platform/windows_window.dart';
import 'package:neu_better_pro/core/settings/app_settings.dart';
import 'package:neu_better_pro/features/auth/auth_controller.dart';
import 'package:neu_better_pro/features/auth/login_page.dart';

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
      studentId: 'titlebar-test',
      displayName: '标题栏测试',
      cookies: const {},
      createdAt: DateTime.utc(2026, 12, 27),
      source: 'cas',
    ),
  );
}

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthUnauthenticated();
}

class _EmptyCredentialStore implements CredentialStore {
  @override
  Future<SavedCredentials?> read() async => null;

  @override
  Future<void> save(SavedCredentials credentials) async {}

  @override
  Future<void> clear() async {}
}

void main() {
  const channel = MethodChannel('neu_better/window');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    WindowsWindow.isMaximized.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'isMaximized') return false;
          return null;
        });
  });

  tearDown(() {
    WindowsWindow.isMaximized.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'Windows HomePage renders integrated title bar and dispatches window controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 780);
      addTearDown(tester.view.reset);

      final controller = AppSettingsController(
        store: _MemorySettingsStore(),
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

      expect(find.byType(WindowsTitleBar), findsOneWidget);
      expect(find.byTooltip('最小化'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      expect(find.byTooltip('关闭窗口'), findsOneWidget);
      expect(calls.any((c) => c.method == 'setDarkMode'), isTrue);

      calls.clear();
      await tester.tap(find.byTooltip('最小化'));
      await tester.pump();
      await tester.tap(find.byTooltip('最大化'));
      await tester.pump();
      await tester.tap(find.byTooltip('关闭窗口'));
      await tester.pump();

      expect(
        calls.map((c) => c.method).toList(),
        containsAllInOrder(['minimize', 'toggleMaximize', 'close']),
      );

      calls.clear();
      await tester.tap(
        find.descendant(
          of: find.byType(WindowsTitleBar),
          matching: find.byType(WindowDragArea),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(
        find.descendant(
          of: find.byType(WindowsTitleBar),
          matching: find.byType(WindowDragArea),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(calls.any((c) => c.method == 'toggleMaximize'), isTrue);

      WindowsWindow.isMaximized.value = true;
      await tester.pump();
      expect(find.byTooltip('还原窗口'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows LoginPage overlays integrated title bar without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 780);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_SignedOut.new),
            credentialStoreProvider.overrideWithValue(_EmptyCredentialStore()),
          ],
          child: const MaterialApp(home: LoginPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WindowsTitleBar), findsOneWidget);
      expect(find.byTooltip('最小化'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      expect(find.byTooltip('关闭窗口'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Android hides integrated Windows title bar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_SignedOut.new),
            credentialStoreProvider.overrideWithValue(_EmptyCredentialStore()),
          ],
          child: const MaterialApp(home: LoginPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WindowsTitleBar), findsNothing);
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('关闭窗口'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
