import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/digests/sha256.dart';

enum UpdateTarget { windowsSetup, windowsPortable, android }

const updateRepository = 'YYiLiC9/NEU-Better';
const updateReleasePage = 'https://github.com/$updateRepository/releases';
const updateApiUrl =
    'https://api.github.com/repos/$updateRepository/releases/latest';

final class UpdateAsset {
  const UpdateAsset(this.name, this.url, this.size, this.sha256);

  final String name;
  final String url;
  final int size;
  final String sha256;

  Future<bool> verifies(File file) async {
    try {
      if (!await file.exists() || await file.length() != size) return false;
      if (size < 4) return false;
      final raf = await file.open();
      try {
        final head = await raf.read(2);
        if (head.length < 2) return false;
        final lower = name.toLowerCase();
        if (lower.endsWith('.exe') &&
            !(head[0] == 0x4D && head[1] == 0x5A)) {
          return false;
        }
        if ((lower.endsWith('.zip') || lower.endsWith('.apk')) &&
            !(head[0] == 0x50 && head[1] == 0x4B)) {
          return false;
        }
        if (sha256.isNotEmpty) {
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
        }
        return true;
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return false;
    }
  }
}

final class UpdateManifest {
  const UpdateManifest(this.version, this.androidBuild, this.notes, this.assets);

  final String version;
  final int androidBuild;
  final String notes;
  final Map<UpdateTarget, UpdateAsset> assets;

  String get tagName => 'v$version';
  String get pageUrl => '$updateReleasePage/tag/$tagName';

  /// 从 GitHub Releases API 的 JSON 解析最新正式版信息。
  static UpdateManifest? fromRelease(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String? ?? '').trim();
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$').firstMatch(tag);
    if (match == null) return null;
    final version =
        '${match.group(1)}.${match.group(2)}.${match.group(3)}';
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
      if (url.isEmpty || !url.startsWith('https://') || size <= 0) return null;
      final digest = (chosen['digest'] as String? ?? '').trim().toLowerCase();
      final sha = digest.startsWith('sha256:') ? digest.substring(7) : '';
      return UpdateAsset(name, url, size, sha);
    }

    final assets = <UpdateTarget, UpdateAsset>{};
    final android = pick((n) => n.endsWith('.apk'));
    if (android != null) assets[UpdateTarget.android] = android;
    final setup = pick((n) => n.endsWith('.exe'));
    if (setup != null) assets[UpdateTarget.windowsSetup] = setup;
    final portable = pick(
      (n) => n.endsWith('.zip') && n.contains('win'),
    );
    if (portable != null) assets[UpdateTarget.windowsPortable] = portable;

    return UpdateManifest(
      version,
      build > 0 ? build : 0,
      (json['body'] as String? ?? '').trim(),
      assets,
    );
  }
}

enum UpdateCheckStatus { available, upToDate, noPackage, failed }

typedef UpdateCheck = ({UpdateCheckStatus status, UpdateManifest? manifest});

class UpdateService {
  UpdateService({Dio? dio})
    : _dio =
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
          );

  final Dio _dio;

  static const currentVersion = String.fromEnvironment(
    'FLUTTER_BUILD_NAME',
    defaultValue: '0.0.0',
  );
  static const currentAndroidBuild = int.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
    defaultValue: 0,
  );

  static List<String> downloadSources(String url) => [
    url,
    'https://gh-proxy.com/$url',
  ];

  /// 按当前安装方式选包；Windows 缺少对应包时自动回退另一种可用包。
  static UpdateAsset? assetFor(
    UpdateManifest manifest,
    UpdateTarget target,
  ) {
    final preferred = manifest.assets[target];
    if (preferred != null) return preferred;
    if (target != UpdateTarget.android) {
      return manifest.assets[UpdateTarget.windowsPortable] ??
          manifest.assets[UpdateTarget.windowsSetup];
    }
    return null;
  }

  Future<UpdateCheck> check(UpdateTarget target) async {
    final candidates = [
      updateApiUrl,
      'https://gh-proxy.com/$updateApiUrl',
    ];
    final results = await Future.wait(
      candidates.map(_fetchRelease),
    );
    UpdateManifest? latest;
    for (final item in results) {
      if (item == null) continue;
      // 只要从 GitHub API（或官方镜像透传的 API）拿到信息；取其中版本较新的。
      if (latest == null ||
          compareVersions(item.version, latest.version) > 0) {
        latest = item;
      }
    }
    if (latest == null) {
      return (status: UpdateCheckStatus.failed, manifest: null);
    }
    if (compareVersions(latest.version, currentVersion) <= 0) {
      return (status: UpdateCheckStatus.upToDate, manifest: null);
    }
    return (
      status: assetFor(latest, target) != null
          ? UpdateCheckStatus.available
          : UpdateCheckStatus.noPackage,
      manifest: latest,
    );
  }

  Future<UpdateManifest?> _fetchRelease(String url) async {
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain),
      );
      final data = response.data;
      if (response.statusCode != 200 || data == null || data.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(data);
      if (decoded is! Map) return null;
      return UpdateManifest.fromRelease(Map<String, dynamic>.from(decoded));
    } catch (error) {
      debugPrint('[update] manifest unavailable: $error');
      return null;
    }
  }

  static Directory windowsDownloadDirectory() => Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}neu_better_updates',
  );

  /// 下载并校验安装包到 [target]。已存在的完整包直接复用；半包支持跨镜像源
  /// 断点续传，最终校验大小与 SHA-256（若来源提供）。
  Future<void> download(
    UpdateAsset asset,
    File target, {
    void Function(int received, int total)? onProgress,
    List<String>? sources,
  }) async {
    await target.parent.create(recursive: true);
    if (await asset.verifies(target)) return;
    if (await target.exists()) await target.delete();
    final part = File('${target.path}.part');
    Object? lastError;
    for (final url in sources ?? downloadSources(asset.url)) {
      try {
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
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 45),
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
