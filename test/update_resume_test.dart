import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_service.dart';
import 'package:pointycastle/digests/sha256.dart';

void main() {
  final bytes = Uint8List.fromList([
    0x50, 0x4B, // ZIP 文件头（PK），符合安装包魔数校验。
    ...List<int>.generate(254, (i) => i % 256),
  ]);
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

  Future<void> seedPartial({int count = 128, String name = 'package.zip'}) async {
    await File('${dir.path}/$name.part').writeAsBytes(bytes.sublist(0, count));
  }

  void serve({bool wrongRange = false, bool corrupt = false, bool ignoreRange = false}) {
    server.listen((request) async {
      final range = ignoreRange ? null : request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(request.headers.value(HttpHeaders.rangeHeader));
      final response = request.response;
      final start = range == null ? 0 : 128;
      if (start != 0) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${wrongRange ? 0 : start}-255/256',
        );
      }
      final data = Uint8List.fromList(bytes.sublist(start));
      if (corrupt && data.isNotEmpty) data[0] ^= 1;
      response.contentLength = data.length;
      response.add(data);
      await response.close();
    });
  }

  test('resumes a partial package across mirror hosts and overwrites target', () async {
    await seedPartial();
    serve();
    await UpdateService().download(asset, target, sources: [url]);
    expect(ranges, ['bytes=128-']);
    expect(await target.readAsBytes(), bytes);
    expect(await File('${target.path}.part').exists(), isFalse);
  });

  test('restarts from zero when server ignores Range with 200', () async {
    await seedPartial();
    serve(ignoreRange: true);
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

  test('reuses an already verified complete package without network calls', () async {
    await target.writeAsBytes(bytes);
    serve();
    await UpdateService().download(asset, target, sources: [url]);
    expect(ranges, isEmpty);
  });

  test('rejects a full-size package with the wrong digest and cleans partial', () async {
    serve(corrupt: true);
    await expectLater(
      UpdateService().download(asset, target, sources: [url]),
      throwsStateError,
    );
    expect(await target.exists(), isFalse);
    expect(await File('${target.path}.part').exists(), isFalse);
  });

  test('recovers from an oversized leftover partial file', () async {
    await seedPartial(count: 256);
    await File('${target.path}.part').writeAsBytes([...bytes, 0, 1, 2]);
    serve();
    await UpdateService().download(asset, target, sources: [url]);
    expect(ranges, [isNull]);
    expect(await target.readAsBytes(), bytes);
  });
}
