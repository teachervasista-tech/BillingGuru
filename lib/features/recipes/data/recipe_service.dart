import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../../core/sync/sync_change.dart';
import '../../../core/sync/sync_outbox.dart';
import '../domain/stock_unit.dart';

/// One ingredient of a dish, per portion.
class RecipeLine {
  const RecipeLine({
    required this.ingredientId,
    required this.ingredientName,
    required this.unit,
    required this.quantity,
    required this.costCents,
  });

  final String ingredientId;
  final String ingredientName;
  final StockUnit unit;

  /// In the ingredient's base unit (g, ml or pieces).
  final double quantity;

  /// Ingredient cost per kg / litre / piece.
  final int costCents;

  int get lineCostCents => unit.costOf(quantity, costCents);
}

/// A product that can go into recipes.
class IngredientOption {
  const IngredientOption({
    required this.id,
    required this.name,
    required this.unit,
    required this.costCents,
    required this.stock,
  });

  final String id;
  final String name;
  final StockUnit unit;
  final int costCents;
  final int stock;
}

/// What selling (or voiding) a bill did to ingredient stock, for sync.
class ConsumptionChange {
  const ConsumptionChange(this.movementIds, this.deltas);

  final List<String> movementIds;
  final List<SyncDelta> deltas;

  static const none = ConsumptionChange([], []);
}

/// Recipes (which ingredients a dish uses), the ingredient stock they use
/// up when dishes are sold, and the dish cost that follows from them.
class RecipeService {
  RecipeService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  Future<List<RecipeLine>> recipe(String productId) async {
    final db = await database.database;
    return _recipe(db, productId);
  }

  static Future<List<RecipeLine>> _recipe(
    DatabaseExecutor db,
    String productId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT r.ingredient_id, r.quantity, p.name, p.unit, p.cost_price_cents
      FROM recipe_lines r
      INNER JOIN products p ON p.id = r.ingredient_id
      WHERE r.product_id = ?
      ORDER BY r.sort_order, p.name COLLATE NOCASE
      ''',
      [productId],
    );
    return [
      for (final row in rows)
        RecipeLine(
          ingredientId: row.stringOf('ingredient_id'),
          ingredientName: row.stringOf('name'),
          unit: StockUnit.parse(row.stringOrNull('unit')),
          quantity: (row['quantity'] as num?)?.toDouble() ?? 0,
          costCents: row.intOf('cost_price_cents'),
        ),
    ];
  }

  /// Ingredients (and other stocked products) a recipe can use.
  Future<List<IngredientOption>> ingredients({String? excludeId}) async {
    final db = await database.database;
    final rows = await db.query(
      'products',
      where:
          "is_active = 1 AND (kind = 'ingredient' OR track_stock = 1)"
          '${excludeId == null ? '' : ' AND id != ?'}',
      whereArgs: [?excludeId],
      orderBy: "kind = 'ingredient' DESC, name COLLATE NOCASE",
    );
    return [
      for (final row in rows)
        IngredientOption(
          id: row.stringOf('id'),
          name: row.stringOf('name'),
          unit: StockUnit.parse(row.stringOrNull('unit')),
          costCents: row.intOf('cost_price_cents'),
          stock: row.intOf('stock_quantity'),
        ),
    ];
  }

  /// Product ids that have a recipe.
  Future<Set<String>> productsWithRecipes() async {
    final db = await database.database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT product_id FROM recipe_lines',
    );
    return {for (final row in rows) row.stringOf('product_id')};
  }

  /// Replaces the recipe of [productId] (ingredient id → quantity per
  /// portion in its base unit) and updates the dish's cost price.
  Future<int> saveRecipe(
    String productId,
    List<(String ingredientId, double quantity)> lines,
  ) async {
    final db = await database.database;
    var cost = 0;
    await db.transaction((txn) async {
      await txn.delete(
        'recipe_lines',
        where: 'product_id = ?',
        whereArgs: [productId],
      );
      final now = DateTime.now().toIso8601String();
      var order = 0;
      for (final (ingredientId, quantity) in lines) {
        if (quantity <= 0 || ingredientId == productId) continue;
        await txn.insert('recipe_lines', {
          'id': _uuid.v4(),
          'product_id': productId,
          'ingredient_id': ingredientId,
          'quantity': quantity,
          'sort_order': order++,
          'created_at': now,
          'updated_at': now,
        });
      }
      final changed = await refreshDishCosts(txn, productIds: [productId]);
      cost = changed[productId] ?? await _costOf(txn, productId);
      await _recordCosts(txn, changed);
    });
    return cost;
  }

  static Future<int> _costOf(DatabaseExecutor txn, String productId) async {
    final rows = await txn.query(
      'products',
      columns: ['cost_price_cents'],
      where: 'id = ?',
      whereArgs: [productId],
    );
    return rows.isEmpty ? 0 : rows.first.intOf('cost_price_cents');
  }

  /// Sets each dish's cost price to what its recipe costs now: for
  /// [productIds], or for every dish using one of [ingredientIds]. Returns
  /// the dishes whose cost changed, with the new cost.
  static Future<Map<String, int>> refreshDishCosts(
    DatabaseExecutor txn, {
    List<String> productIds = const [],
    List<String> ingredientIds = const [],
  }) async {
    final dishes = <String>{...productIds};
    if (ingredientIds.isNotEmpty) {
      final rows = await txn.query(
        'recipe_lines',
        columns: ['product_id'],
        where:
            'ingredient_id IN (${List.filled(ingredientIds.length, '?').join(',')})',
        whereArgs: ingredientIds,
      );
      dishes.addAll(rows.map((r) => r.stringOf('product_id')));
    }
    final changed = <String, int>{};
    for (final dish in dishes) {
      final lines = await _recipe(txn, dish);
      if (lines.isEmpty) continue;
      final cost = lines.fold<int>(0, (s, l) => s + l.lineCostCents);
      if (cost == await _costOf(txn, dish)) continue;
      await txn.update(
        'products',
        {'cost_price_cents': cost},
        where: 'id = ?',
        whereArgs: [dish],
      );
      changed[dish] = cost;
    }
    return changed;
  }

  static Future<void> _recordCosts(
    DatabaseExecutor txn,
    Map<String, int> changed,
  ) async {
    if (changed.isEmpty) return;
    await SyncOutbox.record(
      txn,
      kind: 'product',
      sets: [
        for (final e in changed.entries)
          SyncSet('products', e.key, {'cost_price_cents': e.value}),
      ],
    );
  }

  /// Sync sets for dish costs changed by [refreshDishCosts], to send with
  /// the change that caused them.
  static List<SyncSet> costSets(Map<String, int> changed) => [
    for (final e in changed.entries)
      SyncSet('products', e.key, {'cost_price_cents': e.value}),
  ];

  /// Takes the ingredients of the sold dishes out of stock (`consumption`
  /// movements). [items] are (product id, quantity sold).
  static Future<ConsumptionChange> consume(
    DatabaseExecutor txn, {
    required String saleId,
    required List<(String productId, int quantity)> items,
    required String createdAt,
  }) async {
    final used = <String, double>{};
    for (final (productId, quantity) in items) {
      final rows = await txn.query(
        'recipe_lines',
        columns: ['ingredient_id', 'quantity'],
        where: 'product_id = ?',
        whereArgs: [productId],
      );
      for (final row in rows) {
        final id = row.stringOf('ingredient_id');
        used[id] =
            (used[id] ?? 0) + ((row['quantity'] as num) * quantity).toDouble();
      }
    }
    return _move(
      txn,
      used: used,
      type: 'consumption',
      referenceId: saleId,
      idPrefix: '$saleId-use',
      createdAt: createdAt,
    );
  }

  /// Puts back the ingredients a voided bill took out of stock.
  static Future<ConsumptionChange> restoreForVoid(
    DatabaseExecutor txn, {
    required String saleId,
    required String createdAt,
  }) async {
    final rows = await txn.rawQuery(
      '''
      SELECT product_id, SUM(quantity) AS used
      FROM stock_movements
      WHERE reference_id = ? AND movement_type = 'consumption'
      GROUP BY product_id
      ''',
      [saleId],
    );
    return _move(
      txn,
      used: {
        for (final row in rows)
          row.stringOf('product_id'): row.intOf('used').toDouble(),
      },
      type: 'consumption_void',
      referenceId: saleId,
      idPrefix: '$saleId-unuse',
      // The sum is negative (taken out); moving minus it puts it back.
      createdAt: createdAt,
    );
  }

  static Future<ConsumptionChange> _move(
    DatabaseExecutor txn, {
    required Map<String, double> used,
    required String type,
    required String referenceId,
    required String idPrefix,
    required String createdAt,
  }) async {
    final ids = <String>[];
    final deltas = <SyncDelta>[];
    for (final entry in used.entries) {
      final quantity = -entry.value.round();
      if (quantity == 0) continue;
      final id = '$idPrefix-${entry.key}';
      await txn.rawUpdate(
        'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ?',
        [quantity, entry.key],
      );
      await txn.insert('stock_movements', {
        'id': id,
        'product_id': entry.key,
        'movement_type': type,
        'quantity': quantity,
        'reference_id': referenceId,
        'created_at': createdAt,
      });
      ids.add(id);
      deltas.add(SyncDelta('products', entry.key, 'stock_quantity', quantity));
    }
    return ConsumptionChange(ids, deltas);
  }
}
