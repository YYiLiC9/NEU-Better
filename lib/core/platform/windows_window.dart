import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 封装 NEU Better 在 Windows 桌面端需要的原生窗口能力。
///
/// 目前提供以下能力：
/// * [setTaskbarTitle]：设置窗口标题（仅任务栏标题，不携带用电信息）。
/// * [setTrayTooltip]：设置托盘图标的悬浮提示（可带简短用电信息）。
/// * [setCloseBehavior]：设置点击关闭按钮时的行为（隐藏到托盘或退出）。
/// * [setTrayIconVisible]：显示或隐藏系统托盘图标。
/// * [setMinimumSize]：限制窗口可被拖拽的最小尺寸（逻辑像素）。
///
/// 非 Windows 平台调用为空操作；原生通道不可用时只记录日志，不向调用方
/// 抛出异常，避免影响业务功能。
abstract final class WindowsWindow {
  static const MethodChannel _channel = MethodChannel('neu_better/window');

  /// 当前窗口是否处于最大化状态（仅 Windows 更新）。
  static final ValueNotifier<bool> isMaximized = ValueNotifier<bool>(false);
  static bool _initialized = false;

  static bool get _canInvoke =>
      Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');

  /// 安装原生最大化状态回调并同步初始窗口状态。
  static Future<void> ensureInitialized() async {
    if (!_canInvoke || _initialized) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onMaximizedChanged') {
        isMaximized.value = call.arguments == true;
      }
    });
    try {
      final zoomed = await _channel.invokeMethod<bool>('isMaximized');
      if (zoomed != null) {
        isMaximized.value = zoomed;
      }
    } catch (error) {
      debugPrint('WindowsWindow.isMaximized failed: $error');
    }
  }

  /// 开始原生拖拽窗口（由标题栏拖拽区触发）。
  static Future<void> startDrag() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (error) {
      debugPrint('WindowsWindow.startDrag failed: $error');
    }
  }

  /// 最小化窗口。
  static Future<void> minimize() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (error) {
      debugPrint('WindowsWindow.minimize failed: $error');
    }
  }

  /// 切换窗口最大化 / 还原状态。
  static Future<void> toggleMaximize() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('toggleMaximize');
    } catch (error) {
      debugPrint('WindowsWindow.toggleMaximize failed: $error');
    }
  }

  /// 请求关闭窗口（复用原生 WM_CLOSE 逻辑：可隐藏到托盘或直接退出）。
  static Future<void> close() async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('close');
    } catch (error) {
      debugPrint('WindowsWindow.close failed: $error');
    }
  }

  /// 为应用内更新立即退出进程并清理托盘图标（不受“最小化到托盘”设置影响）。
  static Future<void> quitForUpdate() async {
    if (!_canInvoke) {
      return;
    }
    await _channel.invokeMethod<void>('quitForUpdate');
  }

  /// 同步 DWM 窗口框架深色属性（影响系统圆角阴影与边框风格）。
  static Future<void> setDarkMode(bool isDark) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setDarkMode', isDark);
    } catch (error) {
      debugPrint('WindowsWindow.setDarkMode failed: $error');
    }
  }

  /// 设置窗口标题（仅影响窗口标题，不再联动托盘提示）。
  static Future<void> setTaskbarTitle(String title) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setTitle', title);
    } catch (error) {
      debugPrint('WindowsWindow.setTaskbarTitle failed: $error');
    }
  }

  /// 设置托盘图标的悬浮提示（建议简短，如「寝室用电 49 度」）。
  ///
  /// 与窗口标题解耦：任务栏标题悬浮不再携带用电信息，用电提示只出现在
  /// 托盘图标上。
  static Future<void> setTrayTooltip(String tooltip) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setTrayTooltip', tooltip);
    } catch (error) {
      debugPrint('WindowsWindow.setTrayTooltip failed: $error');
    }
  }

  /// 设置关闭按钮行为。
  ///
  /// [minimizeToTaskbar] 为 true 时点击关闭按钮只隐藏窗口到系统托盘，不退出
  /// 应用；为 false 时恢复默认的关闭退出行为。
  static Future<void> setCloseBehavior({
    required bool minimizeToTaskbar,
  }) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setCloseBehavior', minimizeToTaskbar);
    } catch (error) {
      debugPrint('WindowsWindow.setCloseBehavior failed: $error');
    }
  }

  /// 显示或隐藏系统托盘图标。
  static Future<void> setTrayIconVisible(bool visible) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setTrayIconVisible', visible);
    } catch (error) {
      debugPrint('WindowsWindow.setTrayIconVisible failed: $error');
    }
  }

  /// 显示或隐藏主窗口（隐藏即最小化到系统托盘）。
  static Future<void> setWindowVisible(bool visible) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setWindowVisible', visible);
    } catch (error) {
      debugPrint('WindowsWindow.setWindowVisible failed: $error');
    }
  }

  /// 设置窗口可被拖拽的最小尺寸（逻辑像素）。
  ///
  /// [width]、[height] 以逻辑像素为单位，原生端会按窗口当前 DPI 缩放为物理
  /// 像素再作为 [WM_GETMINMAXINFO] 的最小跟踪尺寸；某一方向传 0 表示该方向
  /// 不限制。用于保证首页固定像素网格至少 4 列、左栏正常显示。
  static Future<void> setMinimumSize(int width, int height) async {
    if (!Platform.isWindows) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setMinimumSize', <String, int>{
        'width': width,
        'height': height,
      });
    } catch (error) {
      debugPrint('WindowsWindow.setMinimumSize failed: $error');
    }
  }
}
