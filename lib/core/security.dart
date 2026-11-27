import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// PIN hashing (PBKDF-style iterated SHA-256 with per-user salt) and
/// Android-Keystore-backed secret storage for API keys.
/// API keys are never compiled into the APK: the owner enters them at runtime.
class Security {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static String newSalt() {
    final r = Random.secure();
    return base64Url.encode(List<int>.generate(16, (_) => r.nextInt(256)));
  }

  static String hashPin(String pin, String salt, {int iterations = 20000}) {
    var bytes = utf8.encode('$salt:$pin');
    var digest = sha256.convert(bytes);
    for (var i = 0; i < iterations; i++) {
      digest = sha256.convert([...digest.bytes, ...bytes]);
    }
    return digest.toString();
  }

  static bool verifyPin(String pin, String salt, String hash) => hashPin(pin, salt) == hash;

  static Future<void> saveSecret(String key, String value) =>
      _storage.write(key: key, value: value);
  static Future<String?> readSecret(String key) => _storage.read(key: key);
  static Future<void> deleteSecret(String key) => _storage.delete(key: key);
}
