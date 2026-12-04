import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../domain/stock_unit.dart';

class IngredientUse {
  const IngredientUse({
    required this.id,
    required this.name,
    required this.unit,
    required this.usedQuantity,
    required this.wastedQuantity,
    required this.countedLoss,
    required this.costCents,
  });

  final String id;
  final String name;
  final StockUnit unit;

  /// Base units taken by sold dishes (net of voids).
  final int usedQuantity;
  final int wastedQuantity;

  /// Missing at stock counts (negative = more found than expected).
  final int countedLoss;

  /// Per kg / litre / piece.
  final int costCents;

  int get usedCents => unit.costOf(usedQuantity, costCents);
  int get wastedCents => unit.costOf(wastedQuantity, costCents);
  int get countedLossCents => unit.costOf(countedLoss, costCents);
  int get totalCents => usedCents + wastedCents + countedLossCents;
}

class DishCost {
  const DishCost({
    required this.id,
    required this.name,
    required this.sold,
    required this.salesCents,
    required this.unitCostCents,
  });

  final String id;
  final String name;
  final int sold;

  /// Net of tax where the bill was a GST bill.
  final int salesCents;
  final int unitCostCents;

  int get costCents => unitCostCents * sold;

  /// Share of the dish's sales spent on ingredients (0–100+).
  double get foodCostPercent =>
      salesCents == 0 ? 0 : costCents * 100 / salesCents;
}

class ReorderSuggestion {
  const ReorderSuggestion({
    required this.id,
    required this.name,
    required this.unit,
    required this.stock,
    required this.dailyUse,
    required this.suggestedQuantity,
  });

  final String id;
  final String name;
  final StockUnit unit;
  final int stock;
  final double dailyUse;
  final int suggestedQuantity;

  double get daysLeft => dailyUse <= 0 ? double.infinity : stock / dailyUse;
}

class FoodCostReport {
  const FoodCostReport({
    required this.foodSalesCents,
    required this.ingredients,
    required this.dishes,
    required this.reorder,
  });

  /// Sales of dishes that have a recipe.
  final int foodSalesCents;
  final List<IngredientUse> ingredients;
  final List<DishCost> dishes;
  final List<ReorderSuggestion> reorder;

  /// What the recipes say the sold dishes should have used.
  int get theoreticalCents => ingredients.fold(0, (s, i) => s + i.usedCents);
  int get wastageCents => ingredients.fold(0, (s, i) => s + i.wastedCents);
  int get countedLossCents =>
      ingredients.fold(0, (s, i) => s + i.countedLossCents);

  /// Recipes plus wastage plus what stock counts found missing.
  int get actualCents => theoreticalCents + wastageCents + countedLossCents;

  double percentOf(int cents) =>
      foodSalesCents == 0 ? 0 : cents * 100 / foodSalesCents;
}

/// Food cost: what the recipes say sold dishes used, what was wasted or
/// went missing at stock counts, against food sales. Ingredient costs are
/// today's average cost prices.
class FoodCostService {
  FoodCostService({required this.database});

  final AppDatabase database;

  Future<FoodCostReport> report({
    required DateTime from,
    required DateTime to,
    int coverDays = 7,
    int warnDays = 3,
    DateTime? now,
  }) async {
    final db = await database.database;
    final args = [from.toIso8601String(), to.toIso8601String()];

    final dishes = await db.rawQuery('''
      SELECT p.id, p.name, p.cost_price_cents,
             SUM(si.quantity - si.returned_quantity) AS sold,
             SUM(CASE WHEN si.quantity = 0 THEN 0 ELSE
               COALESCE(si.taxable_cents, si.total_cents)
               * (si.quantity - si.returned_quantity) / si.quantity END)
               AS sales
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      INNER JOIN products p ON p.id = si.product_id
      WHERE s.status != 'voided' AND s.created_at >= ? AND s.created_at < ?
        AND EXISTS (SELECT 1 FROM recipe_lines r WHERE r.product_id = p.id)
      GROUP BY p.id
      ORDER BY sales DESC
    ''', args);

    final moves = await db.rawQuery('''
      SELECT p.id, p.name, p.unit, p.cost_price_cents,
        SUM(CASE WHEN m.movement_type IN ('consumption', 'consumption_void')
                 THEN -m.quantity ELSE 0 END) AS used,
        SUM(CASE WHEN m.movement_type = 'wastage'
                 THEN -m.quantity ELSE 0 END) AS wasted,
        SUM(CASE WHEN m.movement_type = 'stock_count'
                 THEN -m.quantity ELSE 0 END) AS lost
      FROM stock_movements m
      INNER JOIN products p ON p.id = m.product_id
      WHERE m.created_at >= ? AND m.created_at < ?
        AND m.movement_type IN
          ('consumption', 'consumption_void', 'wastage', 'stock_count')
      GROUP BY p.id
    ''', args);

    final ingredients = [
      for (final row in moves)
        IngredientUse(
          id: row.stringOf('id'),
          name: row.stringOf('name'),
          unit: StockUnit.parse(row.stringOrNull('unit')),
          usedQuantity: row.intOf('used'),
          wastedQuantity: row.intOf('wasted'),
          countedLoss: row.intOf('lost'),
          costCents: row.intOf('cost_price_cents'),
        ),
    ]..sort((a, b) => b.totalCents.compareTo(a.totalCents));

    return FoodCostReport(
      foodSalesCents: dishes.fold(0, (s, r) => s + r.intOf('sales')),
      ingredients: ingredients,
      dishes: [
        for (final row in dishes)
          DishCost(
            id: row.stringOf('id'),
            name: row.stringOf('name'),
            sold: row.intOf('sold'),
            salesCents: row.intOf('sales'),
            unitCostCents: row.intOf('cost_price_cents'),
          ),
      ],
      reorder: await _reorder(
        now ?? DateTime.now(),
        coverDays: coverDays,
        warnDays: warnDays,
      ),
    );
  }

  /// Ingredients that run out within [warnDays] at the last 14 days' pace,
  /// with how much to buy for [coverDays].
  Future<List<ReorderSuggestion>> _reorder(
    DateTime now, {
    required int coverDays,
    required int warnDays,
  }) async {
    final db = await database.database;
    const window = 14;
    final since = now.subtract(const Duration(days: window)).toIso8601String();
    final rows = await db.rawQuery(
      '''
      SELECT p.id, p.name, p.unit, p.stock_quantity,
             -SUM(m.quantity) AS used
      FROM stock_movements m
      INNER JOIN products p ON p.id = m.product_id
      WHERE p.is_active = 1 AND m.created_at >= ?
        AND m.movement_type IN ('consumption', 'consumption_void', 'wastage')
      GROUP BY p.id
      HAVING used > 0
      ''',
      [since],
    );
    final out = <ReorderSuggestion>[];
    for (final row in rows) {
      final daily = row.intOf('used') / window;
      final stock = row.intOf('stock_quantity');
      if (stock >= daily * warnDays) continue;
      out.add(
        ReorderSuggestion(
          id: row.stringOf('id'),
          name: row.stringOf('name'),
          unit: StockUnit.parse(row.stringOrNull('unit')),
          stock: stock,
          dailyUse: daily,
          suggestedQuantity: (daily * coverDays - stock).ceil().clamp(
            0,
            1 << 31,
          ),
        ),
      );
    }
    out.sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
    return out;
  }
}
