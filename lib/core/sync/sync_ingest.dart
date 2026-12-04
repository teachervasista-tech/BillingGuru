import 'package:sqflite/sqflite.dart';

import '../../features/products/data/product_category_service.dart';
import '../../licensing/license_guard.dart';
import '../database/app_database.dart';
import 'sync_change.dart';

/// Outcome of one pushed change.
enum IngestStatus {
  /// Written to the PC.
  applied,

  /// Already written by an earlier push (a retry); nothing to do.
  duplicate,

  /// Refused for good (e.g. a short code already used by another product);
  /// the phone shows the reason.
  failed,

  /// Not written now (e.g. the PC's license is read-only); send again later.
  retry,
}

class IngestResult {
  const IngestResult(this.id, this.status, [this.error]);

  final String id;
  final IngestStatus status;
  final String? error;

  Map<String, Object?> toJson() => {
    'id': id,
    'status': status.name,
    if (error != null) 'error': error,
  };

  factory IngestResult.fromJson(Map<String, Object?> json) => IngestResult(
    json['id'] as String,
    IngestStatus.values.byName(json['status'] as String),
    json['error'] as String?,
  );
}

/// A change the PC refuses to apply.
class SyncRejected implements Exception {
  const SyncRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

/// PC side: applies changes pushed by a paired phone, each in its own
/// transaction and exactly once (ids are remembered in `sync_applied`).
class SyncIngestService {
  SyncIngestService({required this.database});

  final AppDatabase database;
  final Map<String, Set<String>> _columns = {};

  Future<List<IngestResult>> applyAll(
    List<SyncChange> changes, {
    required String deviceId,
  }) async {
    return [
      for (final change in changes) await apply(change, deviceId: deviceId),
    ];
  }

  Future<IngestResult> apply(
    SyncChange change, {
    required String deviceId,
  }) async {
    if (!LicenseGuard.canEdit) {
      return IngestResult(
        change.id,
        IngestStatus.retry,
        'The PC is read-only (license ended). Changes will be sent when it '
        'is renewed.',
      );
    }
    final db = await database.database;
    try {
      return await db.transaction((txn) async {
        final seen = await txn.query(
          'sync_applied',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [change.id],
          limit: 1,
        );
        if (seen.isNotEmpty) {
          return IngestResult(change.id, IngestStatus.duplicate);
        }
        await _validate(txn, change);
        for (final row in change.rows) {
          await _writeRow(txn, row, deviceId);
        }
        for (final delta in change.deltas) {
          final count = await txn.rawUpdate(
            'UPDATE ${delta.table} SET ${delta.column} = '
            '${delta.column} + ? WHERE id = ?',
            [delta.by, delta.id],
          );
          if (count == 0) {
            throw SyncRejected('${_label(delta.table)} ${delta.id} not found.');
          }
        }
        for (final set in change.sets) {
          if (set.table == 'kots' && !await _kotMovesForward(txn, set)) {
            continue;
          }
          final count = await txn.update(
            set.table,
            set.values,
            where: 'id = ?',
            whereArgs: [set.id],
          );
          if (count == 0) {
            throw SyncRejected('${_label(set.table)} ${set.id} not found.');
          }
        }
        await txn.insert('sync_applied', {
          'id': change.id,
          'device_id': deviceId,
          'applied_at': DateTime.now().toIso8601String(),
        });
        return IngestResult(change.id, IngestStatus.applied);
      });
    } on SyncRejected catch (error) {
      return IngestResult(change.id, IngestStatus.failed, error.message);
    } on DatabaseException catch (error) {
      if (!_isConstraint(error)) rethrow;
      return IngestResult(change.id, IngestStatus.failed, _explain(error));
    }
  }

  /// Everything is checked before anything is written; table and column
  /// names are only ever taken from the whitelist or the real schema.
  Future<void> _validate(Transaction txn, SyncChange change) async {
    for (final row in change.rows) {
      if (!SyncWhitelist.rowTables.contains(row.table)) {
        throw SyncRejected('Not allowed to write ${row.table}.');
      }
      if (row.mode == SyncRowMode.upsert &&
          !SyncWhitelist.upsertTables.contains(row.table)) {
        throw SyncRejected('Not allowed to update ${row.table}.');
      }
      if (row.values['id'] is! String) {
        throw SyncRejected('A ${row.table} row has no id.');
      }
      await _checkColumns(txn, row.table, row.values.keys);
    }
    for (final delta in change.deltas) {
      if (!(SyncWhitelist.deltas[delta.table]?.contains(delta.column) ??
          false)) {
        throw SyncRejected('Not allowed to change ${delta.table}.');
      }
    }
    for (final set in change.sets) {
      final allowed = SyncWhitelist.sets[set.table];
      if (allowed == null || !set.values.keys.every(allowed.contains)) {
        throw SyncRejected('Not allowed to change ${set.table}.');
      }
    }
  }

  Future<void> _checkColumns(
    Transaction txn,
    String table,
    Iterable<String> names,
  ) async {
    final known = _columns[table] ??= {
      for (final c in await txn.rawQuery('PRAGMA table_info($table)'))
        c['name'] as String,
    };
    for (final name in names) {
      if (!known.contains(name)) {
        throw SyncRejected(
          'Unknown column $table.$name: update Katha Pustakam on the PC.',
        );
      }
    }
  }

  Future<void> _writeRow(Transaction txn, SyncRow row, String deviceId) async {
    final values = Map<String, Object?>.from(row.values)
      ..removeWhere((key, _) => SyncWhitelist.ignoredColumns.contains(key));
    final id = values['id'] as String;

    if (const {'sales', 'shifts', 'orders', 'kots'}.contains(row.table)) {
      values['device_id'] = deviceId;
    }
    if (row.table == 'orders' && row.mode == SyncRowMode.upsert) {
      // A billed or cancelled order is final: a late edit from a phone does
      // not reopen it.
      final current = await txn.query(
        'orders',
        columns: ['status'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (current.isNotEmpty && current.first['status'] != 'open') return;
    }
    if (row.table == 'products') {
      values['category'] = await ProductCategoryService.ensure(
        txn,
        values['category'] as String? ?? '',
      );
      // Image files stay on the phone.
      values.remove('image_path');
    }

    switch (row.mode) {
      case SyncRowMode.insert:
        await txn.insert(row.table, values);
      case SyncRowMode.insertIgnore:
        await txn.insert(
          row.table,
          values,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      case SyncRowMode.upsert:
        final existing = await txn.query(
          row.table,
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert(row.table, values);
        } else {
          // Stock only moves through deltas, never by copying a count.
          final update = Map<String, Object?>.from(values)
            ..remove('id')
            ..remove('stock_quantity');
          await txn.update(row.table, update, where: 'id = ?', whereArgs: [id]);
        }
    }
  }

  /// Kitchen tickets only move forward (new, preparing, ready, served), so
  /// a slow phone cannot undo a bump made on the kitchen screen. Cancelled
  /// is final.
  static Future<bool> _kotMovesForward(Transaction txn, SyncSet set) async {
    final next = set.values['status'];
    if (next is! String) return true;
    final rows = await txn.query(
      'kots',
      columns: ['status'],
      where: 'id = ?',
      whereArgs: [set.id],
      limit: 1,
    );
    if (rows.isEmpty) return true; // reported as not found
    const order = ['new', 'preparing', 'ready', 'served'];
    final current = rows.first['status'] as String;
    if (current == 'cancelled') return false;
    if (next == 'cancelled') return true;
    return order.indexOf(next) > order.indexOf(current);
  }

  static bool _isConstraint(DatabaseException error) =>
      error.toString().toLowerCase().contains('constraint');

  static String _explain(DatabaseException error) {
    final text = error.toString();
    if (text.contains('products.short_code')) {
      return 'Another product on the PC already uses this short code.';
    }
    if (text.contains('products.barcode') || text.contains('barcode')) {
      return 'Another product on the PC already uses this barcode.';
    }
    if (text.contains('invoice_number')) {
      return 'The PC already has a sale with this invoice number.';
    }
    if (text.contains('FOREIGN KEY')) {
      return 'It refers to something the PC does not have (e.g. a product '
          'that could not be sent).';
    }
    return 'The PC refused it: $text';
  }

  static String _label(String table) => switch (table) {
    'products' => 'Product',
    'sales' => 'Sale',
    'sale_items' => 'Sale item',
    _ => table,
  };
}
