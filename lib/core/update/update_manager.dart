import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'update_installer.dart';
import 'update_service.dart';

class UpdateManager extends ChangeNotifier {
  UpdateManager._([UpdateService? service, UpdateTarget? targetOverride])
    : _service = service ?? UpdateService(),
      _targetOverride = targetOverride;

  static final instance = UpdateManager._();

  @visibleForTesting
  UpdateManager.test(UpdateService service, {UpdateTarget? targetOverride})
    : this._(service, targetOverride);

  /// 测试环境下覆盖 Android 平台判断；为 null 时使用 [Platform.isAndroid]。
  @visibleForTesting
  static bool? debugIsAndroid;

  /// 测试环境下覆盖 Android 下载源排序，避免单元测试访问真实网络。
  @visibleForTesting
  static Future<List<String>> Function(UpdateAsset asset)?
  debugAndroidSourcesOverride;

  final UpdateTarget? _targetOverride;
  final UpdateService _service;
  bool get _isAndroid => debugIsAndroid ?? Platform.isAndroid;

  UpdateManifest? info;
  String? readyVersion;
  bool downloading = false;
  bool background = false;
  bool automaticReady = false;
  bool promptedReady = false;
  int partialBytes = 0;
  int totalBytes = 0;
  String? error;
  String? errorCode;

  File? _windowsReady;
  Future<UpdateCheck>? _checkTask;
  Future<void>? _downloadTask;
  Future<void>? _statusTask;
  bool _installing = false;
  bool _foregroundRequest = false;

  bool get ready => readyVersion != null;
  bool get foregroundDownload => _downloadTask != null && _foregroundRequest;

  UpdateTarget get target =>
      _targetOverride ??
      (Platform.isAndroid
          ? UpdateTarget.android
          : UpdateInstaller.isSetupInstalled
          ? UpdateTarget.windowsSetup
          : UpdateTarget.windowsPortable);

  UpdateAsset? get asset {
    final manifest = info;
    return manifest == null ? null : UpdateService.assetFor(manifest, target);
  }

  File _windowsPackage(UpdateAsset asset) =>
      File('${UpdateService.windowsDownloadDirectory().path}\\${asset.name}');

  Future<UpdateCheck> check() =>
      _checkTask ??= _check().whenComplete(() => _checkTask = null);

  Future<UpdateCheck> _check() async {
    final result = await _service.check(target);
    if (result.status != UpdateCheckStatus.available || downloading) {
      return result;
    }
    info = result.manifest;
    if (Platform.isWindows) {
      final available = asset!;
      final file = _windowsPackage(available);
      _windowsReady = await available.verifies(file) ? file : null;
      readyVersion = _windowsReady == null ? null : info?.version;
      totalBytes = available.size;
      final partial = File('${file.path}.part');
      partialBytes = await partial.exists() ? await partial.length() : 0;
    }
    return result;
  }

  Future<void> ensureDownloaded({bool background = false, bool? automatic}) {
    if (_downloadTask != null) {
      // 正在后台下载时用户点了「立即更新」：升级为前台任务，避免完成后
      // 后台就绪弹窗与前台安装流程重复触发。
      if (!background) {
        _foregroundRequest = true;
        this.background = false;
      }
      return _downloadTask!;
    }
    this.background = background;
    _foregroundRequest = !background;
    promptedReady = false;
    final effectiveAuto = automatic ?? background;
    return _downloadTask = _startDownload(effectiveAuto).whenComplete(() {
      _downloadTask = null;
      _foregroundRequest = false;
    });
  }

  Future<void> _startDownload(bool automatic) async {
    final manifest = info;
    final package = asset;
    if (manifest == null || package == null) return;
    error = null;
    errorCode = null;
    downloading = true;
    totalBytes = package.size;
    readyVersion = null;
    _windowsReady = null;
    notifyListeners();
    try {
      if (_isAndroid) {
        final sources =
            await (debugAndroidSourcesOverride?.call(package) ??
                _service.orderedAndroidDownloadSources(package));
        debugPrint('[update] android download sources: $sources');
        await UpdateInstaller.startAndroid(
          manifest,
          package,
          sources,
          automatic: automatic,
        );
        while (true) {
          await refreshAndroid();
          if (!downloading) break;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (readyVersion == null) {
          error ??= '下载已暂停，请重试';
        }
      } else {
        final file = _windowsPackage(package);
        await _service.download(
          package,
          file,
          onProgress: (bytes, _) {
            partialBytes = bytes;
            notifyListeners();
          },
        );
        _windowsReady = file;
        readyVersion = manifest.version;
      }
    } catch (failure) {
      error = failure is PlatformException
          ? (failure.message ?? failure.toString())
          : failure.toString();
      errorCode = failure is PlatformException ? failure.code : null;
    } finally {
      downloading = false;
      notifyListeners();
    }
  }

  Future<void> refreshAndroid() {
    if (!_isAndroid) return Future.value();
    return _statusTask ??= _refreshAndroid().whenComplete(
      () => _statusTask = null,
    );
  }

  Future<void> _refreshAndroid() async {
    final status = await UpdateInstaller.androidStatus();
    final version = status['version'] as String?;
    if (version == null) return;
    final state = status['state'];
    final nextReady = state == 'ready' ? version : null;
    final nextDownloading = state == 'downloading';
    final nextBytes = status['received'] as int? ?? 0;
    final nextSize = status['size'] as int? ?? totalBytes;
    final nextError = status['error'] as String?;
    final nextErrorCode = nextError != null
        ? status['errorCode'] as String?
        : null;
    final nextAuto = status['auto'] == true;
    final changed =
        nextReady != readyVersion ||
        nextDownloading != downloading ||
        nextBytes != partialBytes ||
        nextSize != totalBytes ||
        nextError != error ||
        nextErrorCode != errorCode ||
        nextAuto != automaticReady;
    if (!changed) return;
    final previousReady = readyVersion;
    readyVersion = nextReady;
    if (previousReady != readyVersion) promptedReady = false;
    automaticReady = nextAuto;
    downloading = nextDownloading;
    partialBytes = nextBytes;
    totalBytes = nextSize;
    error = nextError;
    errorCode = nextErrorCode;
    notifyListeners();
  }

  Future<String> install({bool automatic = false}) async {
    if (!ready || _installing) return 'not_ready';
    _installing = true;
    errorCode = null;
    try {
      if (_isAndroid) {
        final result = await UpdateInstaller.installAndroid(
          automatic: automatic,
        );
        await refreshAndroid();
        return result;
      }
      final file = _windowsReady;
      final available = asset;
      if (file == null ||
          available == null ||
          !await available.verifies(file)) {
        readyVersion = null;
        _windowsReady = null;
        return '安装包校验失败，请重新下载';
      }
      final packageTarget = file.path.toLowerCase().endsWith('.exe')
          ? UpdateTarget.windowsSetup
          : UpdateTarget.windowsPortable;
      await UpdateInstaller.applyWindows(file, available, packageTarget);
      return 'ok';
    } catch (failure) {
      if (_isAndroid) {
        await refreshAndroid().catchError((Object error) {
          debugPrint('[update] Android install status: $error');
        });
      }
      errorCode = failure is PlatformException ? failure.code : null;
      final message = failure is PlatformException ? failure.message : null;
      return (message == null || message.isEmpty)
          ? failure.toString()
          : message;
    } finally {
      _installing = false;
    }
  }

  Future<void> openInstallPermission() =>
      UpdateInstaller.openInstallPermission();
}
