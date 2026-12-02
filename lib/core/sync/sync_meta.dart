import 'package:sqflite/sqflite.dart';

import 'sync_crypto.dart';

/// Values kept in the `sync_meta` table.
///
/// * `shop_id`: identifies this PC's shop data; phones check it when they
///   look for the PC on the network.
/// * `generation`: changes whenever the data is replaced (backup restore), so
///   paired phones know to send their recent changes again and reload.
/// * `rev`: change counter, bumped by triggers (see migration v9).
abstract final class SyncMeta {
  static Future<String> shopId(DatabaseExecutor db) =>
      _getOrCreate(db, 'shop_id');

  static Future<String> generation(DatabaseExecutor db) =>
      _getOrCreate(db, 'generation');

  static Future<void> newGeneration(DatabaseExecutor db) =>
      _set(db, 'generation', SyncCipher.randomToken(12));

  static Future<int> currentRev(DatabaseExecutor db) async {
    final value = await _get(db, 'rev');
    return int.tryParse(value ?? '') ?? 0;
  }

  static Future<String?> _get(DatabaseExecutor db, String key) async {
    final rows = await db.query(
      'sync_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  static Future<void> _set(DatabaseExecutor db, String key, String value) =>
      db.insert('sync_meta', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  static Future<String> _getOrCreate(DatabaseExecutor db, String key) async {
    final existing = await _get(db, key);
    if (existing != null) return existing;
    final value = SyncCipher.randomToken(12);
    await db.insert('sync_meta', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return (await _get(db, key))!;
  }
}
