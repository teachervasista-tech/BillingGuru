import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Thrown when a message cannot be opened: wrong key, tampered or replayed
/// to another endpoint.
class SyncCryptoException implements Exception {
  const SyncCryptoException();

  @override
  String toString() => 'The message could not be decrypted.';
}

/// AES-256-GCM for everything exchanged between a phone and the PC. The
/// shop's Wi-Fi is not trusted: sales and password hashes go over it.
///
/// [seal] output is `nonce (12) | ciphertext | tag (16)`. The `aad` binds a
/// message to its purpose (e.g. `sync:<deviceId>`) so it cannot be replayed
/// elsewhere.
class SyncCipher {
  SyncCipher(List<int> key) : _key = SecretKey(List<int>.unmodifiable(key));

  final SecretKey _key;
  static final _aes = AesGcm.with256bits();

  static const keyLength = 32;

  Future<Uint8List> seal(List<int> clearText, {required String aad}) async {
    final box = await _aes.encrypt(
      clearText,
      secretKey: _key,
      aad: utf8.encode(aad),
    );
    return box.concatenation();
  }

  Future<List<int>> open(List<int> sealed, {required String aad}) async {
    try {
      final box = SecretBox.fromConcatenation(
        sealed,
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      return await _aes.decrypt(box, secretKey: _key, aad: utf8.encode(aad));
    } catch (_) {
      throw const SyncCryptoException();
    }
  }

  Future<Uint8List> sealJson(Object? value, {required String aad}) =>
      seal(utf8.encode(jsonEncode(value)), aad: aad);

  Future<Map<String, Object?>> openJson(
    List<int> sealed, {
    required String aad,
  }) async {
    final text = utf8.decode(await open(sealed, aad: aad));
    return Map<String, Object?>.from(jsonDecode(text) as Map);
  }

  /// Key used only for the pairing exchange, derived from the one-time code
  /// shown in the PC's QR (which never travels over the network).
  static Future<SyncCipher> forPairing(String code, String shopId) async {
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: keyLength)
        .deriveKey(
          secretKey: SecretKey(utf8.encode(code)),
          nonce: utf8.encode(shopId),
          info: utf8.encode('katha-pustakam-pair-v1'),
        );
    return SyncCipher(await key.extractBytes());
  }

  static final _random = Random.secure();

  static Uint8List randomBytes(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) _random.nextInt(256),
  ]);

  /// URL-safe random text (no padding), e.g. for a pairing code.
  static String randomToken(int bytes) =>
      base64Url.encode(randomBytes(bytes)).replaceAll('=', '');
}
