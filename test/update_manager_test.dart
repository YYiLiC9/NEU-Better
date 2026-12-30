import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_manager.dart';
import 'package:neu_better_pro/core/update/update_service.dart';
import 'package:pointycastle/export.dart';

class _FakeUpdateService extends UpdateService {
  int checkCalls = 0;
  int downloadCalls = 0;
  Completer<void>? downloadGate;
  bool failDownload = false;
  late UpdateManifest manifest;
  late Uint8List payload;
  int orderedSourcesCalls = 0;
  List<String> orderedSources = const [
    'https://mirror.example.com/https://github.com/owner/repo/releases/download/v99.0.0/fake.apk',
    'https://github.com/owner/repo/releases/download/v99.0.0/fake.apk',
  ];

  _FakeUpdateService() : super() {
    payload = Uint8List.fromList(List<int>.generate(512, (i) => i % 127));
    final hash = SHA256Digest()
        .process(payload)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    manifest = UpdateManifest('99.0.0', 9999, 'test', {
      UpdateTarget.windowsSetup: UpdateAsset(
        'fake_setup.exe',
        '',
        payload.length,
        hash,
      ),
      UpdateTarget.windowsPortable: UpdateAsset(
        'fake_portable.zip',
        '',
        payload.length,
        hash,
      ),
      UpdateTarget.android: UpdateAsset(
        'fake.apk',
        'https://github.com/owner/repo/fake.apk',
        payload.length,
        hash,
      ),
    });
  }

  @override
  Future<List<String>> rankDownloadSources(
    UpdateAsset asset, {
    List<String>? candidates,
    Duration probeTimeout = const Duration(seconds: 5),
  }) async {
    orderedSourcesCalls++;
    return orderedSources;
  }

  @override
  Future<UpdateCheck> check(UpdateTarget target) async {
    checkCalls++;
    return (status: UpdateCheckStatus.available, manifest: manifest);
  }

  @override
  Future<void> download(
    UpdateAsset asset,
    File target, {
    void Function(int received, int total)? onProgress,
    List<String>? sources,
  }) async {
    downloadCalls++;
    if (downloadGate != null) await downloadGate!.future;
    if (failDownload) throw StateError('simulated download failure');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(payload);
    onProgress?.call(asset.size, asset.size);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('check caches concurrent calls and foreground upgrade suppresses background prompt', () async {
    final service = _FakeUpdateService();
    final manager = UpdateManager.test(
      service,
      targetOverride: UpdateTarget.windowsPortable,
    );

    final results = await Future.wait([manager.check(), manager.check()]);
    expect(service.checkCalls, 1);
    expect(results.first.manifest?.version, '99.0.0');

    final gate = Completer<void>();
    service.downloadGate = gate;
    final bgTask = manager.ensureDownloaded(background: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(manager.downloading, isTrue);
    expect(manager.background, isTrue);
    expect(manager.foregroundDownload, isFalse);

    // 用户切到前台“立即更新”：复用同一任务，并升级为前台。
    final fgTask = manager.ensureDownloaded();
    expect(identical(bgTask, fgTask), isTrue);
    expect(manager.background, isFalse);
    expect(manager.foregroundDownload, isTrue);

    gate.complete();
    await Future.wait([bgTask, fgTask]);
    expect(service.downloadCalls, 1);
    expect(manager.ready, isTrue);
    expect(manager.readyVersion, '99.0.0');
    expect(manager.error, isNull);
    expect(manager.foregroundDownload, isFalse);
  });

  test('failed download exposes error and allows retry', () async {
    final service = _FakeUpdateService()..failDownload = true;
    final manager = UpdateManager.test(
      service,
      targetOverride: UpdateTarget.windowsPortable,
    );
    await manager.check();
    await manager.ensureDownloaded();
    expect(manager.ready, isFalse);
    expect(manager.error, isNotNull);
    expect(manager.downloading, isFalse);

    service.failDownload = false;
    await manager.ensureDownloaded();
    expect(manager.ready, isTrue);
    expect(manager.error, isNull);
  });

  group('android download flow', () {
    const channel = MethodChannel('neu_better/updater');

    tearDown(() {
      UpdateManager.debugIsAndroid = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'foreground ensureDownloaded passes automatic false and ordered sources',
      () async {
        UpdateManager.debugIsAndroid = true;
        final service = _FakeUpdateService();
        final manager = UpdateManager.test(
          service,
          targetOverride: UpdateTarget.android,
        );
        manager.info = service.manifest;

        Map<Object?, Object?>? startArgs;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'startUpdateDownload':
                  startArgs = call.arguments as Map<Object?, Object?>;
                  return null;
                case 'updateDownloadStatus':
                  return <String, dynamic>{
                    'state': 'ready',
                    'version': '99.0.0',
                    'size': service.payload.length,
                    'received': service.payload.length,
                    'error': null,
                    'errorCode': null,
                    'auto': false,
                  };
              }
              return null;
            });

        await manager.ensureDownloaded(background: false, automatic: false);

        expect(startArgs, isNotNull);
        expect(startArgs!['automatic'], isFalse);
        expect(startArgs!['sources'], service.orderedSources);
        expect(service.orderedSourcesCalls, 1);
        expect(manager.ready, isTrue);
        expect(manager.readyVersion, '99.0.0');
        expect(manager.error, isNull);
        expect(manager.errorCode, isNull);
        expect(manager.downloading, isFalse);
      },
    );

    test(
      'same version name ready status is not ignored by refreshAndroid',
      () async {
        UpdateManager.debugIsAndroid = true;
        final service = _FakeUpdateService();
        final manager = UpdateManager.test(
          service,
          targetOverride: UpdateTarget.android,
        );

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'updateDownloadStatus') {
                return <String, dynamic>{
                  'state': 'ready',
                  'version': UpdateService.currentVersion,
                  'size': 512,
                  'received': 512,
                  'error': null,
                  'errorCode': null,
                  'auto': true,
                };
              }
              return null;
            });

        expect(manager.ready, isFalse);
        await manager.refreshAndroid();

        expect(manager.ready, isTrue);
        expect(manager.readyVersion, UpdateService.currentVersion);
        expect(manager.automaticReady, isTrue);
        expect(manager.errorCode, isNull);
      },
    );

    test(
      'failed status errorCode syncs and clears when error recovers',
      () async {
        UpdateManager.debugIsAndroid = true;
        final service = _FakeUpdateService();
        final manager = UpdateManager.test(
          service,
          targetOverride: UpdateTarget.android,
        );
        var statusPayload = <String, dynamic>{
          'state': 'failed',
          'version': '99.0.0',
          'size': 512,
          'received': 512,
          'error': '安装包签名和已安装应用不匹配',
          'errorCode': 'signature_mismatch',
          'auto': false,
        };

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'updateDownloadStatus') return statusPayload;
              return null;
            });

        await manager.refreshAndroid();
        expect(manager.error, '安装包签名和已安装应用不匹配');
        expect(manager.errorCode, 'signature_mismatch');
        expect(manager.ready, isFalse);

        statusPayload = <String, dynamic>{
          'state': 'downloading',
          'version': '99.0.0',
          'size': 512,
          'received': 100,
          'error': null,
          'errorCode': null,
          'auto': false,
        };
        await manager.refreshAndroid();
        expect(manager.error, isNull);
        expect(manager.errorCode, isNull);
        expect(manager.downloading, isTrue);

        statusPayload = <String, dynamic>{
          'state': 'ready',
          'version': '99.0.0',
          'size': 512,
          'received': 512,
          'error': null,
          'auto': false,
        };
        await manager.refreshAndroid();
        expect(manager.ready, isTrue);
        expect(manager.errorCode, isNull);
      },
    );
  });
}
