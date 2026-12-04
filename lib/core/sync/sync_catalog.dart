import 'package:sqflite/sqflite.dart';

import '../database/migrations.dart';
import 'sync_change.dart';
import 'sync_meta.dart';

/// What the PC sends down: users, product categories and products changed
/// since a phone's last pull.
class CatalogPull {
  const CatalogPull({
    required this.rev,
    required this.generation,
    required this.tables,
    required this.tombstones,
    this.settings = const {},
  });

  /// Pass back as `since` next time.
  final int rev;
  final String generation;
  final Map<String, List<Map<String, Object?>>> tables;
  final List<({String table, String id})> tombstones;

  /// Shop-wide settings every till must bill with (GST), sent on every pull.
  final Map<String, String> settings;

  bool get isEmpty =>
      tombstones.isEmpty && tables.values.every((rows) => rows.isEmpty);

  Map<String, Object?> toJson() => {
    'rev': rev,
    'generation': generation,
    'tables': tables,
    'tombstones': [
      for (final t in tombstones) {'t': t.table, 'id': t.id},
    ],
    'settings': settings,
  };

  factory CatalogPull.fromJson(Map<String, Object?> json) => CatalogPull(
    rev: json['rev'] as int,
    generation: json['generation'] as String,
    tables: {
      for (final entry in (json['tables'] as Map).entries)
        entry.key as String: [
          for (final row in entry.value as List)
            Map<String, Object?>.from(row as Map),
        ],
    },
    tombstones: [
      for (final t in json['tombstones'] as List? ?? const [])
        (table: (t as Map)['t'] as String, id: t['id'] as String),
    ],
    settings: {
      for (final e in (json['settings'] as Map? ?? const {}).entries)
        e.key as String: e.value as String,
    },
  );
}

/// `app_settings` keys the PC shares with paired phones.
bool isSharedSetting(String key) => key.startsWith('gst.');

abstract final class SyncCatalog {
  /// PC side.
  static Future<CatalogPull> changesSince(
    DatabaseExecutor db,
    int since,
  ) async {
    final rev = await SyncMeta.currentRev(db);
    final tables = <String, List<Map<String, Object?>>>{};
    // A newly paired phone needs today's orders, not the whole history.
    final recent = DateTime.now()
        .subtract(const Duration(days: 2))
        .toIso8601String();
    for (final table in syncedDownTables) {
      final recentOnly = since == 0 && syncedDownRecentOnly.contains(table);
      final rows = await db.query(
        table,
        where: recentOnly
            ? 'sync_rev > ? AND sync_rev <= ? AND ${_recentColumn(table)}'
            : 'sync_rev > ? AND sync_rev <= ?',
        whereArgs: [since, rev, if (recentOnly) recent],
        orderBy: 'sync_rev',
      );
      tables[table] = [
        for (final row in rows)
          Map<String, Object?>.from(row)
            ..remove('sync_rev')
            // Image files stay on the PC.
            ..updateAll((key, value) => key == 'image_path' ? null : value),
      ];
    }
    final dead = await db.query(
      'sync_tombstones',
      where: 'sync_rev > ? AND sync_rev <= ?',
      whereArgs: [since, rev],
    );
    final settingRows = await db.query('app_settings');
    return CatalogPull(
      settings: {
        for (final row in settingRows)
          if (isSharedSetting(row['key'] as String))
            row['key'] as String: row['value'] as String,
      },
      rev: rev,
      generation: await SyncMeta.generation(db),
      tables: tables,
      tombstones: [
        for (final row in dead)
          (table: row['table_name'] as String, id: row['row_id'] as String),
      ],
    );
  }

  /// Rows of [table] belonging to orders made since `?`.
  static String _recentColumn(String table) => switch (table) {
    'orders' => 'created_at >= ?',
    'order_items' =>
      'order_id IN (SELECT id FROM orders WHERE created_at >= ?)',
    'kots' => 'created_at >= ?',
    _ => 'kot_id IN (SELECT id FROM kots WHERE created_at >= ?)',
  };

  /// Phone side: stores the PC's shared settings. Returns true when any
  /// changed, so the app reloads its settings.
  static Future<bool> applySettings(
    DatabaseExecutor txn,
    CatalogPull pull,
  ) async {
    var changed = false;
    for (final entry in pull.settings.entries) {
      if (!isSharedSetting(entry.key)) continue;
      final current = await txn.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: [entry.key],
      );
      if (current.isNotEmpty && current.first['value'] == entry.value) {
        continue;
      }
      await txn.insert('app_settings', {
        'key': entry.key,
        'value': entry.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      changed = true;
    }
    return changed;
  }

  /// Phone side: the PC is the source of truth for these tables. Local rows
  /// that clash on a unique name (another id with the same username,
  /// category name, short code or barcode) give way to the PC's.
  static Future<void> apply(DatabaseExecutor txn, CatalogPull pull) async {
    for (final dead in pull.tombstones) {
      // Recipe lines are replaced whole when a recipe is saved; an app
      // price set back to the shop price is deleted.
      if (const {
        'product_categories',
        'recipe_lines',
        'channel_prices',
      }.contains(dead.table)) {
        await txn.delete(dead.table, where: 'id = ?', whereArgs: [dead.id]);
      }
    }
    for (final table in syncedDownTables) {
      final known = {
        for (final c in await txn.rawQuery('PRAGMA table_info($table)'))
          c['name'] as String,
      };
      for (final incoming in pull.tables[table] ?? const []) {
        final values = <String, Object?>{
          for (final e in incoming.entries)
            if (known.contains(e.key) &&
                !SyncWhitelist.ignoredColumns.contains(e.key))
              e.key: e.value,
        };
        final id = values['id'] as String;
        await _makeWay(txn, table, id, values);
        final updated = await txn.update(
          table,
          Map.of(values)..remove('id'),
          where: 'id = ?',
          whereArgs: [id],
        );
        if (updated == 0) await txn.insert(table, values);
      }
    }
  }

  static Future<void> _makeWay(
    DatabaseExecutor txn,
    String table,
    String id,
    Map<String, Object?> values,
  ) async {
    switch (table) {
      case 'users':
        // sales.user_id has no foreign key; old sales just lose the name.
        await txn.delete(
          'users',
          where: 'username = ? COLLATE NOCASE AND id != ?',
          whereArgs: [values['username'], id],
        );
      case 'product_categories':
        // Products refer to categories by name, so nothing else changes.
        await txn.delete(
          'product_categories',
          where: 'name = ? COLLATE NOCASE AND id != ?',
          whereArgs: [values['name'], id],
        );
      case 'products':
        // Products have sales history, so they are renamed, never deleted.
        final code = values['short_code'];
        final clashes = await txn.query(
          'products',
          columns: ['id', 'short_code'],
          where: 'short_code = ? AND id != ?',
          whereArgs: [code, id],
        );
        for (final row in clashes) {
          final other = row['id'] as String;
          await txn.update(
            'products',
            {
              'short_code':
                  '$code~${other.length > 4 ? other.substring(other.length - 4) : other}',
            },
            where: 'id = ?',
            whereArgs: [other],
          );
        }
        final barcode = values['barcode'];
        if (barcode is String && barcode.isNotEmpty) {
          await txn.update(
            'products',
            {'barcode': null},
            where: 'barcode = ? AND id != ?',
            whereArgs: [barcode, id],
          );
        }
    }
  }
}
