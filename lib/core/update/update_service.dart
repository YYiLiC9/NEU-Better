import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

  bool get hasValidSha256 => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256);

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
  static UpdateManifest? fromRelease(
    Map<String, dynamic> json, {
    List<String>? androidAbis,
  }) {
    final rawTag = json['tag_name'];
    final tag = rawTag is String ? rawTag.trim() : '';
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
        .firstMatch(tag);
    if (match == null) return null;
    final version = '${match.group(1)}.${match.group(2)}.${match.group(3)}';
    final build = int.tryParse(match.group(4) ?? '') ?? 0;

    final raw = json['assets'];

    UpdateAsset? buildAsset(Map<String, dynamic> chosen) {
      if (raw is! List) return null;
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

    UpdateAsset? pick(bool Function(String lowerName) test) {
      if (raw is! List) return null;
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] as String? ?? '').trim();
        if (test(name.toLowerCase())) {
          return buildAsset(Map<String, dynamic>.from(item));
        }
      }
      return null;
    }

    UpdateAsset? pickAndroid() {
      if (raw is! List) return null;
      final candidates = <Map<String, dynamic>>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final name = (map['name'] as String? ?? '').trim();
        final url = map['browser_download_url'] as String? ?? '';
        final size = (map['size'] as num?)?.toInt() ?? 0;
        if (name.toLowerCase().endsWith('.apk') &&
            url.startsWith('https://') &&
            size > 0) {
          candidates.add(map);
        }
      }
      if (candidates.isEmpty) return null;

      Map<String, dynamic>? byAbiToken(String token) {
        for (final item in candidates) {
          final name = (item['name'] as String? ?? '').toLowerCase();
          if (name.contains(token)) return item;
        }
        return null;
      }

      final abis = androidAbis ?? const <String>[];
      if (abis.contains('arm64-v8a')) {
        final arm64 = byAbiToken('arm64-v8a');
        if (arm64 != null) return buildAsset(arm64);
      }
      if (abis.contains('armeabi-v7a') && !abis.contains('arm64-v8a')) {
        final armv7 = byAbiToken('armeabi-v7a');
        if (armv7 != null) return buildAsset(armv7);
      }
      // 回退不含 ABI 标识的通用包（universal APK）。
      const abiTokens = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];
      for (final item in candidates) {
        final name = (item['name'] as String? ?? '').toLowerCase();
        if (!abiTokens.any(name.contains)) return buildAsset(item);
      }
      return buildAsset(candidates.first);
    }

    final assets = <UpdateTarget, UpdateAsset>{};
    final android = pickAndroid();
    if (android != null) assets[UpdateTarget.android] = android;
    final setup = pick((n) => n.startsWith('neu-better') && n.endsWith('.exe'));
    if (setup != null) assets[UpdateTarget.windowsSetup] = setup;
    final portable = pick(
      (n) =>
          n.startsWith('neu-better') && n.endsWith('.zip') && n.contains('win'),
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

  /// 测试专用：覆盖设备 ABI 列表；为 null 时按平台查询。
  @visibleForTesting
  static List<String>? debugAbisOverride;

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
    final abis = target == UpdateTarget.android
        ? await _resolveAndroidAbis()
        : null;
    final urls = _mirrors.apiUrls(updateApiUrl);
    var latest = await _raceRelease(
      urls,
      settleWindow: raceSettleWindow,
      androidAbis: abis,
    );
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

  Future<List<String>> _resolveAndroidAbis() async {
    final override = debugAbisOverride;
    if (override != null) return override;
    if (Platform.isAndroid) {
      try {
        final res = await const MethodChannel('neu_better/updater')
            .invokeMethod<List<dynamic>>('supportedAbis');
        return res?.map((e) => e.toString()).toList() ?? const <String>[];
      } catch (_) {
        return const <String>[];
      }
    }
    return const <String>[];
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
    List<String>? androidAbis,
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
        _fetchRelease(
          url,
          cancelToken: cancelToken,
          androidAbis: androidAbis,
        ).then<void>(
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
    List<String>? androidAbis,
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
      return UpdateManifest.fromRelease(
        Map<String, dynamic>.from(decoded),
        androidAbis: androidAbis,
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) return null;
      debugPrint('[update] manifest unavailable ($url): ${error.message}');
      return null;
    } catch (error) {
      debugPrint('[update] manifest unavailable ($url): $error');
      return null;
    }
  }

  /// 并发拉取真实小片段（最多 1MB）测量各镜像吞吐速度，按实测速度从高到低排序。
  ///
  /// 在 [probeTimeout] 硬超时内完成或收满探测片段的源按吞吐降序排列（速度相近时
  /// TTFB 低者优先）；未被判死但只收到部分字节或超时的候选接在健康源之后；返回
  /// HTML、状态码异常或 `Content-Range`/`Content-Length` 与预期不符的假镜像会被
  /// 剔除。若所有候选都被剔除或未完成，则回退原始候选列表。
  Future<List<String>> rankDownloadSources(
    UpdateAsset asset, {
    List<String>? candidates,
    Duration probeTimeout = const Duration(seconds: 5),
  }) async {
    if (candidates == null) {
      await _mirrors.ensureLoaded();
    }
    final pool = List<String>.from(
      candidates ?? _mirrors.downloadUrls(asset.url),
    );
    if (pool.length <= 1) return pool;

    final probeBytes = asset.size < 1048576 ? asset.size : 1048576;
    final rangeEnd = probeBytes > 0 ? probeBytes - 1 : 0;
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
    final completer = Completer<void>();
    final tokens = <CancelToken>[];
    final healthy = <({String url, double speedBps, int ttfbMs})>[];
    final rejected = <String>{};
    var remaining = pool.length;

    void cancelAllTokens(String reason) {
      for (final token in tokens) {
        if (!token.isCancelled) token.cancel(reason);
      }
    }

    final timer = Timer(probeTimeout, () {
      if (completer.isCompleted) return;
      cancelAllTokens('mirror probe timeout');
      completer.complete();
    });

    Future<void> probeOne(String url) async {
      final token = CancelToken();
      tokens.add(token);
      final sw = Stopwatch()..start();
      StreamSubscription<List<int>>? sub;
      var received = 0;
      var firstByte = false;
      var ttfbMs = 0;
      var streamCompleted = false;
      var rejectedFlag = false;
      var timedOut = false;
      var status = 0;
      final streamDone = Completer<void>();

      void stopStream() {
        final currentSub = sub;
        sub = null;
        if (currentSub != null) {
          unawaited(currentSub.cancel());
        }
        if (!streamDone.isCompleted) streamDone.complete();
      }

      final hardTimer = Timer(probeTimeout, () {
        timedOut = true;
        if (!token.isCancelled) token.cancel('mirror probe hard timeout');
        stopStream();
      });

      try {
        final response = await probeClient.get<ResponseBody>(
          url,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            connectTimeout: probeTimeout,
            receiveTimeout: probeTimeout,
            followRedirects: true,
            maxRedirects: 5,
            headers: {
              'Range': 'bytes=0-$rangeEnd',
              'Accept-Encoding': 'identity',
              'User-Agent': 'NEU-Better-Updater',
            },
            validateStatus: (_) => true,
          ),
        );
        status = response.statusCode ?? 0;
        final body = response.data;
        final contentType =
            (response.headers.value(Headers.contentTypeHeader) ?? '')
                .toLowerCase();
        final contentRange = (response.headers.value('content-range') ?? '')
            .trim()
            .toLowerCase();
        final contentLength = response.headers
            .value(Headers.contentLengthHeader)
            ?.trim();
        var valid = status == 200 || status == 206;
        if (contentType.contains('text/html')) valid = false;
        if (status == 206) {
          final match = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+)$')
              .firstMatch(contentRange);
          final start = match == null ? null : int.tryParse(match.group(1)!);
          final end = match == null ? null : int.tryParse(match.group(2)!);
          final total = match == null ? null : int.tryParse(match.group(3)!);
          if (start == null ||
              start != 0 ||
              end == null ||
              end < start ||
              total != asset.size) {
            valid = false;
          }
        } else if (status == 200 && contentLength != null) {
          if (int.tryParse(contentLength) != asset.size) valid = false;
        }
        if (!valid || body == null) {
          rejectedFlag = true;
          if (!token.isCancelled) token.cancel('invalid probe response');
          return;
        }

        sub = body.stream.listen(
          (chunk) {
            if (!firstByte) {
              firstByte = true;
              ttfbMs = sw.elapsedMilliseconds;
            }
            received += chunk.length;
            if (received >= probeBytes || received >= asset.size) {
              if (!token.isCancelled) token.cancel('probe sample complete');
              stopStream();
            }
          },
          onError: (Object _) {
            if (!streamDone.isCompleted) streamDone.complete();
          },
          onDone: () {
            streamCompleted = true;
            if (!streamDone.isCompleted) streamDone.complete();
          },
        );
        await streamDone.future;
      } on DioException catch (error) {
        if (!CancelToken.isCancel(error) && !timedOut) {
          rejectedFlag = true;
        }
      } catch (_) {
        if (!timedOut) rejectedFlag = true;
      } finally {
        hardTimer.cancel();
        stopStream();
        sw.stop();
        final gotEnough =
            received > 0 &&
            (received >= probeBytes ||
                received >= asset.size ||
                (streamCompleted && status == 200 && received == asset.size));
        if (rejectedFlag) {
          rejected.add(url);
        } else if (gotEnough && status != 0) {
          final elapsedMs = sw.elapsedMicroseconds <= 0
              ? 1.0
              : sw.elapsedMicroseconds / 1000.0;
          healthy.add((
            url: url,
            speedBps: received * 1000.0 / elapsedMs,
            ttfbMs: firstByte ? ttfbMs : sw.elapsedMilliseconds,
          ));
        }
        remaining--;
        if (remaining <= 0 && !completer.isCompleted) {
          completer.complete();
        }
      }
    }

    try {
      for (final url in pool) {
        unawaited(
          probeOne(url).catchError((Object _) {
            // probeOne 内部已捕获异常并清理资源，这里兜底防止未处理异步错误。
          }),
        );
      }

      await completer.future;
    } finally {
      timer.cancel();
      cancelAllTokens('mirror probe done');
      probeClient.close(force: true);
    }

    healthy.sort((a, b) {
      final bySpeed = b.speedBps.compareTo(a.speedBps);
      return bySpeed != 0 ? bySpeed : a.ttfbMs.compareTo(b.ttfbMs);
    });
    final healthyUrls = healthy.map((e) => e.url).toSet();
    final ranked = <String>[
      for (final entry in healthy) entry.url,
      for (final url in pool)
        if (!healthyUrls.contains(url) && !rejected.contains(url)) url,
    ];
    final result = ranked.isEmpty ? pool : ranked;
    debugPrint(
      '[update] throughput ranking (${healthy.length} ok, ${rejected.length} rejected): '
      '${healthy.map((e) => '${e.url}(${(e.speedBps / 1024).toStringAsFixed(1)}KB/s, ttfb=${e.ttfbMs}ms)').join(', ')}',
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
