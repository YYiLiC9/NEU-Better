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

  Future<UpdateCheck>? _checkTask;
  Future<void>? _downloadTask;
  Future<void>? _statusTask;
  Timer? _poll;
  bool _installing = false;
  bool _waitingPermission = false;

  bool get ready => readyVersion != null;
  bool get foregroundDownload => _downloadTask != null && !background;

  final UpdateTarget target = UpdateTarget.android;

  UpdateAsset? get asset => info?.assets[target];

  Future<UpdateCheck> check() =>
      _checkTask ??= _check().whenComplete(() => _checkTask = null);

  Future<UpdateCheck> _check() async {
    final result = await _service.check(target);
    if (result.status != UpdateCheckStatus.available || downloading) {
      return result;
    }
    info = result.manifest;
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
      if (!Platform.isAndroid) return 'not_supported';
      final result = await UpdateInstaller.installAndroid(automatic: automatic);
      await refreshAndroid();
      return result;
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
