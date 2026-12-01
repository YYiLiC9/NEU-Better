import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

enum UpdateTarget { windowsSetup, windowsPortable, android }

const updateRepository = 'YYiLiC9/NEU-Better';
const updateReleasePage = 'https://github.com/$updateRepository/releases';
const updateManifestUrl =
    '$updateReleasePage/latest/download/neu-better-update.json';

final class UpdateAsset {
  const UpdateAsset(this.name, this.url, this.size, this.sha256);

  final String name;
  final String url;
  final int size;
  final String sha256;

  Future<bool> verifies(File file) async {
    try {
      if (await file.length() != size) return false;
      final digest = SHA256Digest();
      await for (final chunk in file.openRead()) {
        digest.update(Uint8List.fromList(chunk), 0, chunk.length);
      }
      final bytes = Uint8List(digest.digestSize);
      digest.doFinal(bytes, 0);
      return bytes
              .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
              .join() ==
          sha256;
    } on FileSystemException {
      return false;
    }
  }
}

final class UpdateManifest {
  const UpdateManifest(
    this.version,
    this.androidBuild,
    this.notes,
    this.assets,
  );

  final String version;
  final int androidBuild;
  final String notes;
  final Map<UpdateTarget, UpdateAsset> assets;

  String get tagName => 'v$version';
  String get pageUrl => '$updateReleasePage/tag/$tagName';

  static RSAPublicKey? get releaseKey {
    const modulus = String.fromEnvironment('NEU_UPDATE_RSA_MODULUS');
    final number = BigInt.tryParse(modulus, radix: 16);
    if (number == null || number.bitLength < 2048) return null;
    return RSAPublicKey(number, BigInt.from(65537));
  }

  static UpdateManifest verify(String envelope, RSAPublicKey key) {
    final wrapper = jsonDecode(envelope) as Map<String, dynamic>;
    final payload = base64Decode(wrapper['payload'] as String);
    final signature = base64Decode(wrapper['signature'] as String);
    final verifier = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(false, PublicKeyParameter<RSAPublicKey>(key));
    if (!verifier.verifySignature(payload, RSASignature(signature))) {
      throw const FormatException('更新清单签名无效');
    }

    final manifest = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    final version = manifest['version'] as String;
    final androidBuild = manifest['androidBuild'] as int;
    final expires = DateTime.tryParse(manifest['expiresAt'] as String);
    if (manifest['schema'] != 1 ||
        manifest['repository'] != updateRepository ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        expires == null ||
        !expires.isAfter(DateTime.now()) ||
        androidBuild <= 0) {
      throw const FormatException('更新清单格式无效');
    }
    final expectedNames = {
      UpdateTarget.windowsSetup: 'NEU-Better-$version-x64-installer.exe',
      UpdateTarget.windowsPortable: 'NEU-Better-$version-windows-x64.zip',
      UpdateTarget.android: 'NEU-Better-$version-android.apk',
    };
    final records = manifest['assets'] as Map<String, dynamic>;
    final assets = <UpdateTarget, UpdateAsset>{};
    for (final entry in expectedNames.entries) {
      final raw = records[entry.key.name];
      if (raw == null) continue;
      final record = raw as Map<String, dynamic>;
      final name = record['name'] as String;
      final size = record['size'] as int;
      final sha = record['sha256'] as String;
      if (name != entry.value ||
          size <= 0 ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
        throw const FormatException('更新包信息无效');
      }
      assets[entry.key] = UpdateAsset(
        name,
        '$updateReleasePage/download/v$version/$name',
        size,
        sha,
      );
    }
    return UpdateManifest(
      version,
      androidBuild,
      manifest['notes'] as String,
      assets,
    );
  }
}
