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
    bool includeAndroidDigest = true,
    bool includeAndroidSha256Asset = false,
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
              'https://github.com/YYiLiC9/NEU-Better/releases/download/$tag/NEU-Better-android.apk',
          'size': 50000000,
          if (includeAndroidDigest) 'digest': 'sha256:${'a' * 64}',
        },
      if (includeAndroid && includeAndroidSha256Asset)
        {
          'name': 'NEU-Better-android.apk.sha256',
          'browser_download_url':
              'https://github.com/YYiLiC9/NEU-Better/releases/download/$tag/NEU-Better-android.apk.sha256',
          'size': 120,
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

  test('compareBuildVersions compares version name then positive builds', () {
    expect(
      UpdateService.compareBuildVersions('0.5.4', 11, '0.5.4', 10),
      greaterThan(0),
    );
    expect(
      UpdateService.compareBuildVersions('0.5.4', 10, '0.5.4', 11),
      lessThan(0),
    );
    expect(UpdateService.compareBuildVersions('0.5.4', 11, '0.5.4', 11), 0);
    expect(
      UpdateService.compareBuildVersions('0.5.5', 1, '0.5.4', 99),
      greaterThan(0),
    );
    expect(UpdateService.compareBuildVersions('0.5.4', 0, '0.5.4', 12), 0);
    expect(UpdateService.compareBuildVersions('0.5.4', 12, 'v0.5.4', 0), 0);
    expect(
      UpdateService.compareBuildVersions('v0.5.4', 12, '0.5.4', 11),
      greaterThan(0),
    );
  });

  test('parses GitHub release JSON and extracts sha256 digests', () {
    final manifest = UpdateManifest.fromRelease(releaseJson())!;
    expect(manifest.version, '0.5.0');
    expect(manifest.tag, 'v0.5.0');
    expect(manifest.tagName, 'v0.5.0');
    expect(
      manifest.pageUrl,
      'https://github.com/YYiLiC9/NEU-Better/releases/tag/v0.5.0',
    );
    expect(manifest.notes, '更新说明');
    expect(manifest.assets[UpdateTarget.android]?.sha256, 'a' * 64);
    expect(manifest.assets[UpdateTarget.android]?.releaseTag, 'v0.5.0');
    expect(manifest.assets[UpdateTarget.windowsSetup], isNotNull);
    expect(manifest.assets[UpdateTarget.windowsPortable], isNotNull);

    expect(UpdateManifest.fromRelease(releaseJson(prerelease: true)), isNull);
    expect(UpdateManifest.fromRelease(releaseJson(tag: 'draft-tag')), isNull);
  });

  test('preserves raw tag with build suffix and encodes pageUrl', () {
    final manifest = UpdateManifest.fromRelease(releaseJson(tag: 'v0.5.4+12'))!;
    expect(manifest.version, '0.5.4');
    expect(manifest.androidBuild, 12);
    expect(manifest.tag, 'v0.5.4+12');
    expect(manifest.tagName, 'v0.5.4+12');
    expect(
      manifest.pageUrl,
      'https://github.com/YYiLiC9/NEU-Better/releases/tag/v0.5.4%2B12',
    );
    expect(manifest.assets[UpdateTarget.android]?.releaseTag, 'v0.5.4+12');

    final asset = manifest.assets[UpdateTarget.android]!;
    expect(
      const UpdateAsset(
        'a.apk',
        'https://github.com/o/r/releases/download/v1.2.3%2B4/a.apk',
        10,
        '',
      ).releaseTag,
      'v1.2.3+4',
    );
    expect(
      UpdateAsset('a.apk', asset.url, asset.size, asset.sha256).releaseTag,
      'v0.5.4+12',
    );
    expect(
      const UpdateAsset(
        'a.apk',
        'https://example.com/a.apk',
        10,
        '',
      ).releaseTag,
      isNull,
    );

    const fallback = UpdateManifest(
      '0.5.4',
      0,
      '',
      <UpdateTarget, UpdateAsset>{},
    );
    expect(fallback.tag, isNull);
    expect(fallback.tagName, 'v0.5.4');
  });

  test('selects only the exact package for the installation target', () {
    final both = UpdateManifest.fromRelease(releaseJson())!;
    expect(
      UpdateService.assetFor(both, UpdateTarget.windowsSetup)?.name,
      contains('.exe'),
    );

    final zipOnly = UpdateManifest.fromRelease(
      releaseJson(includeExe: false),
    )!;
    expect(UpdateService.assetFor(zipOnly, UpdateTarget.windowsSetup), isNull);
    expect(
      UpdateService.assetFor(zipOnly, UpdateTarget.windowsPortable)?.name,
      contains('.zip'),
    );

    final exeOnly = UpdateManifest.fromRelease(
      releaseJson(includeZip: false),
    )!;
    expect(UpdateService.assetFor(exeOnly, UpdateTarget.windowsPortable), isNull);
    expect(UpdateService.assetFor(zipOnly, UpdateTarget.android), isNotNull);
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
    final service = UpdateService(
      dio: dio,
      mirrors: GitHubMirrorRegistry(dio: dio, cacheCandidates: const []),
      refreshMirrors: false,
      raceSettleWindow: const Duration(milliseconds: 50),
    );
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

  test('check races mirrors and direct GitHub API together and picks highest version', () async {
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
            await Future<void>.delayed(const Duration(milliseconds: 30));
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: 'v9.5.0')),
              ),
            );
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
          if (url.startsWith('https://low.example/')) {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: 'v0.0.1')),
              ),
            );
            return;
          }
          if (url.startsWith('https://fast.example/')) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: 'v9.2.0')),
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
      cacheCandidates: const [],
      initialConfig: const GitHubMirrorConfig(
        apiProxies: [
          'https://slow.example/',
          'https://low.example/',
          'https://fast.example/',
        ],
        downloadProxies: ['https://fast.example/'],
        rawProxies: ['https://fast.example/'],
      ),
    );
    final service = UpdateService(
      dio: dio,
      mirrors: registry,
      refreshMirrors: false,
      raceSettleWindow: const Duration(milliseconds: 250),
    );
    final sw = Stopwatch()..start();
    final result = await service.check(UpdateTarget.android);
    sw.stop();

    expect(result.status, UpdateCheckStatus.available);
    expect(rawCalled, isTrue);
    expect(result.manifest?.version, '9.5.0');
    expect(slowToken?.isCancelled, isTrue);
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });

  test('check race tie-breaks equal version names by build number', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.uri.host == 'api.github.com') {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: releaseJson(tag: 'v9.6.0+22'),
              ),
            );
          } else {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(releaseJson(tag: 'v9.6.0+20')),
              ),
            );
          }
        },
      ),
    );

    final registry = GitHubMirrorRegistry(
      dio: dio,
      cacheCandidates: const [],
      initialConfig: const GitHubMirrorConfig(
        apiProxies: ['https://mirror.example/'],
        downloadProxies: ['https://mirror.example/'],
        rawProxies: ['https://mirror.example/'],
      ),
    );
    final service = UpdateService(
      dio: dio,
      mirrors: registry,
      refreshMirrors: false,
      raceSettleWindow: const Duration(milliseconds: 200),
    );
    final result = await service.check(UpdateTarget.android);
    expect(result.status, UpdateCheckStatus.available);
    expect(result.manifest?.version, '9.6.0');
    expect(result.manifest?.androidBuild, 22);
    expect(result.manifest?.tagName, 'v9.6.0+22');
  });

  test('check uses direct GitHub API when all domestic mirrors fail', () async {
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
                data: releaseJson(tag: 'v9.3.0'),
              ),
            );
          } else if (request.uri.host == 'down1.example') {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: '<html>not json</html>',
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
      cacheCandidates: const [],
      initialConfig: const GitHubMirrorConfig(
        apiProxies: ['https://down1.example/', 'https://down2.example/'],
        downloadProxies: ['https://down1.example/'],
        rawProxies: ['https://down1.example/'],
      ),
    );
    final service = UpdateService(
      dio: dio,
      mirrors: registry,
      refreshMirrors: false,
      raceSettleWindow: const Duration(milliseconds: 50),
    );
    final result = await service.check(UpdateTarget.android);

    expect(rawCalled, isTrue);
    expect(result.status, UpdateCheckStatus.available);
    expect(result.manifest?.version, '9.3.0');
  });

  test(
    'check backfills sha256 from .sha256 asset when digest is missing',
    () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      var shaAssetCalled = false;
      final expectedSha = 'ABCDEF0123456789' * 4;

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final url = request.uri.toString();
            if (url.endsWith('.apk.sha256')) {
              shaAssetCalled = true;
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: 'SHA256 (NEU-Better-android.apk) = $expectedSha\n',
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: jsonEncode(
                  releaseJson(
                    tag: 'v9.4.0',
                    includeAndroidDigest: false,
                    includeAndroidSha256Asset: true,
                  ),
                ),
              ),
            );
          },
        ),
      );

      final parsed = UpdateManifest.fromRelease(
        releaseJson(
          tag: 'v9.4.0',
          includeAndroidDigest: false,
          includeAndroidSha256Asset: true,
        ),
      )!;
      expect(parsed.assets[UpdateTarget.android]?.sha256, isEmpty);
      expect(
        parsed.assets[UpdateTarget.android]?.sha256Url,
        'https://github.com/YYiLiC9/NEU-Better/releases/download/v9.4.0/NEU-Better-android.apk.sha256',
      );

      final service = UpdateService(
        dio: dio,
        mirrors: GitHubMirrorRegistry(
          dio: dio,
          cacheCandidates: const [],
          initialConfig: const GitHubMirrorConfig(
            apiProxies: <String>[],
            downloadProxies: <String>[],
            rawProxies: <String>[],
            giteeRepo: 'yyiln/NEU-Better',
          ),
        ),
        refreshMirrors: false,
        raceSettleWindow: const Duration(milliseconds: 50),
      );
      final result = await service.check(UpdateTarget.android);
      expect(shaAssetCalled, isTrue);
      expect(result.status, UpdateCheckStatus.available);
      expect(
        result.manifest?.assets[UpdateTarget.android]?.sha256,
        expectedSha.toLowerCase(),
      );
    },
  );

  test('orderedAndroidDownloadSources returns Gitee then GitHub direct without proxies', () async {
    GitHubMirrorRegistry registry(String giteeRepo) => GitHubMirrorRegistry(
      cacheCandidates: const [],
      initialConfig: GitHubMirrorConfig(
        apiProxies: const ['https://api-mirror.example/'],
        downloadProxies: const [
          'https://gh-proxy.com/',
          'https://gh-proxy.org/',
        ],
        rawProxies: const ['https://gh-proxy.com/'],
        giteeRepo: giteeRepo,
      ),
    );

    final apk = UpdateAsset(
      'NEU-Better.apk',
      'https://github.com/YYiLiC9/NEU-Better/releases/download/v0.5.4/NEU-Better.apk',
      100,
      '',
    );
    final withGitee = UpdateService(mirrors: registry('yyiln/NEU-Better'));
    final sources = await withGitee.orderedAndroidDownloadSources(apk);
    expect(sources, [
      'https://gitee.com/yyiln/NEU-Better/releases/download/v0.5.4/NEU-Better.apk',
      apk.url,
    ]);
    expect(sources.any((url) => url.contains('gh-proxy')), isFalse);

    final disabled = UpdateService(mirrors: registry(''));
    expect(await disabled.orderedAndroidDownloadSources(apk), [apk.url]);

    final exe = UpdateAsset(
      'NEU-Better.exe',
      'https://github.com/YYiLiC9/NEU-Better/releases/download/v0.5.4/NEU-Better.exe',
      100,
      '',
    );
    expect(await withGitee.orderedAndroidDownloadSources(exe), [exe.url]);

    final tagless = UpdateAsset(
      'NEU-Better.apk',
      'https://github.com/YYiLiC9/NEU-Better/archive/refs/tags/v0.5.4.apk',
      100,
      '',
    );
    expect(await withGitee.orderedAndroidDownloadSources(tagless), [
      tagless.url,
    ]);
  });

  test(
    'rankDownloadSources ranks fast over slow and rejects fake HTML mirror',
    () async {
      const size = 1024;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        final path = request.uri.path;
        final response = request.response;
        if (path == '/fake-html') {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            HttpHeaders.contentTypeHeader,
            'text/html; charset=utf-8',
          );
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-0/$size',
          );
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
        const UpdateAsset(
          'app.apk',
          'https://example.invalid/app.apk',
          size,
          '',
        ),
        candidates: [slow, fakeHtml, badRange, fast],
        probeTimeout: const Duration(milliseconds: 2000),
      );

      expect(ranked, equals([fast, slow]));
    },
  );
}
