import 'dart:async';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'sync_change.dart';

/// Phone side: records each local change in the `sync_outbox` table, in the
/// same transaction as the change itself, so nothing is lost if the app
/// stops before it reaches the PC.
///
/// Set up once at startup (and when pairing changes). While [enabled] is
/// false (the PC, or a phone that is not paired) [record] does nothing.
abstract final class SyncOutbox {
  static bool enabled = false;

  /// Put before this device's invoice numbers (e.g. `M1-`), so they never
  /// clash with the PC's or another phone's. Empty when not paired.
  static String invoicePrefix = '';

  /// Called after something was recorded, to start a sync soon.
  static void Function()? onRecorded;

  static const _uuid = Uuid();

  static Future<void> record(
    DatabaseExecutor txn, {
    required String kind,
    List<SyncRow> rows = const [],
    List<SyncDelta> deltas = const [],
    List<SyncSet> sets = const [],
  }) async {
    if (!enabled) return;
    await enqueue(
      txn,
      SyncChange(
        id: _uuid.v4(),
        kind: kind,
        createdAt: DateTime.now(),
        rows: rows,
        deltas: deltas,
        sets: sets,
      ),
    );
    final notify = onRecorded;
    // After the caller's transaction has had a chance to commit.
    if (notify != null) Timer(const Duration(milliseconds: 300), notify);
  }

  static Future<void> enqueue(DatabaseExecutor txn, SyncChange change) async {
    await txn.insert('sync_outbox', {
      'id': change.id,
      'kind': change.kind,
      'payload_json': change.encode(),
      'created_at': change.createdAt.toIso8601String(),
      'status': 'pending',
    });
  }

  /// The stored row, for sending as it is (every column).
  static Future<SyncRow> rowOf(
    DatabaseExecutor txn,
    String table,
    String id, {
    SyncRowMode mode = SyncRowMode.insert,
  }) async {
    final rows = await txn.query(
      table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('$table $id not found for sync.');
    final values = Map<String, Object?>.from(rows.first)
      ..removeWhere((key, _) => SyncWhitelist.ignoredColumns.contains(key));
    return SyncRow(table, mode, values);
  }
}
