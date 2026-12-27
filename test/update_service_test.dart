import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/github_mirrors.dart';
import 'package:neu_better_pro/core/update/update_service.dart';

void main() {
  Map<String, dynamic> releaseJson({
    String tag = 'v0.5.0',
    bool includeAndroid = true,
    bool includeExe = true,
    bool includeZip = true,
    bool prerelease = false,
  }) => {
    'tag_name': tag,
    'draft': false,
    'prerelease': prerelease,
    'body': '更新说明',
    'assets': [
      if (includeAndroid)
        {
          'name': 'NEU-Better-android.apk',
          'browser_download_url':
              'https://github.com/YYiLiC9/NEU-Better/releases/download/$tag/a.apk',
          'size': 50000000,
          'digest': 'sha256:${'a' * 64}',
        },
      if (includeExe)
        {
          'name': 'NEU-Better-$tag.exe',
          'browser_download_url':
              'https://github.com/YYiLiC9/NEU-Better/releases/download/$tag/s.exe',
          'size': 20000000,
          'digest': 'sha256:${'b' * 64}',
        },
      if (includeZip)
        {
          'name': 'NEU-Better-0.5.0-windows-x64.zip',
          'browser_download_url':
              'https://github.com/YYiLiC9/NEU-Better/releases/download/$tag/w.zip',
          'size': 25000000,
          'digest': 'sha256:${'c' * 64}',
        },
    ],
  };

  test('compares release versions numerically', () {
    expect(compareVersions('0.2.0', '0.1.0'), greaterThan(0));
    expect(compareVersions('0.1.0', '0.1.0'), 0);
    expect(compareVersions('v0.1.0', '0.1.0'), 0);
    expect(compareVersions('1.0', '0.9.9'), greaterThan(0));
  });

  test('parses GitHub release JSON and extracts sha256 digests', () {
    final manifest = UpdateManifest.fromRelease(releaseJson())!;
    expect(manifest.version, '0.5.0');
    expect(manifest.tagName, 'v0.5.0');
    expect(manifest.notes, '更新说明');
    expect(manifest.assets[UpdateTarget.android]?.sha256, 'a' * 64);
    expect(manifest.assets[UpdateTarget.windowsSetup], isNotNull);
    expect(manifest.assets[UpdateTarget.windowsPortable], isNotNull);

    expect(UpdateManifest.fromRelease(releaseJson(prerelease: true)), isNull);
    expect(UpdateManifest.fromRelease(releaseJson(tag: 'draft-tag')), isNull);
  });

  test('selects target package and falls back to available windows package', () {
    final both = UpdateManifest.fromRelease(releaseJson())!;
    expect(
      UpdateService.assetFor(both, UpdateTarget.windowsSetup)?.name,
      contains('.exe'),
    );

    final zipOnly = UpdateManifest.fromRelease(
      releaseJson(includeExe: false),
    )!;
    expect(
      UpdateService.assetFor(
        zipOnly,
        UpdateTarget.windowsSetup,
      )?.name,
      contains('.zip'),
    );
    expect(
      UpdateService.assetFor(
        zipOnly,
        UpdateTarget.android,
      ),
      isNotNull,
    );
  });

  test('checks release via GitHub API and mirror fallback', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.uri.host == 'api.github.com') {
            handler.reject(DioException(requestOptions: request));
          } else {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: '9.1.0')),
              ),
            );
          }
        },
      ),
    );
    final service = UpdateService(dio: dio);
    final result = await service.check(UpdateTarget.windowsPortable);
    expect(result.status, UpdateCheckStatus.available);
    expect(result.manifest?.version, '9.1.0');
  });

  test('downloadSources prefers domestic mirrors and ends with raw GitHub URL', () {
    const raw =
        'https://github.com/YYiLiC9/NEU-Better/releases/download/v0.5.2/app.apk';
    final sources = UpdateService.downloadSources(raw);
    expect(sources.length, greaterThan(2));
    expect(sources.last, raw);
    expect(sources.first, isNot(raw));
    expect(sources.first, startsWith('https://'));
  });

  test('check races domestic mirrors without waiting for slow mirror or raw API', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    var rawCalled = false;
    CancelToken? slowToken;

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          final url = request.uri.toString();
          if (request.uri.host == 'api.github.com') {
            rawCalled = true;
            handler.reject(DioException(requestOptions: request));
            return;
          }
          if (url.startsWith('https://slow.example/')) {
            slowToken = request.cancelToken;
            final completer = Completer<void>();
            request.cancelToken?.whenCancel.then((_) {
              if (!completer.isCompleted) completer.complete();
            });
            await Future.any([
              Future<void>.delayed(const Duration(seconds: 5)),
              completer.future,
            ]);
            handler.reject(
              DioException.requestCancelled(
                requestOptions: request,
                reason: 'cancelled',
              ),
            );
            return;
          }
          if (url.startsWith('https://fast.example/')) {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: '9.2.0')),
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: request));
        },
      ),
    );

    final registry = GitHubMirrorRegistry(
      dio: dio,
      initialConfig: const GitHubMirrorConfig(
        apiProxies: ['https://slow.example/', 'https://fast.example/'],
        downloadProxies: ['https://fast.example/'],
        rawProxies: ['https://fast.example/'],
      ),
    );
    final service = UpdateService(dio: dio, mirrors: registry, refreshMirrors: false);
    final sw = Stopwatch()..start();
    final result = await service.check(UpdateTarget.android);
    sw.stop();

    expect(result.status, UpdateCheckStatus.available);
    expect(result.manifest?.version, '9.2.0');
    expect(slowToken?.isCancelled, isTrue);
    expect(rawCalled, isFalse);
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });

  test('check falls back to direct GitHub API when all domestic mirrors fail', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    var rawCalled = false;

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.uri.host == 'api.github.com') {
            rawCalled = true;
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: '9.3.0')),
              ),
            );
          } else {
            handler.reject(DioException(requestOptions: request));
          }
        },
      ),
    );

    final registry = GitHubMirrorRegistry(
      dio: dio,
      initialConfig: const GitHubMirrorConfig(
        apiProxies: ['https://down1.example/', 'https://down2.example/'],
        downloadProxies: ['https://down1.example/'],
        rawProxies: ['https://down1.example/'],
      ),
    );
    final service = UpdateService(dio: dio, mirrors: registry, refreshMirrors: false);
    final result = await service.check(UpdateTarget.android);

    expect(rawCalled, isTrue);
    expect(result.status, UpdateCheckStatus.available);
    expect(result.manifest?.version, '9.3.0');
  });

  test('rankDownloadSources ranks fast over slow and rejects fake HTML mirror', () async {
    const size = 1024;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path == '/fake-html') {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8');
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/$size');
        response.write('<html>blocked</html>');
        await response.close();
        return;
      }
      if (path == '/bad-range') {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/999');
        response.add([0x50]);
        await response.close();
        return;
      }
      if (path == '/slow') {
        await Future<void>.delayed(const Duration(milliseconds: 220));
      } else if (path == '/fast') {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/$size');
      response.contentLength = 1;
      response.add([0x50]);
      await response.close();
    });

    final base = 'http://127.0.0.1:${server.port}';
    final fakeHtml = '$base/fake-html';
    final badRange = '$base/bad-range';
    final slow = '$base/slow';
    final fast = '$base/fast';

    final service = UpdateService(refreshMirrors: false);
    final ranked = await service.rankDownloadSources(
      const UpdateAsset('app.apk', 'https://example.invalid/app.apk', size, ''),
      candidates: [slow, fakeHtml, badRange, fast],
      probeTimeout: const Duration(milliseconds: 2000),
    );

    expect(ranked, equals([fast, slow]));
  });
}