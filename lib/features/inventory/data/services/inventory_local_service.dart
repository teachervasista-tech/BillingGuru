import 'package:sqflite/sqflite.dart';

import '../../../../core/sync/sync_change.dart';
import '../../../../core/sync/sync_outbox.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/migrations.dart';
import '../../../checkout/domain/payment.dart';
import '../../../expenses/domain/expense.dart';
import '../../../recipes/data/recipe_service.dart';
import '../../../recipes/domain/stock_unit.dart';
import '../models/inventory_item.dart';
import '../../../../licensing/license_guard.dart';

class InventoryLocalService {
  InventoryLocalService({required this.database});

  final AppDatabase database;

  Future<List<InventoryItem>> getInventory({
    String search = '',
    bool includeInactive = false,
  }) async {
    final db = await database.database;
    final trimmedSearch = search.trim();

    final conditions = <String>[];
    final arguments = <Object?>[];

    if (!includeInactive) {
      conditions.add('p.is_active = ?');
      arguments.add(1);
    }

    if (trimmedSearch.isNotEmpty) {
      conditions.add('(p.name LIKE ? OR p.barcode LIKE ?)');
      arguments.add('%$trimmedSearch%');
      arguments.add('%$trimmedSearch%');
    }

    final rows = await db.rawQuery('''
      SELECT
        p.id,
        p.name,
        p.category,
        p.barcode,
        p.stock_quantity,
        p.price_cents,
        p.cost_price_cents,
        p.is_active,
        p.kind,
        p.unit,
        p.track_stock
      FROM products p
      ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      ORDER BY p.name COLLATE NOCASE ASC
      ''', arguments);

    return rows.map(_fromMap).toList();
  }

  /// Adds stock. When [unitCostCents] is given the product's cost price
  /// becomes the weighted average of existing and received stock, and with
  /// [recordExpense] a linked "Stock purchase" expense is created.
  Future<void> increaseStock({
    required String productId,
    required int quantity,
    int? unitCostCents,
    String? supplier,
    bool recordExpense = false,
    PaymentMethod paymentMethod = PaymentMethod.cash,
  }) async {
    LicenseGuard.ensureCanEdit();
    if (quantity <= 0) {
      throw ArgumentError('Quantity must be greater than zero.');
    }

    if (unitCostCents != null && unitCostCents < 0) {
      throw ArgumentError('Unit cost cannot be negative.');
    }

    final db = await database.database;
    final now = DateTime.now();

    await db.transaction((transaction) async {
      final rows = await transaction.query(
        'products',
        columns: ['name', 'stock_quantity', 'cost_price_cents', 'unit'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [productId],
        limit: 1,
      );

      if (rows.isEmpty) {
        throw Exception('Active product was not found.');
      }

      final row = rows.first;
      final oldStock = row['stock_quantity'] as int;
      final oldCost = row['cost_price_cents'] as int? ?? 0;
      var newCost = oldCost;
      if (unitCostCents != null) {
        newCost = oldStock > 0 && oldCost > 0
            ? ((oldStock * oldCost + quantity * unitCostCents) /
                      (oldStock + quantity))
                  .round()
            : unitCostCents;
      }

      await transaction.update(
        'products',
        {'stock_quantity': oldStock + quantity, 'cost_price_cents': newCost},
        where: 'id = ?',
        whereArgs: [productId],
      );

      // Grams and millilitres are costed per kg / litre.
      final unit = StockUnit.parse(row['unit'] as String?);
      String? expenseId;
      final totalCost = unit.costOf(quantity, unitCostCents ?? 0);
      if (recordExpense && totalCost > 0) {
        final expense = Expense(
          id: 'exp-${_movementId(productId, 'in')}',
          categoryId: stockPurchaseCategoryId,
          amountCents: totalCost,
          paymentMethod: paymentMethod,
          vendor: supplier,
          note: '${row['name']} x ${unit.format(quantity)}',
          expenseDate: now,
          createdAt: now,
        );
        await transaction.insert('expenses', expense.toMap());
        expenseId = expense.id;
      }

      final movementId = _movementId(productId, 'in');
      await transaction.insert('stock_movements', {
        'id': movementId,
        'product_id': productId,
        'movement_type': 'purchase',
        'quantity': quantity,
        'reference_id': null,
        'created_at': now.toIso8601String(),
        'unit_cost_cents': unitCostCents,
        'supplier': (supplier?.trim().isEmpty ?? true)
            ? null
            : supplier!.trim(),
        'expense_id': expenseId,
      }, conflictAlgorithm: ConflictAlgorithm.abort);

      // Dishes made with this ingredient now cost something else.
      final dishCosts = newCost == oldCost
          ? const <String, int>{}
          : await RecipeService.refreshDishCosts(
              transaction,
              ingredientIds: [productId],
            );

      if (SyncOutbox.enabled) {
        await SyncOutbox.record(
          transaction,
          kind: 'stock',
          rows: [
            if (expenseId != null)
              await SyncOutbox.rowOf(transaction, 'expenses', expenseId),
            await SyncOutbox.rowOf(transaction, 'stock_movements', movementId),
          ],
          deltas: [
            SyncDelta('products', productId, 'stock_quantity', quantity),
          ],
          sets: [
            if (unitCostCents != null)
              SyncSet('products', productId, {'cost_price_cents': newCost}),
            ...RecipeService.costSets(dishCosts),
          ],
        );
      }
    });
  }

  /// Takes stock out: a correction (`adjustment`) or food thrown away
  /// (`wastage`, with an optional reason in [note]).
  Future<void> decreaseStock({
    required String productId,
    required int quantity,
    bool wastage = false,
    String? note,
  }) async {
    LicenseGuard.ensureCanEdit();
    if (quantity <= 0) {
      throw ArgumentError('Quantity must be greater than zero.');
    }

    final db = await database.database;

    await db.transaction((transaction) async {
      final rows = await transaction.query(
        'products',
        columns: ['stock_quantity'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [productId],
        limit: 1,
      );

      if (rows.isEmpty) {
        throw Exception('Active product was not found.');
      }

      final currentStock = rows.first['stock_quantity'] as int;

      if (currentStock < quantity) {
        throw Exception('Cannot reduce stock below zero.');
      }

      await transaction.update(
        'products',
        {'stock_quantity': currentStock - quantity},
        where: 'id = ?',
        whereArgs: [productId],
      );

      final movementId = _movementId(productId, 'out');
      await transaction.insert('stock_movements', {
        'id': movementId,
        'product_id': productId,
        'movement_type': wastage ? 'wastage' : 'adjustment',
        'quantity': -quantity,
        'reference_id': null,
        'created_at': DateTime.now().toIso8601String(),
        'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);

      if (SyncOutbox.enabled) {
        await SyncOutbox.record(
          transaction,
          kind: 'stock',
          rows: [
            await SyncOutbox.rowOf(transaction, 'stock_movements', movementId),
          ],
          deltas: [
            SyncDelta('products', productId, 'stock_quantity', -quantity),
          ],
        );
      }
    });
  }

  /// Records a physical count: stock becomes [counted]; the difference is
  /// kept as a `stock_count` movement (food cost counts a shortfall as
  /// lost). Returns the difference (negative = missing).
  Future<int> countStock({
    required String productId,
    required int counted,
    String? note,
  }) async {
    LicenseGuard.ensureCanEdit();
    if (counted < 0) throw ArgumentError('A count cannot be negative.');
    final db = await database.database;
    var difference = 0;
    await db.transaction((transaction) async {
      final rows = await transaction.query(
        'products',
        columns: ['stock_quantity'],
        where: 'id = ?',
        whereArgs: [productId],
        limit: 1,
      );
      if (rows.isEmpty) throw Exception('Product was not found.');
      difference = counted - (rows.first['stock_quantity'] as int);
      if (difference == 0) return;
      await transaction.rawUpdate(
        'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ?',
        [difference, productId],
      );
      final movementId = _movementId(productId, 'count');
      await transaction.insert('stock_movements', {
        'id': movementId,
        'product_id': productId,
        'movement_type': 'stock_count',
        'quantity': difference,
        'reference_id': null,
        'created_at': DateTime.now().toIso8601String(),
        'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
      });
      if (SyncOutbox.enabled) {
        // A difference, not the count: sales on other tills still add up.
        await SyncOutbox.record(
          transaction,
          kind: 'stock',
          rows: [
            await SyncOutbox.rowOf(transaction, 'stock_movements', movementId),
          ],
          deltas: [
            SyncDelta('products', productId, 'stock_quantity', difference),
          ],
        );
      }
    });
    return difference;
  }

  InventoryItem _fromMap(Map<String, Object?> map) {
    return InventoryItem(
      productId: map['id'] as String,
      name: map['name'] as String,
      category: map['category'] as String? ?? 'Other',
      barcode: map['barcode'] as String? ?? '',
      stockQuantity: map['stock_quantity'] as int,
      priceCents: map['price_cents'] as int,
      costPriceCents: map['cost_price_cents'] as int? ?? 0,
      isActive: (map['is_active'] as int) == 1,
      kind: ProductKind.parse(map['kind'] as String?),
      unit: StockUnit.parse(map['unit'] as String?),
      trackStock: (map['track_stock'] as int? ?? 1) == 1,
    );
  }

  String _movementId(String productId, String direction) {
    return '$productId-$direction-'
        '${DateTime.now().microsecondsSinceEpoch}';
  }
}
