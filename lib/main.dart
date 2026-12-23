import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/theme/theme_palette.dart';
import 'core/auth/auth_session.dart';
import 'core/auth/session_store.dart';
import 'features/auth/auth_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Future<AuthSession?>? startupSession;
  // 安卓端固定竖屏、启用全局 Edge-to-Edge，并并行预热动态取色与本地会话读取。
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    final sessionFuture = readStartupSession(const SecureSessionStore());
    await Future.wait([DynamicPalette.init(), sessionFuture]);
    startupSession = sessionFuture;
  }
  runApp(
    ProviderScope(
      overrides: [
        if (startupSession != null)
          initialSessionReadProvider.overrideWithValue(startupSession),
      ],
      child: const NeuBetterApp(),
    ),
  );
}
