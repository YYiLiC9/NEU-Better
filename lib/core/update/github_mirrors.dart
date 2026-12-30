// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../storage/account_scope.dart';

/// GitHub 国内加速镜像清单配置。
///
/// 所有前缀都必须是纯 HTTPS origin/path，不包含 userInfo、query、fragment 或空白字符，
/// 并统一归一化为以 `/` 结尾。
@immutable
class GitHubMirrorConfig {
  const GitHubMirrorConfig({
    this.version = 1,
    required this.apiProxies,
    required this.downloadProxies,
    required this.rawProxies,
    this.giteeRepo = 'yyiln/NEU-Better',
  });

  static const int maxEntriesPerList = 12;

  static const GitHubMirrorConfig defaults = GitHubMirrorConfig(
    version: 1,
    apiProxies: <String>[
      'https://gh-proxy.org/',
      'https://gh-proxy.com/',
      'https://hk.gh-proxy.com/',
      'https://edgeone.gh-proxy.com/',
      'https://tvv.tw/',
    ],
    downloadProxies: <String>[
      'https://gh-proxy.com/',
      'https://gh-proxy.org/',
      'https://hk.gh-proxy.com/',
      'https://edgeone.gh-proxy.com/',
      'https://tvv.tw/',
      'https://ghproxy.net/',
    ],
    rawProxies: <String>[
      'https://gh-proxy.com/',
      'https://gh-proxy.org/',
      'https://hk.gh-proxy.com/',
      'https://edgeone.gh-proxy.com/',
      'https://tvv.tw/',
      'https://ghproxy.net/',
    ],
    giteeRepo: 'yyiln/NEU-Better',
  );

  final int version;
  final List<String> apiProxies;
  final List<String> downloadProxies;
  final List<String> rawProxies;
  final String giteeRepo;

  static final RegExp _whitespace = RegExp(r'\s');
  static final RegExp _giteeRepoPattern = RegExp(
    r'^[A-Za-z0-9_-]+/[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$',
  );

  /// 校验并归一化镜像前缀；不合法返回 `null`。
  static String? normalizePrefix(Object? raw) {
    if (raw is! String) return null;
    if (raw.isEmpty || _whitespace.hasMatch(raw)) return null;
    if (raw.contains('?') || raw.contains('#') || raw.contains('@')) {
      return null;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return raw.endsWith('/') ? raw : '$raw/';
  }

  /// 校验 Gitee 镜像仓库 `owner/repo`；空字符串表示显式关闭，非法值返回 `null`。
  static String? normalizeGiteeRepo(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length > 200 ||
        _whitespace.hasMatch(trimmed) ||
        trimmed.contains('..') ||
        !_giteeRepoPattern.hasMatch(trimmed)) {
      return null;
    }
    return trimmed;
  }

  /// 拼接 Gitee Release 附件下载地址；未配置仓库或缺少 tag 时返回 `null`。
  String? giteeDownloadUrl(String? tagName, String fileName) {
    if (giteeRepo.isEmpty || tagName == null || tagName.isEmpty) return null;
    return 'https://gitee.com/$giteeRepo/releases/download/'
        '${Uri.encodeComponent(tagName)}/${Uri.encodeComponent(fileName)}';
  }

  /// 解析远端或缓存的镜像 JSON。
  ///
  /// 至少需要在一个列表中解析出合法的 HTTPS 前缀，否则返回 `null` 以拒绝无效配置。
  /// [mergeDefaults] 为 true 时，会把内置镜像追加在远端合法条目之后并去重，
  /// 防止部分字段缺失导致可用镜像丢失。
  static GitHubMirrorConfig? fromJson(
    Object? raw, {
    bool mergeDefaults = true,
  }) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final rawVersion = map['version'];
    final version = rawVersion is int && rawVersion > 0 ? rawVersion : 1;

    var validRemoteCount = 0;

    List<String> parseList(Object? value, List<String> fallback) {
      final seen = <String>{};
      final result = <String>[];
      if (value is List) {
        for (final item in value) {
          final normalized = normalizePrefix(item);
          if (normalized == null || !seen.add(normalized)) continue;
          result.add(normalized);
          validRemoteCount++;
          if (result.length >= maxEntriesPerList) break;
        }
      }
      if (mergeDefaults) {
        for (final item in fallback) {
          if (result.length >= maxEntriesPerList) break;
          if (seen.add(item)) result.add(item);
        }
      }
      return List<String>.unmodifiable(result);
    }

    final apiProxies = parseList(map['apiProxies'], defaults.apiProxies);
    final downloadProxies = parseList(
      map['downloadProxies'],
      defaults.downloadProxies,
    );
    final rawProxies = parseList(map['rawProxies'], defaults.rawProxies);

    if (validRemoteCount == 0) return null;

    final giteeRepo = map.containsKey('giteeRepo')
        ? (normalizeGiteeRepo(map['giteeRepo']) ?? defaults.giteeRepo)
        : defaults.giteeRepo;

    return GitHubMirrorConfig(
      version: version,
      apiProxies: apiProxies,
      downloadProxies: downloadProxies,
      rawProxies: rawProxies,
      giteeRepo: giteeRepo,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': version,
    'apiProxies': apiProxies,
    'downloadProxies': downloadProxies,
    'rawProxies': rawProxies,
    'giteeRepo': giteeRepo,
  };
}

/// 负责加载、缓存、热更新以及拼接 GitHub 国内加速镜像 URL。
class GitHubMirrorRegistry {
  GitHubMirrorRegistry({
    Dio? dio,
    List<File>? cacheCandidates,
    GitHubMirrorConfig initialConfig = GitHubMirrorConfig.defaults,
    DateTime Function()? now,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 6),
               receiveTimeout: const Duration(seconds: 6),
               responseType: ResponseType.plain,
               headers: const {'User-Agent': 'NEU-Better-Updater'},
             ),
           ),
       _cacheCandidates = cacheCandidates,
       _config = initialConfig,
       _now = now ?? DateTime.now;

  static const String mirrorsRawUrl =
      'https://raw.githubusercontent.com/YYiLiC9/NEU-Better/master/mirrors.json';

  static const Duration refreshInterval = Duration(hours: 6);

  static final GitHubMirrorRegistry instance = GitHubMirrorRegistry();

  final Dio _dio;
  final List<File>? _cacheCandidates;
  final DateTime Function() _now;

  GitHubMirrorConfig _config;
  DateTime? _lastRefreshAt;
  bool _loaded = false;
  Future<void>? _loadTask;
  Future<bool>? _refreshTask;

  GitHubMirrorConfig get config => _config;
  DateTime? get lastRefreshAt => _lastRefreshAt;

  List<File> get _cacheFiles =>
      _cacheCandidates ?? AccountScope.legacyFiles('update_mirrors.json');

  /// 从本地缓存加载镜像配置（只执行一次，失败静默保持当前配置）。
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadTask ??= _loadFromCache().whenComplete(() {
      _loaded = true;
      _loadTask = null;
    });
  }

  Future<void> _loadFromCache() async {
    for (final file in _cacheFiles) {
      try {
        if (!await file.exists()) continue;
        final text = await file.readAsString();
        if (text.isEmpty) continue;
        final decoded = jsonDecode(text);
        if (decoded is! Map) continue;
        final map = Map<String, dynamic>.from(decoded);
        final configRaw = map['config'] ?? map;
        final parsed = GitHubMirrorConfig.fromJson(configRaw);
        if (parsed == null) continue;
        _config = parsed;
        final fetchedAtMs = map['fetchedAtMs'];
        if (fetchedAtMs is int && fetchedAtMs > 0) {
          _lastRefreshAt = DateTime.fromMillisecondsSinceEpoch(fetchedAtMs);
        }
        return;
      } catch (error) {
        debugPrint('[mirrors] cache read failed at ${file.path}: $error');
      }
    }
  }

  Future<void> _saveToCache(
    GitHubMirrorConfig config,
    DateTime fetchedAt,
  ) async {
    final payload = jsonEncode(<String, dynamic>{
      'fetchedAtMs': fetchedAt.millisecondsSinceEpoch,
      'config': config.toJson(),
    });
    for (final file in _cacheFiles) {
      try {
        await AccountScope.writeStringAtomic(file, payload);
        return;
      } catch (error) {
        debugPrint('[mirrors] cache write failed at ${file.path}: $error');
      }
    }
  }

  /// 竞速拉取远端 `mirrors.json` 并持久化到缓存。
  ///
  /// 默认 6 小时内不重复拉取；[force] 为 true 时忽略节流。
  Future<bool> refresh({bool force = false}) {
    final pending = _refreshTask;
    if (pending != null) return pending;
    if (!force && _lastRefreshAt != null) {
      final elapsed = _now().difference(_lastRefreshAt!);
      if (!elapsed.isNegative && elapsed < refreshInterval) {
        return Future<bool>.value(false);
      }
    }
    return _refreshTask = _doRefresh().whenComplete(() {
      _refreshTask = null;
    });
  }

  Future<bool> _doRefresh() async {
    final candidates = rawUrls(mirrorsRawUrl);
    final cancelToken = CancelToken();
    final completer = Completer<GitHubMirrorConfig?>();
    var remaining = candidates.length;
    if (remaining == 0) return false;

    for (final url in candidates) {
      unawaited(
        _fetchConfig(url, cancelToken: cancelToken).then((parsed) {
          if (parsed != null && !completer.isCompleted) {
            if (!cancelToken.isCancelled) {
              cancelToken.cancel('faster mirror succeeded');
            }
            completer.complete(parsed);
            return;
          }
          remaining--;
          if (remaining <= 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        }),
      );
    }

    final latest = await completer.future;
    if (latest == null) return false;
    final fetchedAt = _now();
    _config = latest;
    _lastRefreshAt = fetchedAt;
    await _saveToCache(latest, fetchedAt);
    debugPrint(
      '[mirrors] refreshed from remote: api=${latest.apiProxies.length} '
      'dl=${latest.downloadProxies.length} raw=${latest.rawProxies.length}',
    );
    return true;
  }

  Future<GitHubMirrorConfig?> _fetchConfig(
    String url, {
    required CancelToken cancelToken,
  }) async {
    try {
      final response = await _dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'User-Agent': 'NEU-Better-Updater'},
        ),
      );
      if (response.statusCode != 200) return null;
      final body = response.data;
      if (body == null || body.isEmpty) return null;
      final decoded = jsonDecode(body);
      return GitHubMirrorConfig.fromJson(decoded);
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) return null;
      debugPrint('[mirrors] refresh failed ($url): ${error.message}');
      return null;
    } catch (error) {
      debugPrint('[mirrors] refresh parse failed ($url): $error');
      return null;
    }
  }

  List<String> _buildUrls(List<String> prefixes, String rawUrl) {
    final seen = <String>{};
    final result = <String>[];
    for (final prefix in prefixes) {
      final candidate = '$prefix$rawUrl';
      if (seen.add(candidate)) result.add(candidate);
    }
    if (seen.add(rawUrl)) result.add(rawUrl);
    return result;
  }

  /// 生成 API 候选列表：国内镜像优先，GitHub 直连兜底。
  List<String> apiUrls(String rawApiUrl) =>
      _buildUrls(_config.apiProxies, rawApiUrl);

  /// 生成发布包下载候选列表：国内镜像优先，GitHub 直连兜底。
  List<String> downloadUrls(String rawUrl) =>
      _buildUrls(_config.downloadProxies, rawUrl);

  /// 生成 raw 文件候选列表：国内镜像优先，GitHub 直连兜底。
  List<String> rawUrls(String rawUrl) => _buildUrls(_config.rawProxies, rawUrl);

  /// 拼接 Gitee Release 附件下载地址，委托当前配置。
  String? giteeDownloadUrl(String? tagName, String fileName) =>
      _config.giteeDownloadUrl(tagName, fileName);
}
