import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart' show RSAPublicKey;

import 'update_manifest.dart';

enum UpdateCheckStatus { available, upToDate, noPackage, failed }

typedef UpdateCheck = ({UpdateCheckStatus status, UpdateManifest? manifest});

class UpdateService {
  UpdateService({Dio? dio, RSAPublicKey? releaseKey})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
            ),
          ),
      _releaseKey = releaseKey ?? UpdateManifest.releaseKey;

  final Dio _dio;
  final RSAPublicKey? _releaseKey;

  static const currentVersion = String.fromEnvironment(
    'FLUTTER_BUILD_NAME',
    defaultValue: '0.0.0',
  );
  static const currentAndroidBuild = int.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
  );

  static List<String> downloadSources(String url) => [
    url,
    'https://ghfast.top/$url',
    'https://gh-proxy.com/$url',
  ];

  Future<UpdateCheck> check(UpdateTarget target) async {
    final key = _releaseKey;
    if (key == null) return (status: UpdateCheckStatus.failed, manifest: null);
    final results = await Future.wait(
      downloadSources(updateManifestUrl).map((url) => _fetchManifest(url, key)),
    );
    UpdateManifest? latest;
    for (final manifest in results) {
      if (manifest != null &&
          (latest == null ||
              compareVersions(manifest.version, latest.version) > 0)) {
        latest = manifest;
      }
    }
    if (latest == null) {
      return (status: UpdateCheckStatus.failed, manifest: null);
    }
    if (compareVersions(latest.version, currentVersion) <= 0 ||
        (target == UpdateTarget.android &&
            latest.androidBuild <= currentAndroidBuild)) {
      return (status: UpdateCheckStatus.upToDate, manifest: null);
    }
    return (
      status: latest.assets.containsKey(target)
          ? UpdateCheckStatus.available
          : UpdateCheckStatus.noPackage,
      manifest: latest,
    );
  }

  Future<UpdateManifest?> _fetchManifest(String url, RSAPublicKey key) async {
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain),
      );
      final data = response.data;
      if (data == null || data.length > 256 * 1024) return null;
      return UpdateManifest.verify(data, key);
    } catch (error) {
      debugPrint('[update] manifest unavailable: $error');
      return null;
    }
  }

  static Directory windowsDownloadDirectory() => Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}neu_better_updates',
  );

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
    final resume = File('${target.path}.resume');
    Object? lastError;
    for (final url in sources ?? downloadSources(asset.url)) {
      try {
        if (!await asset.verifies(part)) {
          await _downloadPart(asset, url, part, resume, onProgress);
        }
        if (!await asset.verifies(part)) {
          if (await part.length() >= asset.size) {
            await _clearPartial(part, resume);
          }
          throw const FormatException('更新包未下载完整或摘要不匹配');
        }
        if (await resume.exists()) await resume.delete();
        await part.rename(target.path);
        return;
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
    File resume,
    void Function(int, int)? onProgress,
  ) async {
    String? etag;
    if (await resume.exists()) {
      try {
        final record = jsonDecode(await resume.readAsString());
        if (record is Map &&
            record['url'] == url &&
            record['sha256'] == asset.sha256) {
          final value = record['etag'];
          if (value is String && !value.startsWith('W/')) etag = value;
        }
      } on FormatException {
        await _clearPartial(part, resume);
      }
    }
    var offset = await part.exists() ? await part.length() : 0;
    if (etag == null || offset >= asset.size) offset = 0;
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
              if (offset > 0) 'If-Range': etag,
            },
            validateStatus: (status) =>
                status == 200 || status == 206 || status == 416,
          ),
        );
        final body = response.data!;
        final responseTag = response.headers.value('etag');
        final range = response.headers.value('content-range');
        final status = response.statusCode;
        if (status != 200 &&
            (status != 206 ||
                offset == 0 ||
                range != 'bytes $offset-${asset.size - 1}/${asset.size}' ||
                responseTag != etag)) {
          await body.stream.listen(null).cancel();
          await _clearPartial(part, resume);
          if (offset == 0) throw const FormatException('服务器返回错误的下载范围');
          offset = 0;
          continue;
        }
        if (status == 200) offset = 0;
        final length = int.tryParse(
          response.headers.value('content-length') ?? '',
        );
        if (length != null && length != asset.size - offset) {
          await body.stream.listen(null).cancel();
          throw const FormatException('服务器返回错误的更新包大小');
        }
        final file = await part.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
        try {
          if (responseTag != null && !responseTag.startsWith('W/')) {
            await resume.writeAsString(
              jsonEncode({
                'url': url,
                'sha256': asset.sha256,
                'etag': responseTag,
              }),
              flush: true,
            );
          } else if (await resume.exists()) {
            await resume.delete();
          }
          var received = offset;
          await for (final chunk in body.stream) {
            if (received + chunk.length > asset.size) {
              throw const FormatException('更新包超出签名清单中的大小');
            }
            await file.writeFrom(chunk);
            received += chunk.length;
            onProgress?.call(received, asset.size);
          }
        } finally {
          await file.close();
        }
        return;
      }
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> _clearPartial(File part, File resume) async {
    if (await part.exists()) await part.delete();
    if (await resume.exists()) await resume.delete();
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
