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
  String? _lastThemeSignature;
  String? _cachedThemeDataKey;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;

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
    _lastThemeSignature = _syncThemeTokens(controller);
    ref.listenManual(appSettingsProvider, (_, settings) {
      final sig = _syncThemeTokens(settings);
      if (_lastThemeSignature != null && _lastThemeSignature != sig) {
        _lastThemeSignature = sig;
        // 在下一帧 build 前同步标记子树为脏，使所有读取静态 AppColors 的
        // 组件（含 const 组件）在同一帧内直接刷新，不再卸载重挂载整个应用。
        _markSubtreeNeedsBuild();
      }
    });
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

  String _syncThemeTokens(AppSettingsController settings) {
    final isDark = settings.isDarkNow;
    AppColors.setDark(isDark);
    final mobileSchemes = resolveMobileSchemes(
      dynamicColor: settings.dynamicColor,
      variant: settings.paletteVariant,
      themeColorValue: settings.themeColorValue,
    );
    AppColors.setMobileSchemes(mobileSchemes.light, mobileSchemes.dark);
    return '$isDark-'
        '${mobileSchemes.light.primary.toARGB32()}-'
        '${mobileSchemes.dark.primary.toARGB32()}-'
        '${settings.dynamicColor}-'
        '${settings.paletteVariant.name}-'
        '${settings.themeColorValue}-'
        '${DynamicPalette.version}';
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
      final sig = _syncThemeTokens(ref.read(appSettingsProvider));
      _lastThemeSignature = sig;
      _markSubtreeNeedsBuild();
      setState(() {});
    }
  }

  void _markSubtreeNeedsBuild() {
    final root = _authGateKey.currentContext;
    if (root is! Element || !root.mounted) return;
    void visitor(Element element) {
      if (element is ComponentElement) {
        element.markNeedsBuild();
      }
      element.visitChildren(visitor);
    }

    root.visitChildren(visitor);
    if (root is ComponentElement) {
      root.markNeedsBuild();
    }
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
    final sig = _syncThemeTokens(settings);
    _lastThemeSignature = sig;
    final themeDataKey =
        '${settings.dynamicColor}-'
        '${settings.paletteVariant.index}-'
        '${settings.themeColorValue}-'
        '${DynamicPalette.version}';
    if (_cachedThemeDataKey != themeDataKey ||
        _cachedLightTheme == null ||
        _cachedDarkTheme == null) {
      _cachedThemeDataKey = themeDataKey;
      _cachedLightTheme = AppTheme.forBrightness(
        Brightness.light,
        mobileColorScheme: AppColors.m3LightScheme,
      );
      _cachedDarkTheme = AppTheme.forBrightness(
        Brightness.dark,
        mobileColorScheme: AppColors.m3DarkScheme,
      );
    }

    return MaterialApp(
      navigatorKey: _rootNavigatorKey,
      title: 'NEU Better',
      debugShowCheckedModeBanner: false,
      theme: _cachedLightTheme,
      darkTheme: _cachedDarkTheme,
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      // 关闭全局 300ms ThemeData.lerp 动画：避免切换主题/动态取色时
      // 对全部已挂载标签页连续插值重建十几到几十帧；局部控件仍保留丝滑过渡。
      themeAnimationDuration: Duration.zero,
      builder: (context, child) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
          child: child!,
        );
      },
      // 保留固定 Key：明暗切换与调色板切换均通过 _markSubtreeNeedsBuild
      // 在单帧内原地刷新，不再销毁/重建 HomePage 及全部缓存与轮询器。
      home: KeyedSubtree(key: _authGateKey, child: const AuthGate()),
    );
  }
}
