import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'update_installer.dart';
import 'update_manifest.dart';
import 'update_service.dart';

class UpdateManager extends ChangeNotifier {
  UpdateManager._();

  static final instance = UpdateManager._();
  final _service = UpdateService();

  UpdateManifest? info;
  String? readyVersion;
  bool downloading = false;
  bool background = false;
  bool automaticReady = false;
  bool promptedReady = false;
  int partialBytes = 0;
  int totalBytes = 0;
  String? error;

  File? _windowsReady;
  Future<UpdateCheck>? _checkTask;
  Future<void>? _downloadTask;
  Future<void>? _statusTask;
  Timer? _poll;
  bool _installing = false;
  bool _waitingPermission = false;

  bool get ready => readyVersion != null;
  bool get foregroundDownload => _downloadTask != null && !background;

  final target = Platform.isAndroid
      ? UpdateTarget.android
      : UpdateInstaller.isSetupInstalled
      ? UpdateTarget.windowsSetup
      : UpdateTarget.windowsPortable;

  UpdateAsset? get asset => info?.assets[target];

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

  Future<void> ensureDownloaded({bool background = false}) {
    if (_downloadTask != null) return _downloadTask!;
    if (downloading) return Future.value();
    final requested = info;
    final package = asset;
    if (requested == null || package == null) return Future.value();
    this.background = background;
    promptedReady = false;
    _downloadTask = _download(requested, package).whenComplete(() {
      _downloadTask = null;
      if (background) notifyListeners();
    });
    return _downloadTask!;
  }

  Future<void> _download(UpdateManifest manifest, UpdateAsset package) async {
    error = null;
    downloading = true;
    totalBytes = package.size;
    readyVersion = null;
    _windowsReady = null;
    notifyListeners();
    try {
      if (Platform.isAndroid) {
        await UpdateInstaller.startAndroid(
          manifest,
          package,
          UpdateService.downloadSources(package.url),
          automatic: true,
        );
        do {
          await refreshAndroid();
          if (downloading) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
        } while (downloading);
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
          ? failure.message
          : failure.toString();
    } finally {
      downloading = false;
      notifyListeners();
    }
  }

  Future<void> refreshAndroid() {
    if (!Platform.isAndroid) return Future.value();
    return _statusTask ??= _refreshAndroid().whenComplete(
      () => _statusTask = null,
    );
  }

  Future<void> _refreshAndroid() async {
    final status = await UpdateInstaller.androidStatus();
    final version = status['version'] as String?;
    if (version == null ||
        compareVersions(version, UpdateService.currentVersion) <= 0) {
      return;
    }
    final state = status['state'];
    final previousReady = readyVersion;
    readyVersion = state == 'ready' ? version : null;
    if (previousReady != readyVersion) promptedReady = false;
    automaticReady = status['auto'] == true;
    downloading = state == 'downloading';
    partialBytes = status['received'] as int;
    totalBytes = status['size'] as int;
    error = status['error'] as String?;
    if (downloading && _downloadTask == null) {
      _poll ??= Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(
          refreshAndroid().catchError((Object error) {
            debugPrint('[update] Android download status: $error');
          }),
        );
      });
    } else {
      _poll?.cancel();
      _poll = null;
    }
    notifyListeners();
  }

  Future<String> install({bool automatic = false}) async {
    if (!ready || _installing) return 'not_ready';
    _installing = true;
    try {
      if (Platform.isAndroid) {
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
      await UpdateInstaller.applyWindows(file, available, target);
      return 'ok';
    } catch (failure) {
      if (Platform.isAndroid) {
        await refreshAndroid().catchError((Object error) {
          debugPrint('[update] Android install status: $error');
        });
      }
      return (failure is PlatformException ? failure.message : null) ??
          failure.toString();
    } finally {
      _installing = false;
    }
  }

  Future<void> openInstallPermission() async {
    _waitingPermission = true;
    try {
      await UpdateInstaller.openInstallPermission();
    } catch (_) {
      _waitingPermission = false;
      rethrow;
    }
  }

  Future<bool> shouldInstallAfterPermission() async {
    if (!Platform.isAndroid || !_waitingPermission) return false;
    _waitingPermission = false;
    return await UpdateInstaller.canInstallPackages();
  }
}
