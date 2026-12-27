import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform/app_launch.dart';
import '../core/platform/windows_window.dart';
import '../core/settings/app_font.dart';
import '../core/settings/app_settings.dart';
import '../core/update/update_flow.dart';
import '../core/update/update_installer.dart';
import '../core/update/update_manager.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/auth_gate.dart';
import 'theme/app_theme.dart';
import 'theme/theme_palette.dart';
import 'theme/windows_font_library.dart';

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
  Future<bool>? _previousWindowsUpdate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates.addListener(_onUpdateChanged);
    UpdateInstaller.onAndroidNotificationTap(_resumeUpdate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_resumeUpdate());
      if (Platform.isWindows) {
        _previousWindowsUpdate = _showPreviousUpdateResult();
      }
    });
    final controller = ref.read(appSettingsProvider.notifier);
    controller.updatePlatformBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
    _lastThemeSignature = _syncThemeTokens(
      controller,
      isDesktop: defaultTargetPlatform == TargetPlatform.windows,
    );
    ref.listenManual(appSettingsProvider, (_, settings) {
      final isDesktop = defaultTargetPlatform == TargetPlatform.windows;
      final sig = _syncThemeTokens(settings, isDesktop: isDesktop);
      if (_lastThemeSignature != null && _lastThemeSignature != sig) {
        _lastThemeSignature = sig;
        // 在下一帧 build 前同步标记子树为脏，使所有读取静态 AppColors 的
        // 组件（含 const 组件）在同一帧内直接刷新，不再卸载重挂载整个应用。
        _markSubtreeNeedsBuild();
      }
      _applyWindowSettings(settings);
    });
    _applyWindowSettings(ref.read(appSettingsProvider));
    // 桌面端限制窗口最小尺寸（逻辑像素），保证首页固定像素网格至少 4 列、
    // 左栏 3 项正常；原生端按当前 DPI 缩放为物理像素。
    if (Platform.isWindows) {
      unawaited(WindowsWindow.ensureInitialized());
      unawaited(WindowsWindow.setMinimumSize(780, 520));
    }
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
    if (await _previousWindowsUpdate == true || !mounted) return;
    final ctx = _rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await checkForUpdates(ctx);
  }

  /// 更新包就绪且需要自动安装/提示安装时统一处理。
  void _onUpdateChanged() {
    unawaited(_handleReadyUpdate());
  }

  Future<void> _handleReadyUpdate() async {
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
      if (Platform.isAndroid && _updates.automaticReady) {
        _updates.promptedReady = true;
        await installUpdate(ctx, automatic: true);
      } else if (Platform.isWindows &&
          _updates.background &&
          !_updates.promptedReady) {
        await showUpdateReadyDialog(ctx);
      }
    } finally {
      _handlingReady = false;
    }
  }

  Future<void> _resumeUpdate() async {
    try {
      await _updates.refreshAndroid();
      await _handleReadyUpdate();
    } catch (error) {
      debugPrint('[update] resume failed: $error');
    }
  }

  Future<bool> _showPreviousUpdateResult() async {
    try {
      final status = await UpdateInstaller.takeWindowsResult();
      final ctx = _rootNavigatorKey.currentContext;
      if (status != null && ctx != null && ctx.mounted) {
        showWindowsUpdateResult(ctx, status);
      }
      return status != null;
    } catch (error) {
      debugPrint('[update] previous update status: $error');
      return false;
    }
  }

  bool _startupHideApplied = false;

  void _applyWindowSettings(AppSettingsController settings) {
    // 开机自启且开启“启动时最小化到托盘”时，首帧后隐藏主窗口到托盘一次。
    if (!_startupHideApplied &&
        Platform.isWindows &&
        launchedFromWindowsStartup &&
        settings.startMinimizedToTray &&
        settings.showTrayIcon) {
      _startupHideApplied = true;
      unawaited(WindowsWindow.setWindowVisible(false));
    }
    unawaited(WindowsWindow.setTrayIconVisible(settings.showTrayIcon));
    unawaited(
      WindowsWindow.setCloseBehavior(
        minimizeToTaskbar: settings.minimizeOnClose && settings.showTrayIcon,
      ),
    );
    unawaited(WindowsWindow.setDarkMode(settings.isDarkNow));
  }

  @override
  void didChangePlatformBrightness() {
    ref
        .read(appSettingsProvider.notifier)
        .updatePlatformBrightness(
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
  }

  String _syncThemeTokens(
    AppSettingsController settings, {
    required bool isDesktop,
  }) {
    final isDark = settings.isDarkNow;
    AppColors.setDark(isDark);
    AppColors.setDesktop(isDesktop);
    final effectiveDynamic = !isDesktop && settings.dynamicColor;
    final schemes = resolveMobileSchemes(
      dynamicColor: effectiveDynamic,
      variant: settings.paletteVariant,
      themeColorValue: settings.themeColorValue,
    );
    AppColors.setMobileSchemes(schemes.light, schemes.dark);
    final common =
        '${isDesktop ? "desktop" : "mobile"}-$isDark-'
        '${schemes.light.primary.toARGB32()}-'
        '${schemes.dark.primary.toARGB32()}-'
        '${settings.paletteVariant.name}-'
        '${settings.themeColorValue}';
    if (isDesktop) {
      return '$common-${settings.fontPreference.index}-'
          '${settings.importedFont?.id ?? ''}-'
          '${settings.fontSizePreference.index}';
    }
    return '$common-$effectiveDynamic-${DynamicPalette.version}';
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
      _lastThemeSignature = _syncThemeTokens(
        ref.read(appSettingsProvider),
        isDesktop: defaultTargetPlatform == TargetPlatform.windows,
      );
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
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(ref.read(appSettingsProvider.notifier).flush());
      return;
    }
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
    final isDesktop = defaultTargetPlatform == TargetPlatform.windows;
    final importedFont = settings.importedFont;
    String? windowsFontFamily;
    if (isDesktop) {
      windowsFontFamily = switch (settings.fontPreference) {
        AppFontPreference.system => AppTheme.windowsSystemFontFamily,
        AppFontPreference.imported when importedFont != null =>
          ref.watch(importedFontFamilyProvider(importedFont.id)).value,
        _ => null,
      };
    }
    _lastThemeSignature = _syncThemeTokens(settings, isDesktop: isDesktop);
    final themeDataKey = isDesktop
        ? 'desktop-${windowsFontFamily ?? ''}-'
              '${settings.paletteVariant.index}-'
              '${settings.themeColorValue}'
        : 'mobile-${settings.dynamicColor}-'
              '${settings.paletteVariant.index}-'
              '${settings.themeColorValue}-'
              '${DynamicPalette.version}';
    if (_cachedThemeDataKey != themeDataKey ||
        _cachedLightTheme == null ||
        _cachedDarkTheme == null) {
      _cachedThemeDataKey = themeDataKey;
      _cachedLightTheme = AppTheme.forBrightness(
        Brightness.light,
        windowsFontFamily: windowsFontFamily,
        mobileColorScheme: AppColors.m3LightScheme,
      );
      _cachedDarkTheme = AppTheme.forBrightness(
        Brightness.dark,
        windowsFontFamily: windowsFontFamily,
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
        final content = child!;
        final isWindows = Theme.of(context).platform == TargetPlatform.windows;
        final scale = settings.fontSizePreference.scale;
        if (!isWindows) {
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.edgeToEdgeOverlayStyle(isDark: isDark),
            child: content,
          );
        }
        if (scale == 1) {
          return content;
        }
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: _AppTextScaler(media.textScaler, scale),
          ),
          child: content,
        );
      },
      // 保留固定 Key：明暗切换与调色板切换均通过 _markSubtreeNeedsBuild
      // 在单帧内原地刷新，不再销毁/重建 HomePage 及全部缓存与轮询器。
      home: KeyedSubtree(key: _authGateKey, child: const AuthGate()),
    );
  }
}

final class _AppTextScaler extends TextScaler {
  const _AppTextScaler(this.systemScaler, this.multiplier);

  final TextScaler systemScaler;
  final double multiplier;

  @override
  double scale(double fontSize) => systemScaler.scale(fontSize) * multiplier;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _AppTextScaler &&
      systemScaler == other.systemScaler &&
      multiplier == other.multiplier;

  @override
  int get hashCode => Object.hash(systemScaler, multiplier);
}
