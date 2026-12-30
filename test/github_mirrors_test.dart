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
    expect((raw as Map)['giteeRepo'], 'yyiln/NEU-Better');
    final parsed = GitHubMirrorConfig.fromJson(raw, mergeDefaults: false);
    expect(parsed, isNotNull);
    expect(parsed!.giteeRepo, 'yyiln/NEU-Better');
    expect(parsed.apiProxies, isNotEmpty);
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

  test('giteeRepo defaults to yyiln/NEU-Better when omitted or missing', () {
    expect(GitHubMirrorConfig.defaults.giteeRepo, 'yyiln/NEU-Better');
    const explicit = GitHubMirrorConfig(
      apiProxies: <String>['https://a.example/'],
      downloadProxies: <String>['https://a.example/'],
      rawProxies: <String>['https://a.example/'],
    );
    expect(explicit.giteeRepo, 'yyiln/NEU-Better');

    final parsed = GitHubMirrorConfig.fromJson({
      'apiProxies': <String>['https://a.example/'],
    });
    expect(parsed, isNotNull);
    expect(parsed!.giteeRepo, 'yyiln/NEU-Better');
  });

  test(
    'giteeRepo allows explicit empty string to disable and rejects invalid',
    () {
      for (final blank in <String>['', '   ']) {
        final parsed = GitHubMirrorConfig.fromJson({
          'apiProxies': <String>['https://a.example/'],
          'giteeRepo': blank,
        });
        expect(parsed?.giteeRepo, '');
      }
      expect(
        GitHubMirrorConfig.normalizeGiteeRepo('  custom_owner/repo.name-1  '),
        'custom_owner/repo.name-1',
      );

      final invalidValues = <Object?>[
        null,
        123,
        true,
        'owner',
        '/repo',
        'owner/',
        'owner/repo/extra',
        'https://gitee.com/owner/repo',
        'owner/repo/',
        'owner/../repo',
        'owner/a..b',
        '.owner/repo',
        'owner/.repo',
        'owner/repo.',
        'owner/repo?x=1',
        'owner/repo#frag',
        'owner/repo@evil',
        'owner/repo name',
        r'owner/$repo',
      ];
      for (final value in invalidValues) {
        expect(
          GitHubMirrorConfig.normalizeGiteeRepo(value),
          isNull,
          reason: 'expected null for $value',
        );
        final parsed = GitHubMirrorConfig.fromJson({
          'apiProxies': <String>['https://a.example/'],
          'giteeRepo': value,
        });
        expect(
          parsed?.giteeRepo,
          'yyiln/NEU-Better',
          reason: 'expected fallback for $value',
        );
      }
    },
  );

  test('giteeRepo survives toJson/fromJson round trip including empty', () {
    const custom = GitHubMirrorConfig(
      apiProxies: <String>['https://a.example/'],
      downloadProxies: <String>['https://d.example/'],
      rawProxies: <String>['https://r.example/'],
      giteeRepo: 'custom/mirror',
    );
    final json = custom.toJson();
    expect(json['giteeRepo'], 'custom/mirror');
    expect(GitHubMirrorConfig.fromJson(json)?.giteeRepo, 'custom/mirror');

    const disabled = GitHubMirrorConfig(
      apiProxies: <String>['https://a.example/'],
      downloadProxies: <String>['https://d.example/'],
      rawProxies: <String>['https://r.example/'],
      giteeRepo: '',
    );
    expect(GitHubMirrorConfig.fromJson(disabled.toJson())?.giteeRepo, '');
  });

  test(
    'giteeDownloadUrl builds URL and returns null when disabled or tagless',
    () {
      const config = GitHubMirrorConfig(
        apiProxies: <String>['https://a.example/'],
        downloadProxies: <String>['https://d.example/'],
        rawProxies: <String>['https://r.example/'],
      );
      expect(
        config.giteeDownloadUrl('v0.5.4', 'NEU-Better.apk'),
        'https://gitee.com/yyiln/NEU-Better/releases/download/v0.5.4/NEU-Better.apk',
      );
      expect(
        config.giteeDownloadUrl('v0.5.4+12', 'app.apk'),
        'https://gitee.com/yyiln/NEU-Better/releases/download/v0.5.4%2B12/app.apk',
      );
      expect(config.giteeDownloadUrl(null, 'app.apk'), isNull);
      expect(config.giteeDownloadUrl('', 'app.apk'), isNull);

      const disabled = GitHubMirrorConfig(
        apiProxies: <String>['https://a.example/'],
        downloadProxies: <String>['https://d.example/'],
        rawProxies: <String>['https://r.example/'],
        giteeRepo: '',
      );
      expect(disabled.giteeDownloadUrl('v0.5.4', 'app.apk'), isNull);

      final registry = GitHubMirrorRegistry(initialConfig: config);
      expect(
        registry.giteeDownloadUrl('v0.5.4', 'app.apk'),
        'https://gitee.com/yyiln/NEU-Better/releases/download/v0.5.4/app.apk',
      );
    },
  );
}
