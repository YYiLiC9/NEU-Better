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
}
