import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../database/app_database.dart';
import 'sync_crypto.dart';

/// Play Store package of the phone app (see android/app/build.gradle).
const playStorePackage = 'com.vasttech.billingguru';

/// TCP port of the PC's sync API; UDP [discoveryPort] finds the PC again
/// when its address changes.
const syncPort = 47321;
const discoveryPort = 47322;

/// Contents of the pairing QR shown on the PC.
///
/// The QR is a Google Play link, so a phone camera opens the store listing.
/// The pairing details ride in Play's `referrer` parameter: the app reads
/// them from the install referrer after installing, or when the QR is
/// scanned inside the app.
class PairingQr {
  const PairingQr({
    required this.host,
    required this.port,
    required this.shopId,
    required this.code,
  });

  final String host;
  final int port;
  final String shopId;

  /// One-time secret; the pairing key is derived from it.
  final String code;

  String get referrer => Uri(
    queryParameters: {'kp': '1', 'h': '$host:$port', 's': shopId, 'c': code},
  ).query;

  String toUrl() => Uri.https('play.google.com', '/store/apps/details', {
    'id': playStorePackage,
    'referrer': referrer,
  }).toString();

  /// Accepts the full Play link or just its referrer text; null if it is
  /// not a Katha Pustakam pairing code.
  static PairingQr? parse(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    String query = trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme) {
      final referrer = uri.queryParameters['referrer'];
      if (referrer == null) return null;
      query = referrer;
    }
    final Map<String, String> params;
    try {
      params = Uri.splitQueryString(query);
    } catch (_) {
      return null;
    }
    final hostPort = params['h'];
    final shop = params['s'];
    final code = params['c'];
    if (params['kp'] != '1' ||
        hostPort == null ||
        shop == null ||
        code == null) {
      return null;
    }
    final colon = hostPort.lastIndexOf(':');
    if (colon <= 0) return null;
    final port = int.tryParse(hostPort.substring(colon + 1));
    if (port == null) return null;
    return PairingQr(
      host: hostPort.substring(0, colon),
      port: port,
      shopId: shop,
      code: code,
    );
  }
}

/// A one-time pairing code shown on the PC.
class PairingCode {
  const PairingCode(this.value, this.expiresAt);

  final String value;
  final DateTime expiresAt;

  bool get isExpired => !DateTime.now().isBefore(expiresAt);
}

class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.name,
    required this.invoicePrefix,
    required this.pairedAt,
    required this.lastSeenAt,
    required this.revoked,
  });

  final String id;
  final String name;
  final String invoicePrefix;
  final DateTime pairedAt;
  final DateTime? lastSeenAt;
  final bool revoked;

  factory PairedDevice.fromMap(Map<String, Object?> map) => PairedDevice(
    id: map['id'] as String,
    name: map['name'] as String,
    invoicePrefix: map['invoice_prefix'] as String,
    pairedAt: DateTime.parse(map['paired_at'] as String),
    lastSeenAt: DateTime.tryParse(map['last_seen_at'] as String? ?? ''),
    revoked: (map['revoked'] as int? ?? 0) == 1,
  );
}

/// What the PC gives a phone when it pairs.
class DeviceGrant {
  const DeviceGrant({
    required this.deviceId,
    required this.key,
    required this.invoicePrefix,
  });

  final String deviceId;
  final List<int> key;
  final String invoicePrefix;
}

/// PC side: pairing codes and the paired phones.
class PairingService {
  PairingService({
    required this.database,
    this.codeLifetime = const Duration(minutes: 10),
  });

  final AppDatabase database;
  final Duration codeLifetime;
  static const _uuid = Uuid();

  PairingCode? _code;

  /// The code shown now, if it has not expired or been used.
  PairingCode? get activeCode {
    final code = _code;
    return code == null || code.isExpired ? null : code;
  }

  PairingCode newCode() => _code = PairingCode(
    SyncCipher.randomToken(16),
    DateTime.now().add(codeLifetime),
  );

  /// A code pairs one phone only.
  void consumeCode() => _code = null;

  Future<DeviceGrant> register(String name) async {
    final db = await database.database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'paired_devices',
        columns: ['invoice_prefix'],
      );
      var next = 1;
      for (final row in rows) {
        final match = RegExp(r'^M(\d+)-$')
            .firstMatch(row['invoice_prefix'] as String);
        final n = int.tryParse(match?.group(1) ?? '') ?? 0;
        if (n >= next) next = n + 1;
      }
      final grant = DeviceGrant(
        deviceId: _uuid.v4(),
        key: SyncCipher.randomBytes(SyncCipher.keyLength),
        invoicePrefix: 'M$next-',
      );
      final trimmed = name.trim();
      await txn.insert('paired_devices', {
        'id': grant.deviceId,
        'name': trimmed.isEmpty ? 'Phone $next' : trimmed,
        'invoice_prefix': grant.invoicePrefix,
        'key_b64': base64.encode(grant.key),
        'paired_at': DateTime.now().toIso8601String(),
      });
      return grant;
    });
  }

  Future<List<PairedDevice>> devices() async {
    final db = await database.database;
    final rows = await db.query('paired_devices', orderBy: 'paired_at');
    return rows.map(PairedDevice.fromMap).toList();
  }

  Future<void> revoke(String deviceId) async {
    final db = await database.database;
    await db.update(
      'paired_devices',
      {'revoked': 1},
      where: 'id = ?',
      whereArgs: [deviceId],
    );
  }

  /// The device's key, or null if it is unknown or revoked.
  Future<List<int>?> keyFor(String deviceId) async {
    final db = await database.database;
    final rows = await db.query(
      'paired_devices',
      columns: ['key_b64'],
      where: 'id = ? AND revoked = 0',
      whereArgs: [deviceId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return base64.decode(rows.first['key_b64'] as String);
  }

  Future<void> touch(String deviceId) async {
    final db = await database.database;
    await db.update(
      'paired_devices',
      {'last_seen_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [deviceId],
    );
  }
}

/// Phone side: this phone's pairing with a PC (kept in SharedPreferences,
/// outside the database, so a backup never carries it to another device).
class PhonePairing {
  const PhonePairing({
    required this.host,
    required this.port,
    required this.shopId,
    required this.shopName,
    required this.deviceId,
    required this.key,
    required this.invoicePrefix,
    this.rev = 0,
    this.generation,
    this.lastSyncAt,
    this.revoked = false,
  });

  final String host;
  final int port;
  final String shopId;
  final String shopName;
  final String deviceId;
  final List<int> key;
  final String invoicePrefix;

  /// Last catalog change received from the PC.
  final int rev;
  final String? generation;
  final DateTime? lastSyncAt;

  /// The PC no longer accepts this phone (unpaired there).
  final bool revoked;

  PhonePairing copyWith({
    String? host,
    int? port,
    int? rev,
    String? generation,
    DateTime? lastSyncAt,
    bool? revoked,
  }) => PhonePairing(
    host: host ?? this.host,
    port: port ?? this.port,
    shopId: shopId,
    shopName: shopName,
    deviceId: deviceId,
    key: key,
    invoicePrefix: invoicePrefix,
    rev: rev ?? this.rev,
    generation: generation ?? this.generation,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    revoked: revoked ?? this.revoked,
  );

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'shopId': shopId,
    'shopName': shopName,
    'deviceId': deviceId,
    'key': base64.encode(key),
    'invoicePrefix': invoicePrefix,
    'rev': rev,
    'generation': generation,
    'lastSyncAt': lastSyncAt?.toIso8601String(),
    'revoked': revoked,
  };

  factory PhonePairing.fromJson(Map<String, Object?> json) => PhonePairing(
    host: json['host'] as String,
    port: json['port'] as int,
    shopId: json['shopId'] as String,
    shopName: json['shopName'] as String? ?? '',
    deviceId: json['deviceId'] as String,
    key: base64.decode(json['key'] as String),
    invoicePrefix: json['invoicePrefix'] as String,
    rev: json['rev'] as int? ?? 0,
    generation: json['generation'] as String?,
    lastSyncAt: DateTime.tryParse(json['lastSyncAt'] as String? ?? ''),
    revoked: json['revoked'] as bool? ?? false,
  );
}
