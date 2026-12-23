import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'saved_credentials.dart';

/// Small abstraction around Android Keystore-backed secure storage.
///
/// Reads and writes are bounded by a short timeout so a failed credentials
/// read never prevents the login page from being usable.
abstract interface class CredentialStore {
  Future<SavedCredentials?> read();
  Future<void> save(SavedCredentials credentials);
  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  const SecureCredentialStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;
  static const _key = 'neu_better.credentials.v1';
  static const _timeout = Duration(seconds: 3);

  @override
  Future<SavedCredentials?> read() async {
    try {
      final value = await _storage.read(key: _key).timeout(_timeout);
      if (value != null && value.isNotEmpty) {
        return SavedCredentials.decode(value);
      }
    } catch (error) {
      debugPrint('[credentials] secure read failed: $error');
    }
    return null;
  }

  @override
  Future<void> save(SavedCredentials credentials) async {
    await _storage
        .write(key: _key, value: credentials.encode())
        .timeout(_timeout);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _key).timeout(_timeout);
  }
}

final credentialStoreProvider = Provider<CredentialStore>((ref) {
  return const SecureCredentialStore();
});
