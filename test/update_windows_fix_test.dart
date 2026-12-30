import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/github_mirrors.dart';
import 'package:neu_better_pro/core/update/update_installer.dart';
import 'package:neu_better_pro/core/update/update_service.dart';
import 'package:pointycastle/digests/sha256.dart';

String sha256Hex(List<int> bytes) => SHA256Digest()
    .process(Uint8List.fromList(bytes))
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'verifies and download require a non-empty valid sha256 digest',
    () async {
      final dir = await Directory.systemTemp.createTemp('update_sha_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}pkg.zip');
      final bytes = [0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
      await file.writeAsBytes(bytes);
      final digest = sha256Hex(bytes);

      expect(
        await UpdateAsset('pkg.zip', '', bytes.length, '').verifies(file),
        isFalse,
      );
      expect(
        await UpdateAsset('pkg.zip', '', bytes.length, 'abc').verifies(file),
        isFalse,
      );
      expect(
        await UpdateAsset(
          'pkg.zip',
          '',
          bytes.length,
          digest.toUpperCase(),
        ).verifies(file),
        isTrue,
      );
      expect(
        await UpdateAsset('pkg.zip', '', bytes.length, '0' * 64).verifies(file),
        isFalse,
      );
      await expectLater(
        UpdateService().download(
          UpdateAsset('pkg.zip', '', bytes.length, ''),
          file,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'fromRelease ignores non-package executables and untrusted download hosts',
    () {
      Map<String, dynamic> jsonWith(List<Map<String, dynamic>> assets) => {
        'tag_name': 'v9.9.9',
        'draft': false,
        'prerelease': false,
        'assets': assets,
      };
      Map<String, dynamic> asset(String name, String url) => {
        'name': name,
        'browser_download_url': url,
        'size': 1024,
        'digest': 'sha256:${'a' * 64}',
      };

      final manifest = UpdateManifest.fromRelease(
        jsonWith([
          asset(
            'unins000.exe',
            'https://github.com/o/r/releases/download/v9.9.9/unins.exe',
          ),
          asset(
            'NEU-Better-9.9.9-x64-installer.exe',
            'https://github.com/o/r/releases/download/v9.9.9/a.exe',
          ),
          asset(
            'NEU-Better-9.9.9-windows-x64.zip',
            'https://evil.example.com/zip',
          ),
          asset('evil.apk', 'https://evil.example.com/a.apk'),
        ]),
      )!;
      expect(
        manifest.assets[UpdateTarget.windowsSetup]?.name,
        'NEU-Better-9.9.9-x64-installer.exe',
      );
      expect(manifest.assets[UpdateTarget.windowsPortable], isNull);
      expect(manifest.assets[UpdateTarget.android], isNull);

      final badSidecar = UpdateManifest.fromRelease(
        jsonWith([
          asset(
            'NEU-Better-9.9.9-x64-installer.exe',
            'https://github.com/o/r/releases/download/v9.9.9/a.exe',
          )..remove('digest'),
          asset(
            'NEU-Better-9.9.9-x64-installer.exe.sha256',
            'https://evil.example.com/hash',
          ),
        ]),
      )!;
      expect(badSidecar.assets[UpdateTarget.windowsSetup]?.sha256Url, isNull);
    },
  );

  group('UpdateService.check on Windows', () {
    late Dio dio;
    setUp(() => dio = Dio());
    tearDown(() => dio.close(force: true));

    UpdateService buildService(Map<String, dynamic> releaseJson) {
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final url = options.uri.toString();
            if (url.endsWith('.sha256')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: '9' * 64,
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: releaseJson,
              ),
            );
          },
        ),
      );
      return UpdateService(
        dio: dio,
        mirrors: GitHubMirrorRegistry(
          dio: dio,
          cacheCandidates: const [],
          initialConfig: const GitHubMirrorConfig(
            apiProxies: <String>[],
            downloadProxies: <String>[],
            rawProxies: <String>[],
          ),
        ),
        refreshMirrors: false,
        raceSettleWindow: const Duration(milliseconds: 10),
      );
    }

    test('backfills missing Windows sha256 from .sha256 sidecar', () async {
      final service = buildService({
        'tag_name': 'v9.9.8',
        'assets': [
          {
            'name': 'NEU-Better-9.9.8-windows-x64.zip',
            'browser_download_url': 'https://github.com/YYiLiC9/NEU-Better/releases/download/v9.9.8/NEU-Better-9.9.8-windows-x64.zip',
            'size': 1024,
          },
          {
            'name': 'NEU-Better-9.9.8-windows-x64.zip.sha256',
            'browser_download_url': 'https://github.com/YYiLiC9/NEU-Better/releases/download/v9.9.8/NEU-Better-9.9.8-windows-x64.zip.sha256',
            'size': 64,
          },
        ],
      });
      final result = await service.check(UpdateTarget.windowsPortable);
      expect(result.status, UpdateCheckStatus.available);
      expect(
        result.manifest?.assets[UpdateTarget.windowsPortable]?.sha256,
        '9' * 64,
      );
      expect(
        UpdateService.assetFor(result.manifest!, UpdateTarget.windowsSetup),
        isNull,
      );
    });

    test(
      'returns noPackage instead of cross-installing zip on setup target',
      () async {
        final service = buildService({
          'tag_name': 'v9.9.8',
          'assets': [
            {
              'name': 'NEU-Better-9.9.8-windows-x64.zip',
              'browser_download_url': 'https://github.com/YYiLiC9/NEU-Better/releases/download/v9.9.8/NEU-Better-9.9.8-windows-x64.zip',
              'size': 1024,
              'digest': 'sha256:${'b' * 64}',
            },
          ],
        });
        final result = await service.check(UpdateTarget.windowsSetup);
        expect(result.status, UpdateCheckStatus.noPackage);
      },
    );

    test('returns failed when no sha256 digest or sidecar exists', () async {
      final service = buildService({
        'tag_name': 'v9.9.8',
        'assets': [
          {
            'name': 'NEU-Better-9.9.8-windows-x64.zip',
            'browser_download_url': 'https://github.com/YYiLiC9/NEU-Better/releases/download/v9.9.8/NEU-Better-9.9.8-windows-x64.zip',
            'size': 1024,
          },
        ],
      });
      final result = await service.check(UpdateTarget.windowsPortable);
      expect(result.status, UpdateCheckStatus.failed);
    });
  });

  group('takeWindowsResult', () {
    late Directory dir;
    late String previous;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('update_result_test');
      previous = UpdateService.debugWindowsDownloadDirectory ?? '';
      UpdateService.debugWindowsDownloadDirectory = dir.path;
    });
    tearDown(() async {
      UpdateService.debugWindowsDownloadDirectory = previous.isEmpty
          ? null
          : previous;
      await dir.delete(recursive: true);
    });

    Future<void> writeResult(Map<String, dynamic> json) =>
        File('${dir.path}${Platform.pathSeparator}result.json')
            .writeAsString(jsonEncode(json));

    test(
      'suppresses success and formats failure/cancelled in Chinese',
      () async {
        await writeResult({
          'code': 'success',
          'message': 'Windows update installed.',
        });
        expect(await UpdateInstaller.takeWindowsResult(), isNull);

        await writeResult({
          'code': 'cancelled',
          'message': 'Windows update was cancelled.',
        });
        expect(await UpdateInstaller.takeWindowsResult(), contains('已取消'));

        await writeResult({'message': 'Windows update failed: disk full'});
        final failure = await UpdateInstaller.takeWindowsResult();
        expect(failure, contains('上次 Windows 更新未能完成'));
        expect(failure, contains('disk full'));
        expect(failure, isNot(contains('Windows update failed:')));
      },
    );
  });

  group('apply_windows_update.ps1 end-to-end', () {
    final powershell =
        '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}'
        '\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    const token = '0123456789abcdef0123456789abcdef';
    final system32 =
        '${Platform.environment['SystemRoot']}${Platform.pathSeparator}System32';
    final sep = Platform.pathSeparator;
    final oldExeBytes = File('$system32${sep}where.exe').readAsBytesSync();
    final newExeBytes = File('$system32${sep}hostname.exe').readAsBytesSync();

    Future<ProcessResult> runPs(
      String scriptPath, [
      List<String> args = const [],
    ]) => Process.run(powershell, [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptPath,
      ...args,
    ]);

    Future<void> safeCleanup(Directory root) async {
      for (var i = 0; i < 15; i++) {
        try {
          if (!root.existsSync()) return;
          await root.delete(recursive: true);
          return;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
    }

    Future<void> createZip(
      Directory parent,
      Map<String, String> files, {
      Map<String, String>? extraArchiveNames,
      bool useNewExe = true,
    }) async {
      final staging = Directory('${parent.path}${sep}zip_src');
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      staging.createSync(recursive: true);
      for (final entry in files.entries) {
        final f = File('${staging.path}$sep${entry.key}');
        f.createSync(recursive: true);
        if (entry.key == 'NEUBetterPro.exe') {
          f.writeAsBytesSync(useNewExe ? newExeBytes : oldExeBytes);
        } else {
          f.writeAsStringSync(entry.value);
        }
      }
      final script = File('${parent.path}${sep}make_zip.ps1');
      final zipPath = '${parent.path}${sep}package.zip';
      final zip = File(zipPath);
      if (zip.existsSync()) zip.deleteSync();
      if (extraArchiveNames == null) {
        script.writeAsStringSync(
          "\$ErrorActionPreference = 'Stop'\n"
          'Add-Type -AssemblyName System.IO.Compression.FileSystem\n'
          '[System.IO.Compression.ZipFile]::CreateFromDirectory(\$args[0], \$args[1])\n',
        );
      } else {
        final lines = StringBuffer()
          ..writeln("\$ErrorActionPreference = 'Stop'")
          ..writeln('Add-Type -AssemblyName System.IO.Compression')
          ..writeln('Add-Type -AssemblyName System.IO.Compression.FileSystem')
          ..writeln(
            '\$zip = [IO.Compression.ZipFile]::Open(\$args[1], [IO.Compression.ZipArchiveMode]::Create)',
          )
          ..writeln('try {');
        final allNames = <String>{
          ...files.keys,
          ...extraArchiveNames.keys,
        }.toList();
        for (var i = 0; i < allNames.length; i++) {
          final name = allNames[i];
          final tmp = File('${parent.path}${sep}entry_$i.bin');
          if (name == 'NEUBetterPro.exe') {
            tmp.writeAsBytesSync(useNewExe ? newExeBytes : oldExeBytes);
          } else {
            tmp.writeAsStringSync(
              files[name] ?? extraArchiveNames[name] ?? 'x',
            );
          }
          lines.writeln(
            "[IO.Compression.ZipFileExtensions]::CreateEntryFromFile(\$zip, '${tmp.path}', '$name') | Out-Null",
          );
        }
        lines.writeln('} finally { \$zip.Dispose() }');
        script.writeAsStringSync(lines.toString());
      }
      final r = await runPs(script.path, [staging.path, zipPath]);
      expect(r.exitCode, 0, reason: r.stderr.toString());
    }

    Future<Directory> makeWorkspace(Map<String, String> installFiles) async {
      final root = await Directory.systemTemp.createTemp('ps_update_e2e');
      final install = Directory('${root.path}${sep}install')
        ..createSync(recursive: true);
      installFiles.forEach((name, content) {
        final f = File('${install.path}$sep$name');
        f.createSync(recursive: true);
        if (name == 'NEUBetterPro.exe') {
          f.writeAsBytesSync(oldExeBytes);
        } else {
          f.writeAsStringSync(content);
        }
      });
      final work = Directory('${root.path}${sep}apply_test')
        ..createSync(recursive: true);
      File('tools${sep}apply_windows_update.ps1')
          .copySync('${work.path}${sep}apply_windows_update.ps1');
      return root;
    }

    Map<String, String> baseBundle(String tag) => {
      'NEUBetterPro.exe': 'ignored-replaced-by-pe',
      'flutter_windows.dll': 'MZ-new-dll-$tag',
      'data/app.so': 'so-$tag',
      'data/icudtl.dat': 'icu-$tag',
      'data/flutter_assets/keep.txt': 'keep-$tag',
    };

    Future<void> writeTask(
      Directory root, {
      required int pid,
      required String assetPath,
      required String sha,
      required bool setup,
      required String tokenValue,
    }) {
      return File('${root.path}${sep}apply_test${sep}task.json').writeAsString(
        jsonEncode({
          'pid': pid,
          'exe': '${root.path}${sep}install${sep}NEUBetterPro.exe',
          'asset': assetPath,
          'size': File(assetPath).lengthSync(),
          'sha256': sha,
          'setup': setup,
          'handshake': true,
          'token': tokenValue,
        }),
      );
    }

    Future<({Process process, Process app, File accepted})> startHandshakePair(
      Directory root,
    ) async {
      final app = await Process.start(powershell, [
        '-NoProfile',
        '-Command',
        'Start-Sleep -Seconds 120',
      ]);
      final zipFile = File('${root.path}${sep}package.zip');
      await writeTask(
        root,
        pid: app.pid,
        assetPath: zipFile.path,
        sha: sha256Hex(await zipFile.readAsBytes()),
        setup: false,
        tokenValue: token,
      );
      final process = await Process.start(powershell, [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        '${root.path}${sep}apply_test${sep}apply_windows_update.ps1',
      ]);
      // Drain pipes so child can never block on a full 4KB stdout/stderr buffer.
      process.stdout.listen((_) {});
      process.stderr.listen((_) {});

      final prepared = File('${root.path}${sep}apply_test${sep}prepared');
      final deadline = DateTime.now().add(const Duration(seconds: 25));
      while (DateTime.now().isBefore(deadline)) {
        if (prepared.existsSync() && prepared.lengthSync() == token.length) {
          expect(await prepared.readAsString(), token);
          return (
            process: process,
            app: app,
            accepted: File('${root.path}${sep}apply_test${sep}accepted'),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      app.kill();
      process.kill();
      final pf = File('${root.path}${sep}apply_test${sep}prepare-failed');
      fail(
        'prepared file not created; prepare-failed=${pf.existsSync() ? pf.readAsStringSync() : 'none'}',
      );
    }

    test(
      'rejects bad digest and zip-slip before handoff without touching files',
      () async {
        final root = await makeWorkspace({'NEUBetterPro.exe': 'ignored'});
        addTearDown(() => safeCleanup(root));
        final installExe = File(
          '${root.path}${sep}install${sep}NEUBetterPro.exe',
        );

        await createZip(root, baseBundle('v1'));
        await writeTask(
          root,
          pid: pid,
          assetPath: '${root.path}${sep}package.zip',
          sha: '0' * 64,
          setup: false,
          tokenValue: token,
        );
        final r1 = await runPs(
          '${root.path}${sep}apply_test${sep}apply_windows_update.ps1',
        );
        expect(r1.exitCode, 0);
        expect(installExe.readAsBytesSync(), oldExeBytes);
        expect(
          File('${root.path}${sep}apply_test${sep}prepared').existsSync(),
          isFalse,
        );
        expect(
          File('${root.path}${sep}apply_test${sep}prepare-failed').existsSync(),
          isTrue,
        );

        File('${root.path}${sep}apply_test${sep}prepare-failed').deleteSync();
        await createZip(
          root,
          baseBundle('evil'),
          extraArchiveNames: {'../evil.txt': 'pwned'},
        );
        final zipFile = File('${root.path}${sep}package.zip');
        await writeTask(
          root,
          pid: pid,
          assetPath: zipFile.path,
          sha: sha256Hex(await zipFile.readAsBytes()),
          setup: false,
          tokenValue: token,
        );
        final r2 = await runPs(
          '${root.path}${sep}apply_test${sep}apply_windows_update.ps1',
        );
        expect(r2.exitCode, 0);
        expect(installExe.readAsBytesSync(), oldExeBytes);
        expect(File('${root.path}${sep}evil.txt').existsSync(), isFalse);
        expect(
          File('${root.path}${sep}apply_test${sep}prepare-failed').existsSync(),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'rejects applyWindows locally when package digest does not match',
      () async {
        final root = await makeWorkspace({'NEUBetterPro.exe': 'ignored'});
        addTearDown(() => safeCleanup(root));
        final zip = File('${root.path}${sep}local.zip')
          ..writeAsBytesSync([1, 2, 3]);
        final bad = UpdateAsset('local.zip', '', 3, 'a' * 64);
        await expectLater(
          UpdateInstaller.applyWindows(zip, bad, UpdateTarget.windowsPortable),
          throwsStateError,
        );
        final badEmpty = UpdateAsset('local.zip', '', 3, '');
        await expectLater(
          UpdateInstaller.applyWindows(
            zip,
            badEmpty,
            UpdateTarget.windowsPortable,
          ),
          throwsStateError,
        );
      },
    );

    test(
      'applyWindows launches PS helper and completes handshake to quit',
      () async {
        if (!Platform.isWindows) return;
        final root = await makeWorkspace({'NEUBetterPro.exe': 'ignored'});
        addTearDown(() => safeCleanup(root));
        addTearDown(() {
          UpdateInstaller.debugQuitForUpdate = null;
          UpdateInstaller.debugExecutablePath = null;
        });
        final setupFile = File('${root.path}${sep}new_setup.exe')
          ..writeAsBytesSync(newExeBytes);
        final asset = UpdateAsset(
          'new_setup.exe',
          'https://github.com/o/r/releases/download/v1/new_setup.exe',
          await setupFile.length(),
          sha256Hex(newExeBytes),
        );
        UpdateInstaller.debugExecutablePath =
            '${root.path}${sep}install${sep}NEUBetterPro.exe';
        var quitCalled = false;
        UpdateInstaller.debugQuitForUpdate = () async {
          quitCalled = true;
        };
        await UpdateInstaller.applyWindows(
          setupFile,
          asset,
          UpdateTarget.windowsSetup,
        ).timeout(const Duration(seconds: 45));
        expect(quitCalled, isTrue);
        expect(
          Directory('${root.path}${sep}install').existsSync(),
          isTrue,
          reason: 'task.json exe path parent exists',
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test('applyWindows surfaces prepare-failed from PS helper instead of exitCode crash', () async {
      if (!Platform.isWindows) return;
      final root = await makeWorkspace({'NEUBetterPro.exe': 'ignored'});
      addTearDown(() => safeCleanup(root));
      addTearDown(() {
        UpdateInstaller.debugQuitForUpdate = null;
        UpdateInstaller.debugExecutablePath = null;
      });
      final setupFile = File('${root.path}${sep}new_setup.exe')
        ..writeAsBytesSync(newExeBytes);
      final asset = UpdateAsset(
        'new_setup.exe',
        'https://github.com/o/r/releases/download/v1/new_setup.exe',
        await setupFile.length(),
        sha256Hex(newExeBytes),
      );
      UpdateInstaller.debugExecutablePath =
          '${root.path}${sep}not_named_app.exe';
      var quitCalled = false;
      UpdateInstaller.debugQuitForUpdate = () async {
        quitCalled = true;
      };
      await expectLater(
        UpdateInstaller.applyWindows(
          setupFile,
          asset,
          UpdateTarget.windowsSetup,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('Windows 更新准备失败'), isNot(contains('detached'))),
          ),
        ),
      );
      expect(quitCalled, isFalse);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test(
      'portable update replaces files, removes stale assets, keeps user data',
      () async {
        final root = await makeWorkspace({
          'NEUBetterPro.exe': 'ignored',
          'flutter_windows.dll': 'MZ-OLD-DLL',
          'data/app.so': 'old-so',
          'data/icudtl.dat': 'old-icu',
          'data/flutter_assets/keep.txt': 'keep-old',
          'data/flutter_assets/stale.txt': 'stale-should-be-removed',
          'data/user_data.json': 'keep-user-data',
        });
        addTearDown(() => safeCleanup(root));
        addTearDown(() => UpdateService.debugWindowsDownloadDirectory = null);
        await createZip(root, baseBundle('v2'));

        final pair = await startHandshakePair(root);
        final install = '${root.path}${sep}install';
        expect(
          File('$install$sep${'NEUBetterPro.exe'}').readAsBytesSync(),
          oldExeBytes,
        );
        pair.app.kill();
        await pair.app.exitCode;
        await pair.accepted.writeAsString(token);
        expect(await pair.process.exitCode, 0);

        final resultFile = File('${root.path}${sep}result.json');
        final psResult = resultFile.existsSync()
            ? resultFile.readAsStringSync()
            : 'NO result.json';
        expect(
          File('$install$sep${'NEUBetterPro.exe'}').readAsBytesSync(),
          newExeBytes,
          reason: 'PS result.json: $psResult',
        );
        expect(psResult, contains('"code":"success"'));
        expect(
          File('$install$sep${'data/flutter_assets/keep.txt'}')
              .readAsStringSync(),
          'keep-v2',
        );
        expect(
          File('$install$sep${'data/flutter_assets/stale.txt'}').existsSync(),
          isFalse,
        );
        expect(
          File('$install$sep${'data/user_data.json'}').readAsStringSync(),
          'keep-user-data',
        );
        expect(
          Directory('${root.path}${sep}apply_test${sep}backup').existsSync(),
          isFalse,
        );
        expect(
          Directory('${root.path}${sep}apply_test${sep}stage').existsSync(),
          isFalse,
        );

        UpdateService.debugWindowsDownloadDirectory = root.path;
        expect(await UpdateInstaller.takeWindowsResult(), isNull);
        expect(resultFile.existsSync(), isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'rolls back already replaced files when a later file is locked',
      () async {
        final root = await makeWorkspace({
          'NEUBetterPro.exe': 'ignored',
          'flutter_windows.dll': 'MZ-OLD-DLL',
          'data/app.so': 'old-so',
          'data/icudtl.dat': 'old-icu',
          'data/flutter_assets/keep.txt': 'keep-old',
          'zlib1.dll': 'old-zlib',
        });
        addTearDown(() => safeCleanup(root));
        await createZip(root, {...baseBundle('v3'), 'zlib1.dll': 'new-zlib'});

        final pair = await startHandshakePair(root);
        final raf = await File('${root.path}${sep}install${sep}zlib1.dll')
            .open(mode: FileMode.append);
        try {
          pair.app.kill();
          await pair.app.exitCode;
          await pair.accepted.writeAsString(token);
          expect(await pair.process.exitCode, 0);
        } finally {
          await raf.close();
        }

        final install = '${root.path}${sep}install';
        expect(
          File('$install$sep${'NEUBetterPro.exe'}').readAsBytesSync(),
          oldExeBytes,
        );
        expect(
          File('$install${sep}flutter_windows.dll').readAsStringSync(),
          'MZ-OLD-DLL',
        );
        expect(
          File('$install$sep${'data/flutter_assets/keep.txt'}')
              .readAsStringSync(),
          'keep-old',
        );
        expect(File('$install${sep}zlib1.dll').readAsStringSync(), 'old-zlib');
        final resultJson = jsonDecode(
          await File('${root.path}${sep}result.json').readAsString(),
        ) as Map<String, dynamic>;
        expect(resultJson['code'], 'failed');
        expect(
          Directory('${root.path}${sep}apply_test${sep}backup').existsSync(),
          isFalse,
        );
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }, skip: !Platform.isWindows);
}
