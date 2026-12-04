import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

/// A machine file that failed verification. [message] is user-facing.
class MachineFileException implements Exception {
  const MachineFileException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The facts the app relies on, taken from a machine file whose Keygen
/// signature checked out.
class VerifiedMachineFile {
  const VerifiedMachineFile({
    required this.machineId,
    required this.licenseId,
    required this.issued,
    this.fileExpiry,
    this.licenseName,
    this.licenseExpiry,
    this.licenseStatus,
    this.suspended = false,
  });

  final String machineId;
  final String licenseId;

  /// When Keygen issued (checked out) this file. Trusted lower bound for
  /// "now", used to catch a clock set back.
  final DateTime issued;

  /// When this file stops being valid (issued + ttl). Null: no limit.
  final DateTime? fileExpiry;

  final String? licenseName;

  /// The license's own end date in Keygen. Null: perpetual.
  final DateTime? licenseExpiry;
  final String? licenseStatus;
  final bool suspended;

  /// The earlier of the license's end and this file's end.
  DateTime? get endsAt {
    final a = licenseExpiry, b = fileExpiry;
    if (a == null) return b;
    if (b == null) return a;
    return a.isBefore(b) ? a : b;
  }
}

const _supportedAlgs = {'aes-256-gcm+ed25519', 'base64+ed25519'};

/// Verifies a Keygen machine file (`-----BEGIN MACHINE FILE-----` block).
///
/// - The Ed25519 signature must match [publicKeyHex], so the file cannot be
///   edited or forged.
/// - An encrypted file (`aes-256-gcm`) only opens with this machine's
///   [fingerprint] and the [licenseKey], so a file copied to another
///   computer is useless.
/// - The machine inside must have this computer's [fingerprint].
/// - With [accountId] / [productId] set, the license must belong to them.
Future<VerifiedMachineFile> verifyMachineFile(
  String certificate, {
  required String publicKeyHex,
  required String fingerprint,
  String? licenseKey,
  String? accountId,
  String? productId,
}) async {
  final body = certificate
      .replaceAll('-----BEGIN MACHINE FILE-----', '')
      .replaceAll('-----END MACHINE FILE-----', '')
      .replaceAll(RegExp(r'\s'), '');
  if (body.isEmpty) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This is not a Katha Pustakam machine file.',
    );
  }

  final Map<String, dynamic> envelope;
  try {
    envelope =
        jsonDecode(utf8.decode(base64.decode(body))) as Map<String, dynamic>;
  } catch (_) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This is not a Katha Pustakam machine file, or it is damaged.',
    );
  }

  final enc = envelope['enc'], sig = envelope['sig'], alg = envelope['alg'];
  if (enc is! String || sig is! String || alg is! String) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This machine file is damaged.',
    );
  }
  if (!_supportedAlgs.contains(alg)) {
    throw MachineFileException(
      'UNSUPPORTED_ALGORITHM',
      'This machine file uses "$alg", which Katha Pustakam does not accept.',
    );
  }

  // 1. Signature over "machine/<enc>".
  final ok = await _verifySignature(
    message: utf8.encode('machine/$enc'),
    signatureB64: sig,
    publicKeyHex: publicKeyHex,
  );
  if (!ok) {
    throw const MachineFileException(
      'BAD_SIGNATURE',
      'This machine file was not issued for Katha Pustakam, or it was changed.',
    );
  }

  // 2. Decode or decrypt the payload.
  final String plain;
  if (alg.startsWith('aes-256-gcm')) {
    if (licenseKey == null || licenseKey.isEmpty) {
      throw const MachineFileException(
        'LICENSE_KEY_REQUIRED',
        'Enter the license key to open this machine file.',
      );
    }
    plain = await _decrypt(
      enc,
      licenseKey: licenseKey,
      fingerprint: fingerprint,
    );
  } else {
    try {
      plain = utf8.decode(base64.decode(enc));
    } catch (_) {
      throw const MachineFileException(
        'NOT_A_MACHINE_FILE',
        'This machine file is damaged.',
      );
    }
  }

  // 3. Read and check the contents.
  final Map<String, dynamic> payload;
  try {
    payload = jsonDecode(plain) as Map<String, dynamic>;
  } catch (_) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This machine file is damaged.',
    );
  }

  final data = _map(payload['data']);
  if (data == null || data['type'] != 'machines') {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This is a license file, not a machine file. Check out a machine '
          'file for this computer in Keygen.',
    );
  }
  final attrs = _map(data['attributes']) ?? const {};
  final rels = _map(data['relationships']) ?? const {};

  final fileFp = attrs['fingerprint'];
  if (fileFp is! String || fileFp.toLowerCase() != fingerprint.toLowerCase()) {
    throw const MachineFileException(
      'FINGERPRINT_MISMATCH',
      'This machine file belongs to a different computer.',
    );
  }

  final fileAccount = _relId(rels, 'account');
  if (accountId != null && accountId.isNotEmpty && fileAccount != accountId) {
    throw const MachineFileException(
      'WRONG_ACCOUNT',
      'This machine file was issued by a different Keygen account.',
    );
  }

  final licenseId = _relId(rels, 'license');
  if (licenseId == null) {
    throw const MachineFileException(
      'NO_LICENSE',
      'This machine file has no license.',
    );
  }

  Map<String, dynamic>? license;
  final included = payload['included'];
  if (included is List) {
    for (final item in included) {
      final m = _map(item);
      if (m != null && m['type'] == 'licenses' && m['id'] == licenseId) {
        license = m;
        break;
      }
    }
  }
  if (license == null) {
    throw const MachineFileException(
      'LICENSE_NOT_INCLUDED',
      'This machine file does not include its license. Check it out again '
          'with "include: license".',
    );
  }
  final lAttrs = _map(license['attributes']) ?? const {};
  final lRels = _map(license['relationships']) ?? const {};

  final fileProduct = _relId(lRels, 'product');
  if (productId != null && productId.isNotEmpty && fileProduct != productId) {
    throw const MachineFileException(
      'WRONG_PRODUCT',
      'This license is for a different product.',
    );
  }

  final meta = _map(payload['meta']) ?? const {};
  final issued = _date(meta['issued']);
  if (issued == null) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This machine file has no issue date.',
    );
  }

  return VerifiedMachineFile(
    machineId: '${data['id']}',
    licenseId: licenseId,
    issued: issued,
    fileExpiry: _date(meta['expiry']),
    licenseName: lAttrs['name'] as String?,
    licenseExpiry: _date(lAttrs['expiry']),
    licenseStatus: lAttrs['status'] as String?,
    suspended: lAttrs['suspended'] == true,
  );
}

Future<bool> _verifySignature({
  required List<int> message,
  required String signatureB64,
  required String publicKeyHex,
}) async {
  try {
    final pub = _hexToBytes(publicKeyHex);
    if (pub.length != 32) return false;
    final sigBytes = base64.decode(signatureB64);
    return await Ed25519().verify(
      message,
      signature: Signature(
        sigBytes,
        publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519),
      ),
    );
  } catch (_) {
    return false;
  }
}

Future<String> _decrypt(
  String enc, {
  required String licenseKey,
  required String fingerprint,
}) async {
  final parts = enc.split('.');
  if (parts.length != 3) {
    throw const MachineFileException(
      'NOT_A_MACHINE_FILE',
      'This machine file is damaged.',
    );
  }
  try {
    final key = crypto.sha256.convert(utf8.encode(licenseKey + fingerprint));
    final clear = await AesGcm.with256bits().decrypt(
      SecretBox(
        base64.decode(parts[0]),
        nonce: base64.decode(parts[1]),
        mac: Mac(base64.decode(parts[2])),
      ),
      secretKey: SecretKey(key.bytes),
    );
    return utf8.decode(clear);
  } catch (_) {
    throw const MachineFileException(
      'DECRYPT_FAILED',
      'This machine file does not open with this license key on this '
          'computer. Check the key, or ask for a file made for this '
          'computer\'s Machine ID.',
    );
  }
}

Map<String, dynamic>? _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : null;

String? _relId(Map<String, dynamic> rels, String name) {
  final d = _map(_map(rels[name])?['data']);
  final id = d?['id'];
  return id is String ? id : null;
}

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toUtc() : null;

List<int> _hexToBytes(String hex) {
  final h = hex.trim();
  if (h.length.isOdd) return const [];
  return [
    for (var i = 0; i < h.length; i += 2)
      int.parse(h.substring(i, i + 2), radix: 16),
  ];
}
