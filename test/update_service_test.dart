import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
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
}