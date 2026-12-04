import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../../core/sync/sync_change.dart';
import '../../../core/sync/sync_outbox.dart';
import '../../channels/domain/sales_channel.dart';
import '../domain/restaurant.dart';

/// A dish as it stands in the cart, to save on an order.
class OrderLineDraft {
  const OrderLineDraft({
    required this.productId,
    required this.productName,
    required this.unitPriceCents,
    required this.quantity,
    this.notes,
  });

  final String productId;
  final String productName;
  final int unitPriceCents;
  final int quantity;
  final String? notes;
}

/// Category setting: its dishes are not sent to the kitchen (drinks from
/// the fridge, packaged goods).
const noKitchenStation = '-';

/// Orders, kitchen tickets and the restaurant setup (stations, tables).
///
/// Every change is recorded for the PC when this device is a paired phone;
/// the PC sends everyone's orders back down, so all tills and kitchen
/// screens see the same tables.
class OrderService {
  OrderService({required this.database, DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final AppDatabase database;
  final DateTime Function() _now;
  static const _uuid = Uuid();

  // ---------------------------------------------------------------- setup

  Future<List<KitchenStation>> stations() async {
    final db = await database.database;
    final rows = await db.query(
      'kitchen_stations',
      where: 'is_active = 1',
      orderBy: 'sort_order, name COLLATE NOCASE',
    );
    return rows.map(KitchenStation.fromRow).toList();
  }

  Future<void> saveStation({
    String? id,
    required String name,
    String? printerName,
  }) async {
    final db = await database.database;
    final now = _now().toIso8601String();
    final printer = (printerName?.trim().isEmpty ?? true)
        ? null
        : printerName!.trim();
    if (id == null) {
      final count = await _count(db, 'kitchen_stations');
      await db.insert('kitchen_stations', {
        'id': _uuid.v4(),
        'name': name.trim(),
        'printer_name': printer,
        'sort_order': count,
        'created_at': now,
        'updated_at': now,
      });
    } else {
      await db.update(
        'kitchen_stations',
        {'name': name.trim(), 'printer_name': printer, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  Future<void> removeStation(String id) async {
    final db = await database.database;
    await db.transaction((txn) async {
      await txn.update(
        'kitchen_stations',
        {'is_active': 0, 'updated_at': _now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'product_categories',
        {'station_id': null},
        where: 'station_id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<List<DiningTable>> tables() async {
    final db = await database.database;
    final rows = await db.query(
      'dining_tables',
      where: 'is_active = 1',
      orderBy: 'area COLLATE NOCASE, sort_order, name COLLATE NOCASE',
    );
    return rows.map(DiningTable.fromRow).toList();
  }

  Future<void> saveTable({
    String? id,
    required String name,
    String area = '',
    int seats = 4,
  }) async {
    final db = await database.database;
    final now = _now().toIso8601String();
    if (id == null) {
      final count = await _count(db, 'dining_tables');
      await db.insert('dining_tables', {
        'id': _uuid.v4(),
        'name': name.trim(),
        'area': area.trim(),
        'seats': seats,
        'sort_order': count,
        'created_at': now,
        'updated_at': now,
      });
    } else {
      await db.update(
        'dining_tables',
        {
          'name': name.trim(),
          'area': area.trim(),
          'seats': seats,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  /// Adds tables `<prefix>1` … `<prefix>count` after the existing ones.
  Future<void> addTables(
    int count, {
    String prefix = 'T',
    String area = '',
  }) async {
    final existing = (await tables()).map((t) => t.name.toLowerCase()).toSet();
    var n = 1;
    for (var added = 0; added < count; n++) {
      final name = '$prefix$n';
      if (existing.contains(name.toLowerCase())) continue;
      await saveTable(name: name, area: area);
      added++;
    }
  }

  Future<void> removeTable(String id) async {
    final db = await database.database;
    await db.update(
      'dining_tables',
      {'is_active': 0, 'updated_at': _now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Category name → station id ([noKitchenStation], or null for the first
  /// station).
  Future<Map<String, String?>> categoryStations() async {
    final db = await database.database;
    final rows = await db.query(
      'product_categories',
      columns: ['name', 'station_id'],
      where: 'is_active = 1',
      orderBy: 'sort_order, name COLLATE NOCASE',
    );
    return {
      for (final row in rows)
        row.stringOf('name'): row.stringOrNull('station_id'),
    };
  }

  Future<void> setCategoryStation(String category, String? stationId) async {
    final db = await database.database;
    await db.update(
      'product_categories',
      {'station_id': stationId},
      where: 'name = ? COLLATE NOCASE',
      whereArgs: [category],
    );
  }

  // --------------------------------------------------------------- orders

  /// Open orders, oldest first, with their dishes.
  Future<List<RestaurantOrder>> openOrders() async {
    final db = await database.database;
    final rows = await db.query(
      'orders',
      where: "status = 'open'",
      orderBy: 'created_at',
    );
    return [for (final row in rows) await _withLines(db, row)];
  }

  Future<RestaurantOrder?> order(String id) async {
    final db = await database.database;
    final rows = await db.query(
      'orders',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _withLines(db, rows.first);
  }

  /// The open order on [tableId], if any.
  Future<RestaurantOrder?> openOrderForTable(String tableId) async {
    final db = await database.database;
    final rows = await db.query(
      'orders',
      where: "status = 'open' AND table_id = ?",
      whereArgs: [tableId],
      orderBy: 'created_at',
      limit: 1,
    );
    return rows.isEmpty ? null : _withLines(db, rows.first);
  }

  Future<RestaurantOrder> _withLines(
    DatabaseExecutor db,
    Map<String, Object?> row,
  ) async {
    final lines = await db.query(
      'order_items',
      where: 'order_id = ? AND (quantity > 0 OR sent_quantity > 0)',
      whereArgs: [row['id']],
      orderBy: 'created_at',
    );
    return RestaurantOrder.fromRow(row, lines.map(OrderLine.fromRow).toList());
  }

  Future<RestaurantOrder> create({
    required OrderType type,
    DiningTable? table,
    String? customerName,
    int covers = 0,
    String? userId,
    SalesChannel? channel,
    String? externalOrderId,
    String? upstreamId,
    ChannelOrderStatus? channelStatus,
    String? notes,
  }) async {
    final db = await database.database;
    final id = _uuid.v4();
    await db.transaction((txn) async {
      final now = _now();
      await txn.insert('orders', {
        'id': id,
        'order_number': await _nextNumber(txn, 'orders', 'order_number', now),
        'order_type': type.dbValue,
        'table_id': table?.id,
        'table_name': table?.name,
        'covers': covers,
        'customer_name': (customerName?.trim().isEmpty ?? true)
            ? null
            : customerName!.trim(),
        'status': OrderStatus.open.name,
        'user_id': userId,
        'notes': notes,
        'channel_id': channel?.id,
        'channel_name': channel?.name,
        'external_order_id': (externalOrderId?.trim().isEmpty ?? true)
            ? null
            : externalOrderId!.trim(),
        'upstream_id': upstreamId,
        'channel_status': channelStatus?.dbValue,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
      await _recordOrder(txn, id);
    });
    return (await order(id))!;
  }

  /// Makes the order's dishes match [drafts] (one line per product). Dishes
  /// taken off stay as quantity 0 until the kitchen is told.
  Future<void> saveLines(String orderId, List<OrderLineDraft> drafts) async {
    final db = await database.database;
    await db.transaction((txn) async {
      await _saveLines(txn, orderId, drafts);
      await _recordOrder(txn, orderId);
    });
  }

  Future<void> _saveLines(
    Transaction txn,
    String orderId,
    List<OrderLineDraft> drafts,
  ) async {
    final now = _now().toIso8601String();
    final existing = {
      for (final row in await txn.query(
        'order_items',
        where: 'order_id = ?',
        whereArgs: [orderId],
      ))
        row.stringOf('product_id'): row,
    };
    final seen = <String>{};
    for (final draft in drafts) {
      seen.add(draft.productId);
      final notes = (draft.notes?.trim().isEmpty ?? true)
          ? null
          : draft.notes!.trim();
      final row = existing[draft.productId];
      if (row == null) {
        if (draft.quantity <= 0) continue;
        await txn.insert('order_items', {
          'id': _uuid.v4(),
          'order_id': orderId,
          'product_id': draft.productId,
          'product_name': draft.productName,
          'unit_price_cents': draft.unitPriceCents,
          'quantity': draft.quantity,
          'notes': notes,
          'created_at': now,
          'updated_at': now,
        });
      } else if (row.intOf('quantity') != draft.quantity ||
          row.stringOrNull('notes') != notes ||
          row.intOf('unit_price_cents') != draft.unitPriceCents) {
        await txn.update(
          'order_items',
          {
            'quantity': draft.quantity,
            'notes': notes,
            'unit_price_cents': draft.unitPriceCents,
            'product_name': draft.productName,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
    for (final entry in existing.entries) {
      if (seen.contains(entry.key) || entry.value.intOf('quantity') == 0) {
        continue;
      }
      await txn.update(
        'order_items',
        {'quantity': 0, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [entry.value['id']],
      );
    }
    final total = await txn.rawQuery(
      'SELECT SUM(unit_price_cents * quantity) AS total FROM order_items '
      'WHERE order_id = ?',
      [orderId],
    );
    await txn.update(
      'orders',
      {'total_cents': total.first.intOf('total'), 'updated_at': now},
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  /// Saves [drafts] and makes tickets for what the kitchen does not know
  /// yet: one per station for new dishes, and one per station for dishes
  /// taken off after they were sent. Returns the new tickets (to print).
  Future<List<Kot>> sendToKitchen(
    String orderId, {
    List<OrderLineDraft>? drafts,
  }) async {
    final db = await database.database;
    final ids = <String>[];
    await db.transaction((txn) async {
      if (drafts != null) await _saveLines(txn, orderId, drafts);
      ids.addAll(await _makeTickets(txn, orderId));
      await _recordOrder(txn, orderId, kotIds: ids);
    });
    return _kots(db, ids);
  }

  /// Bills the order: saves the last changes, sends what is left to the
  /// kitchen and closes the order with its sale.
  Future<List<Kot>> closeWithSale(
    String orderId, {
    required List<OrderLineDraft> drafts,
    required String saleId,
  }) async {
    final db = await database.database;
    final ids = <String>[];
    await db.transaction((txn) async {
      await _saveLines(txn, orderId, drafts);
      ids.addAll(await _makeTickets(txn, orderId));
      final now = _now().toIso8601String();
      await txn.update(
        'orders',
        {
          'status': OrderStatus.billed.name,
          'sale_id': saleId,
          'closed_at': now,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordOrder(txn, orderId, kotIds: ids);
    });
    return _kots(db, ids);
  }

  /// Cancels the order; the kitchen gets cancellation tickets for anything
  /// already sent.
  Future<List<Kot>> cancel(String orderId) async {
    final db = await database.database;
    final ids = <String>[];
    await db.transaction((txn) async {
      await _saveLines(txn, orderId, const []);
      ids.addAll(await _makeTickets(txn, orderId));
      final now = _now().toIso8601String();
      await txn.update(
        'orders',
        {
          'status': OrderStatus.cancelled.name,
          'closed_at': now,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordOrder(txn, orderId, kotIds: ids);
    });
    return _kots(db, ids);
  }

  Future<void> setChannelStatus(
    String orderId,
    ChannelOrderStatus status,
  ) async {
    final db = await database.database;
    await db.transaction((txn) async {
      await txn.update(
        'orders',
        {
          'channel_status': status.dbValue,
          'updated_at': _now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordOrder(txn, orderId);
    });
  }

  /// Moves an open order to another table.
  Future<void> moveToTable(String orderId, DiningTable table) async {
    final db = await database.database;
    await db.transaction((txn) async {
      await txn.update(
        'orders',
        {
          'table_id': table.id,
          'table_name': table.name,
          'order_type': OrderType.dineIn.dbValue,
          'updated_at': _now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      await _recordOrder(txn, orderId);
    });
  }

  Future<List<String>> _makeTickets(Transaction txn, String orderId) async {
    final orderRow = (await txn.query(
      'orders',
      where: 'id = ?',
      whereArgs: [orderId],
      limit: 1,
    )).first;
    final label = RestaurantOrder.fromRow(orderRow).label;
    final lines = await txn.rawQuery(
      '''
      SELECT oi.*, c.station_id
      FROM order_items oi
      LEFT JOIN products p ON p.id = oi.product_id
      LEFT JOIN product_categories c ON c.name = p.category COLLATE NOCASE
      WHERE oi.order_id = ? AND oi.quantity != oi.sent_quantity
      ORDER BY oi.created_at
      ''',
      [orderId],
    );
    if (lines.isEmpty) return const [];
    final stationRows = await txn.query(
      'kitchen_stations',
      where: 'is_active = 1',
      orderBy: 'sort_order, name COLLATE NOCASE',
    );
    final stationsById = {
      for (final row in stationRows) row.stringOf('id'): row,
    };
    final firstStation = stationRows.firstOrNull;

    // (station id or '', is cancel) → lines
    final groups = <(String, bool), List<Map<String, Object?>>>{};
    for (final line in lines) {
      var station = line.stringOrNull('station_id');
      if (station == noKitchenStation) continue;
      if (station == null || !stationsById.containsKey(station)) {
        station = firstStation?.stringOf('id') ?? '';
      }
      final change = line.intOf('quantity') - line.intOf('sent_quantity');
      groups.putIfAbsent((station, change < 0), () => []).add(line);
    }

    final now = _now();
    final ids = <String>[];
    for (final entry in groups.entries) {
      final (stationId, isCancel) = entry.key;
      final station = stationsById[stationId];
      final kotId = _uuid.v4();
      await txn.insert('kots', {
        'id': kotId,
        'order_id': orderId,
        'kot_number': await _nextNumber(txn, 'kots', 'kot_number', now),
        'station_id': stationId.isEmpty ? null : stationId,
        'station_name': station?.stringOf('name'),
        'order_label': label,
        'is_cancel': isCancel ? 1 : 0,
        'status': KotStatus.pending.dbValue,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
      for (final line in entry.value) {
        await txn.insert('kot_items', {
          'id': _uuid.v4(),
          'kot_id': kotId,
          'order_item_id': line['id'],
          'product_name': line['product_name'],
          'quantity': line.intOf('quantity') - line.intOf('sent_quantity'),
          'notes': line['notes'],
        });
      }
      ids.add(kotId);
    }
    await txn.rawUpdate(
      'UPDATE order_items SET sent_quantity = quantity, updated_at = ? '
      'WHERE order_id = ? AND quantity != sent_quantity',
      [now.toIso8601String(), orderId],
    );
    return ids;
  }

  // -------------------------------------------------------------- kitchen

  /// Tickets for the kitchen screen: everything not served yet, plus what
  /// was served in the last [servedWithin] (to recall a mistaken bump).
  Future<List<Kot>> kitchenTickets({
    String? stationId,
    Duration servedWithin = const Duration(minutes: 30),
  }) async {
    final db = await database.database;
    final since = _now().subtract(servedWithin).toIso8601String();
    final rows = await db.query(
      'kots',
      where:
          "(status IN ('new', 'preparing', 'ready') OR "
          "(status = 'served' AND updated_at >= ?))"
          '${stationId == null ? '' : ' AND station_id = ?'}',
      whereArgs: [since, ?stationId],
      orderBy: 'created_at',
    );
    return _kotsFromRows(db, rows);
  }

  /// Tickets of one order, newest first (to reprint).
  Future<List<Kot>> ticketsForOrder(String orderId) async {
    final db = await database.database;
    final rows = await db.query(
      'kots',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'created_at DESC',
    );
    return _kotsFromRows(db, rows);
  }

  Future<void> setKotStatus(String kotId, KotStatus status) async {
    final db = await database.database;
    await db.transaction((txn) async {
      final now = _now().toIso8601String();
      await txn.update(
        'kots',
        {'status': status.dbValue, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [kotId],
      );
      await SyncOutbox.record(
        txn,
        kind: 'kitchen',
        sets: [
          SyncSet('kots', kotId, {'status': status.dbValue, 'updated_at': now}),
        ],
      );
    });
  }

  Future<List<Kot>> _kots(DatabaseExecutor db, List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await db.query(
      'kots',
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
      orderBy: 'created_at, kot_number',
    );
    return _kotsFromRows(db, rows);
  }

  Future<List<Kot>> _kotsFromRows(
    DatabaseExecutor db,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return const [];
    final ids = [for (final row in rows) row.stringOf('id')];
    final items = await db.query(
      'kot_items',
      where: 'kot_id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
    );
    final byKot = <String, List<KotLine>>{};
    for (final item in items) {
      byKot
          .putIfAbsent(item.stringOf('kot_id'), () => [])
          .add(
            KotLine(
              productName: item.stringOf('product_name'),
              quantity: item.intOf('quantity'),
              notes: item.stringOrNull('notes'),
            ),
          );
    }
    return [
      for (final row in rows)
        Kot.fromRow(row, byKot[row.stringOf('id')] ?? const []),
    ];
  }

  // -------------------------------------------------------------- helpers

  /// Today's next number on this device: `12`, or `M1-12` on a paired
  /// phone. Numbers restart every day.
  Future<String> _nextNumber(
    DatabaseExecutor txn,
    String table,
    String column,
    DateTime now,
  ) async {
    final prefix = SyncOutbox.invoicePrefix;
    final dayStart = DateTime(now.year, now.month, now.day).toIso8601String();
    final rows = await txn.rawQuery(
      '''
      SELECT MAX(CAST(SUBSTR($column, ?) AS INTEGER)) AS last
      FROM $table
      WHERE created_at >= ? AND ${prefix.isEmpty ? "$column NOT LIKE '%-%'" : '$column LIKE ?'}
      ''',
      [prefix.length + 1, dayStart, if (prefix.isNotEmpty) '$prefix%'],
    );
    return '$prefix${rows.first.intOf('last') + 1}';
  }

  Future<int> _count(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery('SELECT COUNT(*) AS n FROM $table');
    return rows.first.intOf('n');
  }

  /// Sends the order with all its lines (and any new tickets) to the PC.
  Future<void> _recordOrder(
    Transaction txn,
    String orderId, {
    List<String> kotIds = const [],
  }) async {
    if (!SyncOutbox.enabled) return;
    final itemIds = await txn.query(
      'order_items',
      columns: ['id'],
      where: 'order_id = ?',
      whereArgs: [orderId],
    );
    final kotItemIds = kotIds.isEmpty
        ? const <Map<String, Object?>>[]
        : await txn.query(
            'kot_items',
            columns: ['id'],
            where: 'kot_id IN (${List.filled(kotIds.length, '?').join(',')})',
            whereArgs: kotIds,
          );
    await SyncOutbox.record(
      txn,
      kind: 'order',
      rows: [
        await SyncOutbox.rowOf(
          txn,
          'orders',
          orderId,
          mode: SyncRowMode.upsert,
        ),
        for (final row in itemIds)
          await SyncOutbox.rowOf(
            txn,
            'order_items',
            row.stringOf('id'),
            mode: SyncRowMode.upsert,
          ),
        for (final id in kotIds)
          await SyncOutbox.rowOf(
            txn,
            'kots',
            id,
            mode: SyncRowMode.insertIgnore,
          ),
        for (final row in kotItemIds)
          await SyncOutbox.rowOf(
            txn,
            'kot_items',
            row.stringOf('id'),
            mode: SyncRowMode.insertIgnore,
          ),
      ],
    );
  }
}
