import 'package:license_core/license_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// Keeps the signed "last seen" date inside your app's own SQLite database.
/// Deleting it would mean deleting the client's data too, so this is the
/// strongest of the clock stores.
///
/// Works with both `sqflite` and `sqflite_common_ffi` (desktop) databases.
class SqliteClockStore implements ClockStore {
  SqliteClockStore(this.db, {this.key = 'sys_cache_ts'});

  final Database db;
  final String key;

  @override
  String get name => 'sqlite';

  Future<void> _ensureTable() => db.execute(
    'CREATE TABLE IF NOT EXISTS app_meta (k TEXT PRIMARY KEY, v TEXT NOT NULL)',
  );

  @override
  Future<String?> read() async {
    try {
      await _ensureTable();
      final rows = await db.rawQuery('SELECT v FROM app_meta WHERE k = ?', [
        key,
      ]);
      return rows.isEmpty ? null : rows.first['v'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String token) async {
    try {
      await _ensureTable();
      await db.rawInsert(
        'INSERT OR REPLACE INTO app_meta (k, v) VALUES (?, ?)',
        [key, token],
      );
    } catch (_) {
      /* best effort */
    }
  }
}
