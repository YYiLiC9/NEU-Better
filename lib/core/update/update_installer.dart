import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/windows_window.dart';
import 'update_service.dart';

abstract final class UpdateInstaller {
  static const _channel = MethodChannel('neu_better/updater');

  @visibleForTesting
  static Future<void> Function()? debugQuitForUpdate;

  @visibleForTesting
  static String? debugExecutablePath;

  static void onAndroidNotificationTap(Future<void> Function()? onTap) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler(
      onTap == null
          ? null
          : (call) async {
              if (call.method == 'updateNotificationTapped') await onTap();
            },
    );
  }

  static bool get isSetupInstalled =>
      isSetupInstalledIn(File(Platform.resolvedExecutable).parent.path);

  static bool isSetupInstalledIn(String directory) {
    if (!Platform.isWindows) return false;
    try {
      final dirPath = directory.endsWith('/') || directory.endsWith('\\')
          ? directory
          : '$directory/';
      if (File('$dirPath.neu-setup-install').existsSync()) {
        return true;
      }
      for (final file in Directory(directory).listSync().whereType<File>()) {
        final name = file.path.split(Platform.pathSeparator).last.toLowerCase();
        final match = RegExp(r'^unins(\d{3})\.exe$').firstMatch(name);
        if (match != null &&
            File('${dirPath}unins${match.group(1)}.dat').existsSync()) {
          return true;
        }
      }
      return false;
    } on FileSystemException {
      return false;
    }
  }

  static Future<void> startAndroid(
    UpdateManifest manifest,
    UpdateAsset asset,
    List<String> sources, {
    required bool automatic,
  }) => _channel.invokeMethod<void>('startUpdateDownload', {
    'version': manifest.version,
    'build': manifest.androidBuild,
    'size': asset.size,
    'sha256': asset.sha256,
    'sources': sources,
    'automatic': automatic,
  });

  static Future<Map<Object?, Object?>> androidStatus() async =>
      await _channel.invokeMapMethod<Object?, Object?>(
        'updateDownloadStatus',
      ) ??
      {};

  static Future<String> installAndroid({bool automatic = false}) async =>
      await _channel.invokeMethod<String>('installUpdate', {
        'automatic': automatic,
      }) ??
      '无法打开系统安装器';

  static Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  static Future<void> openInstallPermission() =>
      _channel.invokeMethod<void>('openInstallPermission');

  static Future<void> setAndroidAutoInstall({required bool automatic}) =>
      _channel.invokeMethod<void>('setAutomaticInstall', {
        'automatic': automatic,
      });

  static Future<void> applyWindows(
    File package,
    UpdateAsset asset,
    UpdateTarget target,
  ) async {
    if (!asset.hasValidSha256 || !await asset.verifies(package)) {
      throw StateError('更新安装包校验失败，请重新下载');
    }
    if (target == UpdateTarget.android) {
      throw ArgumentError.value(target, 'target', 'Windows 更新目标不能是 Android');
    }
    final exe = File(debugExecutablePath ?? Platform.resolvedExecutable);
    final dir = await package.parent.createTemp('apply_');
    final sep = Platform.pathSeparator;
    final script = File('${dir.path}${sep}apply_windows_update.ps1');
    final task = File('${dir.path}${sep}task.json');
    final token = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await script.writeAsString(
      await rootBundle.loadString('tools/apply_windows_update.ps1'),
      flush: true,
    );
    await task.writeAsString(
      jsonEncode({
        'pid': pid,
        'exe': exe.path,
        'asset': package.path,
        'size': asset.size,
        'sha256': asset.sha256,
        'setup': target == UpdateTarget.windowsSetup,
        'handshake': true,
        'token': token,
      }),
      flush: true,
    );
    final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final process = await Process.start(
      '$windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
      ],
      mode: ProcessStartMode.normal,
    );
    var processExited = false;
    // Windows 子进程不随父进程退出；normal 模式才能读取 exitCode（detached 会同步抛异常）。
    unawaited(
      process.exitCode.then(
        (_) => processExited = true,
        onError: (Object _) => processExited = true,
      ),
    );
    final prepared = File('${dir.path}${sep}prepared');
    final failed = File('${dir.path}${sep}prepare-failed');
    final timer = Stopwatch()..start();
    while (true) {
      if (await failed.exists()) {
        final message = await failed.readAsString();
        unawaited(_tryDeleteDir(dir));
        throw StateError('Windows 更新准备失败：$message');
      }
      if (await prepared.exists() &&
          (await prepared.readAsString()).trim() == token) {
        break;
      }
      if (processExited) {
        unawaited(_tryDeleteDir(dir));
        throw StateError('Windows 更新辅助程序提前退出，更新已取消');
      }
      if (timer.elapsed > const Duration(minutes: 3)) {
        process.kill();
        unawaited(_tryDeleteDir(dir));
        throw StateError('Windows 更新准备超时，请重试');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await File('${dir.path}${sep}accepted').writeAsString(token, flush: true);
    final customQuit = debugQuitForUpdate;
    if (customQuit != null) {
      await customQuit();
      return;
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(WindowsWindow.quitForUpdate().catchError((Object _) {}));
    await Future<void>.delayed(const Duration(seconds: 2));
    exit(0);
  }

  static Future<void> _tryDeleteDir(Directory dir) async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  static Future<String?> takeWindowsResult() async {
    final root = Directory(UpdateService.windowsDownloadDirectory().path);
    final file = File('${root.path}${Platform.pathSeparator}result.json');
    // 顺带清理历史更新遗留的临时工作目录与过期安装包（只保留最近 7 天内的）。
    if (await root.exists()) {
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      await for (final entry in root.list()) {
        try {
          final stat = await entry.stat();
          if (stat.modified.isBefore(cutoff)) {
            if (entry is Directory && entry.path.contains('apply_')) {
              await entry.delete(recursive: true);
            } else if (entry is File &&
                (entry.path.endsWith('.exe') || entry.path.endsWith('.zip'))) {
              await entry.delete();
            }
          }
        } catch (_) {
          // 清理失败不影响主流程。
        }
      }
    }
    if (!await file.exists()) return null;
    String? code;
    String? message;
    try {
      final result =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      code = result['code'] as String?;
      message = result['message'] as String?;
    } catch (_) {
      // 损坏的回执直接丢弃，避免每次启动重复报错。
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
    if (code == 'success' || message == 'Windows update installed.') {
      return null;
    }
    if (code == 'cancelled' || message == 'Windows update was cancelled.') {
      return '上次 Windows 更新已取消，已恢复并重新打开原版本。';
    }
    final detail = (message == null || message.isEmpty) ? '未知原因' : message;
    final cleaned = detail.replaceFirst('Windows update failed: ', '').trim();
    return '上次 Windows 更新未能完成：\n$cleaned';
  }
}
