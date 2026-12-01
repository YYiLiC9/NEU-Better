import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'update_manifest.dart';

abstract final class UpdateInstaller {
  static const _channel = MethodChannel('neu_better/updater');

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
    return Directory(directory).listSync().whereType<File>().any(
      (file) => RegExp(
        r'[\\/]unins\d{3}\.exe$',
        caseSensitive: false,
      ).hasMatch(file.path),
    );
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

  static Future<void> applyWindows(
    File package,
    UpdateAsset asset,
    UpdateTarget target,
  ) async {
    final exe = File(Platform.resolvedExecutable);
    final dir = await package.parent.createTemp('apply_');
    final sep = Platform.pathSeparator;
    final script = File('${dir.path}${sep}apply_windows_update.ps1');
    final task = File('${dir.path}${sep}task.json');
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
      mode: ProcessStartMode.detached,
    );
    final prepared = File('${dir.path}${sep}prepared');
    final failed = File('${dir.path}${sep}prepare-failed');
    final timer = Stopwatch()..start();
    while (!await prepared.exists()) {
      if (await failed.exists()) throw StateError(await failed.readAsString());
      if (timer.elapsed > const Duration(minutes: 3)) {
        process.kill();
        throw StateError('Windows 更新准备超时，请重试');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await File('${dir.path}${sep}accepted').create();
    exit(0);
  }

  static Future<String?> takeWindowsResult() async {
    final file = File(
      '${Directory.systemTemp.path}\\neu_better_updates\\result.json',
    );
    if (!await file.exists()) return null;
    final result =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    await file.delete();
    return result['message'] as String?;
  }
}
