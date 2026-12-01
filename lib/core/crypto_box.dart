import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;

/// Password-based encryption for backup files:
/// PBKDF2-HMAC-SHA256 (120 000 iterations) → AES-256-GCM.
/// File layout: "AMEENC1" | salt(16) | iv(12) | ciphertext+tag.
class CryptoBox {
  static const magic = 'AMEENC1';
  static const iterations = 120000;

  /// RFC 8018 PBKDF2 with HMAC-SHA256.
  static Uint8List pbkdf2(List<int> password, List<int> salt, int iterations, int length) {
    final hmac = Hmac(sha256, password);
    final out = BytesBuilder();
    var block = 1;
    while (out.length < length) {
      final b = ByteData(4)..setUint32(0, block);
      var u = hmac.convert([...salt, ...b.buffer.asUint8List()]).bytes;
      final t = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
      block++;
    }
    return Uint8List.fromList(out.toBytes().sublist(0, length));
  }

  static Uint8List _random(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  static bool isEncrypted(List<int> data) =>
      data.length > magic.length && utf8.decode(data.sublist(0, magic.length), allowMalformed: true) == magic;

  static Uint8List encrypt(List<int> plain, String password, {int iters = iterations}) {
    final salt = _random(16);
    final iv = _random(12);
    final key = enc.Key(pbkdf2(utf8.encode(password), salt, iters, 32));
    final e = enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm));
    final c = e.encryptBytes(plain, iv: enc.IV(iv));
    return Uint8List.fromList([...utf8.encode(magic), ...salt, ...iv, ...c.bytes]);
  }

  /// Throws [ArgumentError] on a wrong password or a modified file (GCM tag).
  static Uint8List decrypt(List<int> data, String password, {int iters = iterations}) {
    if (!isEncrypted(data)) throw const FormatException('not an encrypted AME file');
    final o = magic.length;
    final salt = data.sublist(o, o + 16);
    final iv = data.sublist(o + 16, o + 28);
    final key = enc.Key(pbkdf2(utf8.encode(password), salt, iters, 32));
    final e = enc.Encrypter(enc.AES(key, mode: enc.AESMode.gcm));
    try {
      return Uint8List.fromList(e.decryptBytes(enc.Encrypted(Uint8List.fromList(data.sublist(o + 28))), iv: enc.IV(Uint8List.fromList(iv))));
    } catch (_) {
      throw ArgumentError('wrong password or damaged file');
    }
  }
}
