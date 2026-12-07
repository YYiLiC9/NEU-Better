import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/update/update_manifest.dart';
import 'package:neu_better_pro/core/update/update_service.dart';
import 'package:pointycastle/export.dart';

void main() {
  late AsymmetricKeyPair<PublicKey, PrivateKey> key;

  setUpAll(() {
    final random = FortunaRandom()..seed(KeyParameter(Uint8List(32)));
    final generator = RSAKeyGenerator()
      ..init(
        ParametersWithRandom(
          RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 16),
          random,
        ),
      );
    key = generator.generateKeyPair();
  });

  String signedManifest(String version, {bool includePortable = true}) {
    final payload = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'schema': 1,
          'repository': updateRepository,
          'version': version,
          'androidBuild': 100,
          'expiresAt': '2099-01-01T00:00:00Z',
          'notes': '测试发布',
          'assets': {
            'windowsSetup': {
              'name': 'NEU-Better-$version-x64-installer.exe',
              'size': 100,
              'sha256': 'a' * 64,
            },
            if (includePortable)
              'windowsPortable': {
                'name': 'NEU-Better-$version-windows-x64.zip',
                'size': 200,
                'sha256': 'b' * 64,
              },
          },
        }),
      ),
    );
    final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(
        true,
        PrivateKeyParameter<RSAPrivateKey>(key.privateKey as RSAPrivateKey),
      );
    return jsonEncode({
      'payload': base64Encode(payload),
      'signature': base64Encode(signer.generateSignature(payload).bytes),
    });
  }

  test('compares release versions numerically', () {
    expect(compareVersions('0.2.0', '0.1.0'), greaterThan(0));
    expect(compareVersions('0.1.0', '0.1.0'), 0);
    expect(compareVersions('v0.1.0', '0.1.0'), 0);
    expect(compareVersions('1.0', '0.9.9'), greaterThan(0));
  });

  test('authenticates the manifest and binds packages to their release', () {
    final envelope = signedManifest('0.6.0');
    final public = key.publicKey as RSAPublicKey;
    final manifest = UpdateManifest.verify(envelope, public);
    expect(
      manifest.assets[UpdateTarget.windowsSetup]?.url,
      '$updateReleasePage/download/v0.6.0/NEU-Better-0.6.0-x64-installer.exe',
    );
    expect(manifest.assets[UpdateTarget.windowsPortable]?.size, 200);
    final modified = jsonDecode(envelope) as Map<String, dynamic>;
    final payload = utf8.decode(base64Decode(modified['payload'] as String));
    modified['payload'] = base64Encode(
      utf8.encode(payload.replaceFirst('0.6.0', '0.7.0')),
    );
    expect(
      () => UpdateManifest.verify(jsonEncode(modified), public),
      throwsFormatException,
    );
  });

  test(
    'uses the latest signed mirror without switching the installation mode',
    () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.uri.host == 'github.com') {
              handler.reject(DioException(requestOptions: request));
            } else {
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: request.uri.host == 'ghfast.top'
                      ? signedManifest('9.0.0')
                      : signedManifest('9.1.0', includePortable: false),
                ),
              );
            }
          },
        ),
      );
      final service = UpdateService(
        dio: dio,
        releaseKey: key.publicKey as RSAPublicKey,
      );
      final setup = await service.check(UpdateTarget.windowsSetup);
      expect(setup.status, UpdateCheckStatus.available);
      expect(setup.manifest?.version, '9.1.0');

      final portable = await service.check(UpdateTarget.windowsPortable);
      expect(portable.status, UpdateCheckStatus.noPackage);
      expect(portable.manifest?.version, '9.1.0');
    },
  );
}
