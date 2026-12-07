import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_manifest.dart';
import 'package:neu_better_pro/core/update/update_service.dart';
import 'package:pointycastle/export.dart';

void main() {
  const etag = '"fixture"';
  final bytes = Uint8List.fromList(List<int>.generate(256, (i) => i));
  final digest = SHA256Digest()
      .process(bytes)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  final asset = UpdateAsset('package.zip', '', bytes.length, digest);

  late Directory dir;
  late File target;
  late HttpServer server;
  late String url;
  late List<String?> ranges;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('update_resume_test');
    target = File('${dir.path}/package.zip');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = 'http://127.0.0.1:${server.port}/file';
    ranges = [];
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Future<void> seedPartial() async {
    await File('${target.path}.part').writeAsBytes(bytes.sublist(0, 128));
    await File(
      '${target.path}.resume',
    ).writeAsString(jsonEncode({'url': url, 'sha256': digest, 'etag': etag}));
  }

  void serve({bool wrongRange = false, bool corrupt = false}) {
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final response = request.response;
      response.headers.set(HttpHeaders.etagHeader, etag);
      final start = range == null ? 0 : 128;
      if (start != 0) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${wrongRange ? 0 : start}-255/256',
        );
      }
      final data = bytes.sublist(start);
      if (corrupt) data[0] ^= 1;
      response.contentLength = data.length;
      response.add(data);
      await response.close();
    });
  }

  test('resumes a partial package with a matching strong ETag', () async {
    await seedPartial();
    serve();
    await UpdateService().download(asset, target, sources: [url]);
    expect(ranges, ['bytes=128-']);
    expect(await target.readAsBytes(), bytes);
  });

  test('restarts when the returned range is inconsistent', () async {
    await seedPartial();
    serve(wrongRange: true);
    await UpdateService().download(asset, target, sources: [url]);
    expect(ranges, ['bytes=128-', null]);
    expect(await target.readAsBytes(), bytes);
  });

  test('rejects a full-size package with the wrong digest', () async {
    serve(corrupt: true);
    await expectLater(
      UpdateService().download(asset, target, sources: [url]),
      throwsStateError,
    );
    expect(await target.exists(), isFalse);
    expect(await File('${target.path}.part').exists(), isFalse);
  });
}
