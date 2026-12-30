import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/digests/sha256.dart';

import 'github_mirrors.dart';

enum UpdateTarget { windowsSetup, windowsPortable, android }

const updateRepository = 'YYiLiC9/NEU-Better';
const updateReleasePage = 'https://github.com/$updateRepository/releases';
const updateApiUrl =
    'https://api.github.com/repos/$updateRepository/releases/latest';

final class UpdateAsset {
  const UpdateAsset(
    this.name,
    this.url,
    this.size,
    this.sha256, {
    this.sha256Url,
  });

  final String name;
  final String url;
  final int size;
  final String sha256;
  final String? sha256Url;

  /// 从 GitHub Release 下载地址中解析原始 tag（如 `v0.5.4+12`）。
  String? get releaseTag {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final segments = uri.pathSegments;
    for (var i = 0; i + 2 < segments.length; i++) {
      if (segments[i] == 'releases' && segments[i + 1] == 'download') {
        final tag = Uri.decodeComponent(segments[i + 2]);
        if (tag.isNotEmpty) return tag;
      }
    }
    return null;
  }

  bool get hasValidSha256 =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256);

  Future<bool> verifies(File file) async {
    if (!hasValidSha256) return false;
    try {
      if (!await file.exists() || await file.length() != size) return false;
      if (size < 4) return false;
      final raf = await file.open();
      try {
        final head = await raf.read(2);
        if (head.length < 2) return false;
        final lower = name.toLowerCase();
        if (lower.endsWith('.exe') && !(head[0] == 0x4D && head[1] == 0x5A)) {
          return false;
        }
        if ((lower.endsWith('.zip') || lower.endsWith('.apk')) &&
            !(head[0] == 0x50 && head[1] == 0x4B)) {
          return false;
        }
        await raf.setPosition(0);
        final digest = SHA256Digest();
        while (true) {
          final chunk = await raf.read(256 * 1024);
          if (chunk.isEmpty) break;
          digest.update(chunk, 0, chunk.length);
        }
        final bytes = Uint8List(digest.digestSize);
        digest.doFinal(bytes, 0);
        final hex = bytes
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join();
        if (hex != sha256.toLowerCase()) return false;
        return true;
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return false;
    }
  }
}

bool isOfficialReleaseUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
    return false;
  }
  return uri.pathSegments.contains('releases') &&
      uri.pathSegments.contains('download');
}

final class UpdateManifest {
  const UpdateManifest(
    this.version,
    this.androidBuild,
    this.notes,
    this.assets, {
    this.tag,
  });

  final String version;
  final int androidBuild;
  final String notes;
  final Map<UpdateTarget, UpdateAsset> assets;
  final String? tag;

  String get tagName => tag != null && tag!.isNotEmpty ? tag! : 'v$version';
  String get pageUrl =>
      '$updateReleasePage/tag/${Uri.encodeComponent(tagName)}';

  /// 从 GitHub Releases API 的 JSON 解析最新正式版信息。
  static UpdateManifest? fromRelease(Map<String, dynamic> json) {
    final rawTag = json['tag_name'];
    final tag = rawTag is String ? rawTag.trim() : '';
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
        .firstMatch(tag);
    if (match == null) return null;
    final version = '${match.group(1)}.${match.group(2)}.${match.group(3)}';
    final build = int.tryParse(match.group(4) ?? '') ?? 0;

    UpdateAsset? pick(bool Function(String lowerName) test) {
      final raw = json['assets'];
      if (raw is! List) return null;
      Map<String, dynamic>? chosen;
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] as String? ?? '').trim();
        if (test(name.toLowerCase())) {
          chosen = Map<String, dynamic>.from(item);
          break;
        }
      }
      if (chosen == null) return null;
      final name = chosen['name'] as String;
      final url = chosen['browser_download_url'] as String? ?? '';
      final size = (chosen['size'] as num?)?.toInt() ?? 0;
      if (!isOfficialReleaseUrl(url) || size <= 0) return null;
      final digest = (chosen['digest'] as String? ?? '').trim().toLowerCase();
      final sha = digest.startsWith('sha256:') ? digest.substring(7) : '';
      String? sha256Url;
      final sidecarName = '${name.toLowerCase()}.sha256';
      for (final item in raw) {
        if (item is! Map) continue;
        final itemName = (item['name'] as String? ?? '').trim().toLowerCase();
        final itemUrl = item['browser_download_url'] as String? ?? '';
        if (itemName == sidecarName && isOfficialReleaseUrl(itemUrl)) {
          sha256Url = itemUrl;
          break;
        }
      }
      return UpdateAsset(name, url, size, sha, sha256Url: sha256Url);
    }

    final assets = <UpdateTarget, UpdateAsset>{};
    final android = pick((n) => n.endsWith('.apk'));
    if (android != null) assets[UpdateTarget.android] = android;
    final setup = pick((n) => n.startsWith('neu-better') && n.endsWith('.exe'));
    if (setup != null) assets[UpdateTarget.windowsSetup] = setup;
    final portable = pick(
      (n) => n.startsWith('neu-better') && n.endsWith('.zip') && n.contains('win'),
    );
    if (portable != null) assets[UpdateTarget.windowsPortable] = portable;

    return UpdateManifest(
      version,
      build > 0 ? build : 0,
      (json['body'] as String? ?? '').trim(),
      assets,
      tag: tag.isNotEmpty ? tag : null,
    );
  }
}

enum UpdateCheckStatus { available, upToDate, noPackage, failed }

typedef UpdateCheck = ({UpdateCheckStatus status, UpdateManifest? manifest});

class UpdateService {
  UpdateService({
    Dio? dio,
    GitHubMirrorRegistry? mirrors,
    bool? refreshMirrors,
    this.raceSettleWindow = const Duration(milliseconds: 600),
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 8),
               receiveTimeout: const Duration(seconds: 12),
               headers: {
                 'Accept': 'application/vnd.github+json',
                 'User-Agent': 'NEU-Better-Updater',
               },
             ),
           ),
       _mirrors = mirrors ?? GitHubMirrorRegistry.instance,
       _refreshMirrors = refreshMirrors ?? (dio == null);

  final Dio _dio;
  final GitHubMirrorRegistry _mirrors;
  final bool _refreshMirrors;
  final Duration raceSettleWindow;

  static const currentVersion = String.fromEnvironment(
    'FLUTTER_BUILD_NAME',
    defaultValue: '0.0.0',
  );
  static const currentAndroidBuild = int.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
    defaultValue: 0,
  );

  /// 先比较 `X.Y.Z` 版本名，相等且双方构建号均大于 0 时再比较构建号。
  static int compareBuildVersions(
    String versionA,
    int buildA,
    String versionB,
    int buildB,
  ) {
    final byName = compareVersions(versionA, versionB);
    if (byName != 0) return byName;
    if (buildA > 0 && buildB > 0) return buildA.compareTo(buildB);
    return 0;
  }

  static List<String> downloadSources(String url) =>
      GitHubMirrorRegistry.instance.downloadUrls(url);

  /// 严格按当前安装方式选包；便携包与安装器不能交叉覆盖安装目录。
  static UpdateAsset? assetFor(UpdateManifest manifest, UpdateTarget target) =>
      manifest.assets[target];

  Future<UpdateCheck> check(UpdateTarget target) async {
    await _mirrors.ensureLoaded();
    if (_refreshMirrors) {
      unawaited(_mirrors.refresh());
    }
    final urls = _mirrors.apiUrls(updateApiUrl);
    var latest = await _raceRelease(urls, settleWindow: raceSettleWindow);
    if (latest == null) {
      return (status: UpdateCheckStatus.failed, manifest: null);
    }
    latest = await _backfillSha256(latest, target);
    if (compareBuildVersions(
          latest.version,
          latest.androidBuild,
          currentVersion,
          currentAndroidBuild,
        ) <=
        0) {
      return (status: UpdateCheckStatus.upToDate, manifest: null);
    }
    final selected = assetFor(latest, target);
    if (selected == null) {
      return (status: UpdateCheckStatus.noPackage, manifest: latest);
    }
    if (!selected.hasValidSha256) {
      return (status: UpdateCheckStatus.failed, manifest: latest);
    }
    return (status: UpdateCheckStatus.available, manifest: latest);
  }

  Future<List<String>> orderedAndroidDownloadSources(UpdateAsset asset) async {
    await _mirrors.ensureLoaded();
    final isApk = asset.name.toLowerCase().endsWith('.apk');
    final gitee = isApk
        ? _mirrors.config.giteeDownloadUrl(asset.releaseTag, asset.name)
        : null;
    final seen = <String>{};
    final result = <String>[];
    for (final url in <String>[?gitee, asset.url]) {
      if (seen.add(url)) result.add(url);
    }
    return result;
  }

  Future<UpdateManifest> _backfillSha256(
    UpdateManifest manifest,
    UpdateTarget target,
  ) async {
    final asset = manifest.assets[target];
    if (asset == null || asset.hasValidSha256) return manifest;
    final shaUrl = asset.sha256Url;
    if (shaUrl == null || shaUrl.isEmpty) return manifest;
    final fetchedSha = await _fetchSha256(shaUrl);
    if (fetchedSha == null) return manifest;
    final updatedAssets = Map<UpdateTarget, UpdateAsset>.from(manifest.assets)
      ..[target] = UpdateAsset(
        asset.name,
        asset.url,
        asset.size,
        fetchedSha,
        sha256Url: shaUrl,
      );
    return UpdateManifest(
      manifest.version,
      manifest.androidBuild,
      manifest.notes,
      updatedAssets,
      tag: manifest.tag,
    );
  }

  Future<String?> _fetchSha256(String url) async {
    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      if (response.statusCode != 200 || response.data == null) return null;
      final data = response.data;
      final text = data is String ? data : data.toString();
      final match = RegExp(r'\b[0-9a-fA-F]{64}\b').firstMatch(text);
      return match?.group(0)?.toLowerCase();
    } catch (_) {
      return null;
    }
  }

  Future<UpdateManifest?> _raceRelease(
    List<String> urls, {
    Duration settleWindow = const Duration(milliseconds: 600),
  }) async {
    if (urls.isEmpty) return null;
    final cancelToken = CancelToken();
    final completer = Completer<UpdateManifest?>();
    final results = <UpdateManifest>[];
    Timer? settleTimer;
    var remaining = urls.length;

    void finish() {
      if (completer.isCompleted) return;
      settleTimer?.cancel();
      settleTimer = null;
      UpdateManifest? best;
      for (final candidate in results) {
        if (best == null ||
            compareBuildVersions(
                  candidate.version,
                  candidate.androidBuild,
                  best.version,
                  best.androidBuild,
                ) >
                0) {
          best = candidate;
        }
      }
      completer.complete(best);
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('update race settled');
      }
    }

    for (final url in urls) {
      unawaited(
        _fetchRelease(url, cancelToken: cancelToken).then<void>(
          (manifest) {
            if (completer.isCompleted) return;
            if (manifest != null) {
              debugPrint('[update] manifest hit: $url -> v${manifest.version}');
              results.add(manifest);
              settleTimer ??= Timer(settleWindow, finish);
            }
            remaining--;
            if (remaining <= 0) {
              finish();
            }
          },
          onError: (Object _) {
            if (completer.isCompleted) return;
            remaining--;
            if (remaining <= 0) {
              finish();
            }
          },
        ),
      );
    }

    try {
      return await completer.future;
    } finally {
      settleTimer?.cancel();
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('update race done');
      }
    }
  }

  Future<UpdateManifest?> _fetchRelease(
    String url, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        url,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.plain),
      );
      final data = response.data;
      if (response.statusCode != 200 || data == null) return null;
      Object? decoded = data;
      if (data is String) {
        if (data.trim().isEmpty) return null;
        try {
          decoded = jsonDecode(data);
        } on FormatException {
          return null;
        }
      }
      if (decoded is! Map) return null;
      return UpdateManifest.fromRelease(Map<String, dynamic>.from(decoded));
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) return null;
      debugPrint('[update] manifest unavailable ($url): ${error.message}');
      return null;
    } catch (error) {
      debugPrint('[update] manifest unavailable ($url): $error');
      return null;
    }
  }

  /// 通过轻量 `Range: bytes=0-0` 并发探测镜像可用性与响应延迟，返回优选顺序。
  ///
  /// 至少 2 个镜像通过校验（或达到 [probeTimeout]）后提前收敛，并剔除返回 HTML
  /// 或长度/范围异常的假镜像；若所有候选都被判定无效，则回退原始候选列表。
  Future<List<String>> rankDownloadSources(
    UpdateAsset asset, {
    List<String>? candidates,
    Duration probeTimeout = const Duration(milliseconds: 2500),
  }) async {
    if (candidates == null) {
      await _mirrors.ensureLoaded();
    }
    final pool = List<String>.from(
      candidates ?? _mirrors.downloadUrls(asset.url),
    );
    if (pool.length <= 1) return pool;

    final probeClient = Dio(
      BaseOptions(
        connectTimeout: probeTimeout,
        receiveTimeout: probeTimeout,
        sendTimeout: probeTimeout,
        followRedirects: true,
        maxRedirects: 5,
        headers: const {'User-Agent': 'NEU-Better-Updater'},
        validateStatus: (_) => true,
      ),
    );
    final cancelToken = CancelToken();
    final completer = Completer<void>();
    final healthy = <({String url, int elapsedMs})>[];
    final rejected = <String>{};
    var remaining = pool.length;
    final overall = Stopwatch()..start();

    void finishIfReady() {
      if (completer.isCompleted) return;
      final convergedEarly =
          healthy.length >= 2 && overall.elapsed <= probeTimeout;
      if (convergedEarly || remaining <= 0) {
        completer.complete();
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('mirror ranking complete');
        }
      }
    }

    final timer = Timer(probeTimeout, () {
      if (!completer.isCompleted) {
        completer.complete();
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('mirror probe timeout');
        }
      }
    });

    try {
      for (final url in pool) {
        unawaited(() async {
          final sw = Stopwatch()..start();
          try {
            final response = await probeClient.get<ResponseBody>(
              url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.stream,
                headers: const {
                  'Range': 'bytes=0-0',
                  'Accept-Encoding': 'identity',
                  'User-Agent': 'NEU-Better-Updater',
                },
              ),
            );
            final body = response.data;
            final status = response.statusCode;
            final contentType =
                (response.headers.value(Headers.contentTypeHeader) ?? '')
                    .toLowerCase();
            final contentRange = (response.headers.value('content-range') ?? '')
                .trim()
                .toLowerCase();
            final contentLength = response.headers
                .value(Headers.contentLengthHeader)
                ?.trim();
            final isHtml = contentType.contains('text/html');
            final valid206 =
                status == 206 &&
                !isHtml &&
                contentRange == 'bytes 0-0/${asset.size}';
            final valid200 =
                status == 200 && !isHtml && contentLength == '${asset.size}';
            if (body != null) {
              await body.stream.listen(null).cancel();
            }
            if (valid206 || valid200) {
              healthy.add((url: url, elapsedMs: sw.elapsedMilliseconds));
            } else {
              rejected.add(url);
            }
          } on DioException catch (error) {
            if (!CancelToken.isCancel(error)) {
              rejected.add(url);
            }
          } catch (_) {
            rejected.add(url);
          } finally {
            remaining--;
            finishIfReady();
          }
        }());
      }

      await completer.future;
    } finally {
      timer.cancel();
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('mirror probe done');
      }
      probeClient.close(force: true);
    }

    healthy.sort((a, b) => a.elapsedMs.compareTo(b.elapsedMs));
    final healthyUrls = healthy.map((e) => e.url).toSet();
    final ranked = <String>[
      for (final entry in healthy) entry.url,
      for (final url in pool)
        if (!healthyUrls.contains(url) && !rejected.contains(url)) url,
    ];
    final result = ranked.isEmpty ? pool : ranked;
    debugPrint(
      '[update] mirror ranking (${healthy.length} ok, ${rejected.length} rejected): '
      '${healthy.map((e) => '${e.url}(${e.elapsedMs}ms)').join(', ')}',
    );
    return result;
  }

  @visibleForTesting
  static String? debugWindowsDownloadDirectory;

  static Directory windowsDownloadDirectory() => Directory(
    debugWindowsDownloadDirectory ??
        '${Directory.systemTemp.path}${Platform.pathSeparator}neu_better_updates',
  );

  /// 下载并校验安装包到 [target]。已存在的完整包直接复用；半包支持跨镜像源
  /// 断点续传，最终必须校验大小与 SHA-256 通过。
  Future<void> download(
    UpdateAsset asset,
    File target, {
    void Function(int received, int total)? onProgress,
    List<String>? sources,
  }) async {
    if (!asset.hasValidSha256) {
      throw StateError('更新包缺少有效的 SHA-256 校验值，已拒绝下载');
    }
    await target.parent.create(recursive: true);
    if (await asset.verifies(target)) return;
    if (await target.exists()) await target.delete();
    final part = File('${target.path}.part');
    Object? lastError;
    final candidates = sources ?? await rankDownloadSources(asset);
    for (final url in candidates) {
      try {
        debugPrint('[update] downloading from: $url');
        if (await part.exists() && await part.length() > asset.size) {
          await part.delete();
        }
        if (!await asset.verifies(part)) {
          await _downloadPart(asset, url, part, onProgress);
        }
        if (await asset.verifies(part)) {
          await part.rename(target.path);
          return;
        }
        if (await part.exists()) await part.delete();
        throw const FormatException('更新包未下载完整或摘要不匹配');
      } catch (error) {
        lastError = error;
      }
    }
    throw StateError('更新包下载失败：$lastError');
  }

  Future<void> _downloadPart(
    UpdateAsset asset,
    String url,
    File part,
    void Function(int, int)? onProgress,
  ) async {
    var offset = await part.exists() ? await part.length() : 0;
    if (offset >= asset.size) offset = 0;
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 45),
        headers: const {'User-Agent': 'NEU-Better-Updater'},
      ),
    );
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final response = await client.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'Accept-Encoding': 'identity',
              'User-Agent': 'NEU-Better-Updater',
              if (offset > 0) 'Range': 'bytes=$offset-',
            },
            validateStatus: (status) =>
                status == 200 || status == 206 || status == 416,
          ),
        );
        final body = response.data!;
        final range = response.headers.value('content-range');
        final status = response.statusCode;
        final badRange =
            status == 206 &&
            (offset == 0 ||
                range != 'bytes $offset-${asset.size - 1}/${asset.size}');
        if (status == 416 || badRange || (status != 200 && status != 206)) {
          await body.stream.listen(null).cancel();
          if (offset == 0) throw const FormatException('服务器返回错误的下载范围');
          offset = 0;
          if (await part.exists()) await part.delete();
          continue;
        }
        if (status == 200) offset = 0;
        final length = int.tryParse(
          response.headers.value('content-length') ?? '',
        );
        if (length != null && length != asset.size - offset) {
          await body.stream.listen(null).cancel();
          if (await part.exists()) await part.delete();
          throw const FormatException('服务器返回错误的更新包大小');
        }
        var invalid = false;
        final file = await part.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
        try {
          var received = offset;
          await for (final chunk in body.stream) {
            if (received + chunk.length > asset.size) {
              invalid = true;
              throw const FormatException('更新包超出预期大小');
            }
            await file.writeFrom(chunk);
            received += chunk.length;
            onProgress?.call(received, asset.size);
          }
        } finally {
          await file.close();
          if (invalid && await part.exists()) await part.delete();
        }
        return;
      }
      throw const FormatException('无法恢复断点下载');
    } finally {
      client.close(force: true);
    }
  }
}

int compareVersions(String a, String b) {
  final pa = _versionParts(a);
  final pb = _versionParts(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

List<int> _versionParts(String version) {
  final core = version
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'^v'), '')
      .split(RegExp(r'[+-]'))
      .first;
  return core.split('.').map((part) => int.tryParse(part) ?? 0).toList();
}
