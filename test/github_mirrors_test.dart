import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/github_mirrors.dart';

void main() {
  test('repo mirrors.json parses cleanly with HTTPS prefixes only', () async {
    final file = File('mirrors.json');
    expect(await file.exists(), isTrue);
    final raw = jsonDecode(await file.readAsString());
    expect((raw as Map).containsKey('giteeRepo'), isFalse);
    final parsed = GitHubMirrorConfig.fromJson(raw, mergeDefaults: false);
    expect(parsed, isNotNull);
    expect(parsed!.apiProxies, isNotEmpty);
    expect(parsed.downloadProxies, isNotEmpty);
    expect(parsed.rawProxies, isNotEmpty);
    for (final list in [
      parsed.apiProxies,
      parsed.downloadProxies,
      parsed.rawProxies,
    ]) {
      for (final prefix in list) {
        expect(prefix, startsWith('https://'));
        expect(prefix, endsWith('/'));
      }
    }
    expect(parsed.apiProxies, isNot(contains('https://ghproxy.net/')));
    expect(parsed.downloadProxies, contains('https://ghproxy.net/'));
  });

  test('rejects invalid prefixes and non-HTTPS schemes', () {
    expect(
      GitHubMirrorConfig.normalizePrefix('http://insecure.example/'),
      isNull,
    );
    expect(
      GitHubMirrorConfig.normalizePrefix('https://user:pass@evil.example/'),
      isNull,
    );
    expect(
      GitHubMirrorConfig.normalizePrefix('https://evil.example/?a=1'),
      isNull,
    );
    expect(
      GitHubMirrorConfig.normalizePrefix('https://evil.example/#frag'),
      isNull,
    );
    expect(
      GitHubMirrorConfig.normalizePrefix('https://evil.example/ '),
      isNull,
    );
    expect(
      GitHubMirrorConfig.normalizePrefix('https://evil.example/a b/'),
      isNull,
    );
    expect(GitHubMirrorConfig.normalizePrefix('not-a-url'), isNull);
    expect(
      GitHubMirrorConfig.normalizePrefix('https://mirror.example'),
      'https://mirror.example/',
    );

    expect(
      GitHubMirrorConfig.fromJson({
        'apiProxies': ['http://bad.example/', 'https://a@b.example/'],
        'downloadProxies': ['https://bad.example/?x=1'],
        'rawProxies': [],
      }),
      isNull,
    );
    expect(GitHubMirrorConfig.fromJson({}), isNull);
    expect(GitHubMirrorConfig.fromJson('invalid'), isNull);
  });

  test(
    'merges remote entries ahead of defaults, deduplicates, and caps at max',
    () {
      final many = List<String>.generate(20, (i) => 'https://m$i.example');
      final config = GitHubMirrorConfig.fromJson({
        'version': 2,
        'apiProxies': [
          'https://fast.example',
          'https://fast.example/',
          'http://skip.example/',
          'https://gh-proxy.org/',
        ],
        'downloadProxies': many,
      })!;

      expect(config.version, 2);
      expect(config.apiProxies.first, 'https://fast.example/');
      expect(
        config.apiProxies.where((e) => e == 'https://fast.example/').length,
        1,
      );
      expect(
        config.apiProxies.where((e) => e == 'https://gh-proxy.org/').length,
        1,
      );
      expect(config.apiProxies, contains('https://gh-proxy.com/'));
      expect(
        config.apiProxies.length,
        lessThanOrEqualTo(GitHubMirrorConfig.maxEntriesPerList),
      );
      expect(
        config.downloadProxies.length,
        GitHubMirrorConfig.maxEntriesPerList,
      );
      expect(config.rawProxies, GitHubMirrorConfig.defaults.rawProxies);
    },
  );

  test('refresh races mirrors, persists cache, throttles, and restores via ensureLoaded', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'github_mirrors_test',
    );
    addTearDown(() => tempDir.delete(recursive: true));
    final cacheFile = File('${tempDir.path}/update_mirrors.json');

    var clock = DateTime(2026, 12, 27, 12, 0);
    var slowCancelled = false;
    var remoteCalls = 0;

    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          remoteCalls++;
          final url = options.uri.toString();
          if (url.startsWith('https://gh-proxy.com/')) {
            final completer = Completer<void>();
            options.cancelToken?.whenCancel.then((_) {
              slowCancelled = true;
              if (!completer.isCompleted) completer.complete();
            });
            await Future.any([
              Future<void>.delayed(const Duration(seconds: 5)),
              completer.future,
            ]);
            if (options.cancelToken?.isCancelled ?? false) {
              handler.reject(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'cancelled',
                ),
              );
              return;
            }
            handler.reject(DioException(requestOptions: options));
            return;
          }
          if (url.startsWith('https://gh-proxy.org/')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'version': 3,
                  'apiProxies': ['https://winner-api.example/'],
                  'downloadProxies': ['https://winner-dl.example/'],
                  'rawProxies': ['https://winner-raw.example/'],
                }),
              ),
            );
            return;
          }
          handler.reject(DioException(requestOptions: options));
        },
      ),
    );

    final registry = GitHubMirrorRegistry(
      dio: dio,
      cacheCandidates: [cacheFile],
      now: () => clock,
    );

    final ok = await registry.refresh(force: true);
    expect(ok, isTrue);
    expect(slowCancelled, isTrue);
    expect(registry.config.version, 3);
    expect(
      registry.apiUrls('https://api.github.com/x').first,
      'https://winner-api.example/https://api.github.com/x',
    );
    expect(
      registry.downloadUrls('https://github.com/a').last,
      'https://github.com/a',
    );
    expect(await cacheFile.exists(), isTrue);

    final callsAfterFirst = remoteCalls;
    clock = clock.add(const Duration(hours: 2));
    expect(await registry.refresh(), isFalse);
    expect(remoteCalls, callsAfterFirst);

    final restored = GitHubMirrorRegistry(
      dio: dio,
      cacheCandidates: [cacheFile],
      now: () => clock,
    );
    await restored.ensureLoaded();
    expect(restored.config.version, 3);
    expect(restored.config.downloadProxies.first, 'https://winner-dl.example/');
    expect(restored.lastRefreshAt, isNotNull);
  });
}
