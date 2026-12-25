import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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

  _FakeUpdateService() : super() {
    payload = Uint8List.fromList(List<int>.generate(512, (i) => i % 127));
    final hash = SHA256Digest()
        .process(payload)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    manifest = UpdateManifest('99.0.0', 9999, 'test', {
      UpdateTarget.windowsSetup: UpdateAsset('fake_setup.exe', '', payload.length, hash),
      UpdateTarget.windowsPortable: UpdateAsset('fake_portable.zip', '', payload.length, hash),
    });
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
}
