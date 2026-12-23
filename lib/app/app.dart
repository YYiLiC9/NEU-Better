import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings/app_settings.dart';
import '../core/update/update_flow.dart';
import '../core/update/update_installer.dart';
import '../core/update/update_manager.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/auth_gate.dart';
import 'theme/app_motion.dart';
import 'theme/app_theme.dart';
import 'theme/theme_palette.dart';

/// 根导航 key：供启动时的自动更新检查在没有 BuildContext 的情况下弹窗。
final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();

class NeuBetterApp extends ConsumerStatefulWidget {
  const NeuBetterApp({super.key});

  @override
  ConsumerState<NeuBetterApp> createState() => _NeuBetterAppState();
}

class _NeuBetterAppState extends ConsumerState<NeuBetterApp>
    with WidgetsBindingObserver {
  final UpdateManager _updates = UpdateManager.instance;
  final GlobalKey _authGateKey = GlobalKey();
  String? _lastPaletteSignature;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates.addListener(_onUpdateChanged);
    UpdateInstaller.onAndroidNotificationTap(_resumeUpdate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_resumeUpdate());
    });
    final controller = ref.read(appSettingsProvider.notifier);
    controller.updatePlatformBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_refreshDynamicPalette());
    }
    ref.listenManual(authControllerProvider, (_, state) {
      if (_updateCheckQueued || state is AuthInitial || state is AuthBusy) {
        return;
      }
      _updateCheckQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ref.read(appSettingsProvider).autoUpdate) return;
        unawaited(_bootstrapUpdate());
      });
    }, fireImmediately: true);
  }

  bool _updateCheckQueued = false;
  bool _handlingReady = false;

  /// 启动时自动检查：若有更新，弹「发现新版本」；若安装包已下载完成，直接提示安装。
  Future<void> _bootstrapUpdate() async {
    if (!mounted) return;
    final ctx = _rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await checkForUpdates(ctx);
  }

  /// 后台下载完成且在应用前台时提示立即安装。
  void _onUpdateChanged() {
    unawaited(_handleReadyUpdate());
  }

  Future<void> _handleReadyUpdate({bool afterPermission = false}) async {
    if (!mounted ||
        !_updates.ready ||
        _updates.downloading ||
        _handlingReady ||
        _updates.foregroundDownload ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final ctx = _rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    _handlingReady = true;
    try {
      if (afterPermission || _updates.automaticReady) {
        _updates.promptedReady = true;
        await installUpdate(ctx, automatic: !afterPermission);
      }
    } finally {
      _handlingReady = false;
    }
  }

  Future<void> _resumeUpdate() async {
    try {
      final afterPermission = await _updates.shouldInstallAfterPermission();
      await _updates.refreshAndroid();
      await _handleReadyUpdate(afterPermission: afterPermission);
    } catch (error) {
      debugPrint('[update] resume failed: $error');
    }
  }

  @override
  void didChangePlatformBrightness() {
    ref
        .read(appSettingsProvider.notifier)
        .updatePlatformBrightness(
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
  }

  Future<void> _refreshDynamicPalette({bool force = false}) async {
    final prevVersion = DynamicPalette.version;
    final prevSupported = DynamicPalette.isSupported;
    if (force) {
      await DynamicPalette.refresh();
    } else {
      await DynamicPalette.init();
    }
    if (!mounted) return;
    if (DynamicPalette.version != prevVersion ||
        DynamicPalette.isSupported != prevSupported) {
      setState(() {});
    }
  }

  void _markSubtreeNeedsBuild() {
    final root = _authGateKey.currentContext;
    if (root is! Element || !root.mounted) return;
    void visitor(Element element) {
      element.markNeedsBuild();
      element.visitChildren(visitor);
    }

    root.visitChildren(visitor);
    root.markNeedsBuild();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_resumeUpdate());
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_refreshDynamicPalette(force: true));
    }
  }

  @override
  void dispose() {
    UpdateInstaller.onAndroidNotificationTap(null);
    _updates.removeListener(_onUpdateChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final isDark = settings.isDarkNow;
    AppColors.setDark(isDark);
    final mobileSchemes = resolveMobileSchemes(
      dynamicColor: settings.dynamicColor,
      variant: settings.paletteVariant,
      themeColorValue: settings.themeColorValue,
    );
    AppColors.setMobileSchemes(mobileSchemes.light, mobileSchemes.dark);
    final paletteSignature =
        '${mobileSchemes.light.primary.toARGB32()}-'
        '${mobileSchemes.dark.primary.toARGB32()}-'
        '${settings.dynamicColor}-'
        '${settings.paletteVariant.name}-'
        '${settings.themeColorValue}-'
        '${DynamicPalette.version}';
    if (_lastPaletteSignature != null &&
        _lastPaletteSignature != paletteSignature) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _markSubtreeNeedsBuild(),
      );
    }
    _lastPaletteSignature = paletteSignature;

    return MaterialApp(
      navigatorKey: _rootNavigatorKey,
      title: 'NEU Better',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.forBrightness(
        Brightness.light,
        mobileColorScheme: mobileSchemes.light,
      ),
      darkTheme: AppTheme.forBrightness(
        Brightness.dark,
        mobileColorScheme: mobileSchemes.dark,
      ),
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: AppMotion.medium2,
      themeAnimationCurve: AppMotion.emphasized,
      builder: (context, child) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
          child: child!,
        );
      },
      // 界面取色走 AppColors 静态令牌（不是 Theme.of），而大量子树以 const
      // 实例化——明暗切换时 Element 因 widget identical 被跳过，烘焙在
      // build 里的旧颜色不会刷新。用随明暗变化的 key 强制重挂载根子树，
      // 让所有静态取色重新求值。
      home: KeyedSubtree(
        key: ValueKey<String>('root-$isDark'),
        child: KeyedSubtree(key: _authGateKey, child: const AuthGate()),
      ),
    );
  }
}
