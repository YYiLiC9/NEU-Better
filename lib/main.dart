import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_notifier/local_notifier.dart';

import 'app/app.dart';
import 'app/theme/app_theme.dart';
import 'app/theme/theme_palette.dart';
import 'core/auth/auth_session.dart';
import 'core/auth/session_store.dart';
import 'core/platform/app_launch.dart';
import 'core/settings/app_settings.dart';
import 'core/storage/account_scope.dart';
import 'features/auth/auth_controller.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  launchedFromWindowsStartup = args.contains('--startup');
  AuthSession? resolvedSession;
  // 安卓端固定竖屏、启用全局 Edge-to-Edge，并并行预热存储目录、动态取色与本地会话读取。
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    final sessionFuture = readStartupSession(const SecureSessionStore());
    await Future.wait([
      AccountScope.initPlatformStorage(),
      DynamicPalette.init(),
      sessionFuture,
    ]);
    resolvedSession = await sessionFuture;
  } else if (Platform.isWindows) {
    final sessionFuture = readStartupSession(const SecureSessionStore());
    final task = developer.TimelineTask()..start('Load Windows font');
    try {
      await AppTheme.loadWindowsFont();
    } catch (error) {
      debugPrint('[font] Noto Sans SC could not be loaded: $error');
    } finally {
      task.finish();
    }
    resolvedSession = await sessionFuture;
  }
  if (resolvedSession != null && resolvedSession.studentId.trim().isNotEmpty) {
    AccountScope.setAccount(resolvedSession.studentId);
  } else {
    AccountScope.clear();
  }
  final startupAccount = AccountScope.id;
  final initialSettings = await const AppSettingsStore().readForAccount(
    startupAccount,
  );
  final settingsController = AppSettingsController(
    initial: initialSettings,
    initialAccount: startupAccount,
    initialLoaded: true,
  );
  settingsController.syncStartupSideEffects();
  final startupSession = Future<AuthSession?>.value(resolvedSession);
  runApp(
    ProviderScope(
      overrides: [
        initialSessionReadProvider.overrideWithValue(startupSession),
        appSettingsProvider.overrideWith((_) => settingsController),
      ],
      child: const NeuBetterApp(),
    ),
  );
  // 通知初始化放到首帧之后再跑：它要经过插件的 Win32 注册（本机还可能失败
  // 重试），放在 runApp 之前 await 会拖慢窗口首次显示。失败只打日志，不影响
  // 主流程；电费提醒本身还有应用内弹窗兜底。
  if (Platform.isWindows) {
    unawaited(_setupNotifications());
  }
}

Future<void> _setupNotifications() async {
  try {
    await localNotifier.setup(appName: 'neu_better_pro');
  } catch (error) {
    debugPrint('[notify] setup failed: $error');
  }
}
