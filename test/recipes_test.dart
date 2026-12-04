import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/sync/sync_catalog.dart';
import 'package:billing_guru/core/sync/sync_outbox.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/presentation/view_models/checkout_view_model.dart';
import 'package:billing_guru/features/inventory/data/services/inventory_local_service.dart';
import 'package:billing_guru/features/products/data/models/product.dart';
import 'package:billing_guru/features/products/data/models/product_mapper.dart';
import 'package:billing_guru/features/products/data/product_category_service.dart';
import 'package:billing_guru/features/recipes/data/food_cost_service.dart';
import 'package:billing_guru/features/recipes/data/recipe_service.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

/// Rice at 80.00 a kg, oil at 200.00 a litre, and a biryani made of both.
Future<void> _kitchen(AppDatabase database) async {
  final db = await database.database;
  await ProductCategoryService.ensure(db, 'Mains');
  for (final (id, name, kind, unit, price, cost, stock, track) in [
    ('rice', 'Basmati rice', 'ingredient', 'g', 0, 8000, 5000, 1),
    ('oil', 'Oil', 'ingredient', 'ml', 0, 20000, 2000, 1),
    ('biryani', 'Veg biryani', 'item', 'pcs', 20000, 0, 0, 0),
  ]) {
    await db.insert('products', {
      'id': id,
      'short_code': id.toUpperCase(),
      'name': name,
      'category': 'Mains',
      'price_cents': price,
      'cost_price_cents': cost,
      'tax_rate': 0,
      'stock_quantity': stock,
      'track_stock': track,
      'kind': kind,
      'unit': unit,
    });
  }
}

Future<int> _stock(AppDatabase database, String id) async {
  final db = await database.database;
  final row = (await db.query(
    'products',
    where: 'id = ?',
    whereArgs: [id],
  )).single;
  return row['stock_quantity'] as int;
}

Future<int> _cost(AppDatabase database, String id) async {
  final db = await database.database;
  final row = (await db.query(
    'products',
    where: 'id = ?',
    whereArgs: [id],
  )).single;
  return row['cost_price_cents'] as int;
}

void main() {
  late AppDatabase database;
  late RecipeService recipes;

  setUp(() async {
    database = createTestDatabase();
    recipes = RecipeService(database: database);
    await _kitchen(database);
  });
  tearDown(() async {
    SyncOutbox.enabled = false;
    await database.close();
  });

  Future<String> sellBiryani(int count) async {
    final container = await createTestContainer(database: database);
    addTearDown(container.dispose);
    final db = await database.database;
    final biryani = ProductMapper.fromMap(
      (await db.query('products', where: "id = 'biryani'")).single,
    );
    final cart = container.read(cartProvider.notifier);
    for (var i = 0; i < count; i++) {
      cart.addProduct(biryani);
    }
    final sale = await container
        .read(checkoutViewModelProvider.notifier)
        .recordSale(container.read(cartProvider), PaymentMethod.cash);
    return sale.id;
  }

  test('ingredients are hidden from the till', () async {
    final db = await database.database;
    final products = [
      for (final row in await db.query('products')) ProductMapper.fromMap(row),
    ];
    final sellable = products.where((p) => p.isSellable).map((p) => p.id);
    expect(sellable, contains('biryani'));
    expect(sellable, isNot(contains('rice')));
    expect(sellable, isNot(contains('oil')));
    expect(
      products.firstWhere((p) => p.id == 'rice').kind,
      ProductKind.ingredient,
    );
  });

  test('saving a recipe sets the dish cost from per-kg prices', () async {
    final cost = await recipes.saveRecipe('biryani', [
      ('rice', 250),
      ('oil', 20),
      ('biryani', 1), // a dish cannot use itself
    ]);
    // 250 g at 80.00/kg = 20.00; 20 ml at 200.00/l = 4.00.
    expect(cost, 2400);
    expect(await _cost(database, 'biryani'), 2400);
    final lines = await recipes.recipe('biryani');
    expect(lines.map((l) => l.ingredientId), ['rice', 'oil']);
    expect(await recipes.productsWithRecipes(), {'biryani'});
  });

  test('selling takes ingredients out; a void puts them back', () async {
    await recipes.saveRecipe('biryani', [('rice', 250), ('oil', 20)]);
    final saleId = await sellBiryani(2);
    expect(await _stock(database, 'rice'), 4500);
    expect(await _stock(database, 'oil'), 1960);

    final db = await database.database;
    final used = await db.query(
      'stock_movements',
      where: "movement_type = 'consumption'",
    );
    expect(used, hasLength(2));
    expect(used.every((m) => m['reference_id'] == saleId), isTrue);

    await SalesLocalService(database: database).voidSale(saleId);
    expect(await _stock(database, 'rice'), 5000);
    expect(await _stock(database, 'oil'), 2000);
    final back = await db.query(
      'stock_movements',
      where: "movement_type = 'consumption_void'",
    );
    expect(back.map((m) => m['quantity']), unorderedEquals([500, 40]));
  });

  test('receiving at a new cost re-prices the dishes', () async {
    await recipes.saveRecipe('biryani', [('rice', 250), ('oil', 20)]);
    final inventory = InventoryLocalService(database: database);
    await inventory.increaseStock(
      productId: 'rice',
      quantity: 1000,
      unitCostCents: 10000,
      recordExpense: true,
    );
    // (5000 g × 80 + 1000 g × 100) / 6000 g = 83.33 a kg.
    expect(await _cost(database, 'rice'), 8333);
    expect(await _cost(database, 'biryani'), 2083 + 400);
    final db = await database.database;
    final expense = (await db.query('expenses')).single;
    expect(expense['amount_cents'], 10000);
    expect(expense['note'], 'Basmati rice x 1 kg');
  });

  test('food cost: recipes, wastage and stock counts', () async {
    await recipes.saveRecipe('biryani', [('rice', 250), ('oil', 20)]);
    await sellBiryani(2);
    final inventory = InventoryLocalService(database: database);
    await inventory.decreaseStock(
      productId: 'rice',
      quantity: 100,
      wastage: true,
      note: 'burnt',
    );
    // 4400 g expected; 4300 g on the shelf.
    expect(await inventory.countStock(productId: 'rice', counted: 4300), -100);
    expect(await _stock(database, 'rice'), 4300);

    final now = DateTime.now();
    final report = await FoodCostService(database: database).report(
      from: now.subtract(const Duration(days: 1)),
      to: now.add(const Duration(days: 1)),
    );
    expect(report.foodSalesCents, 40000);
    // 500 g rice = 40.00, 40 ml oil = 8.00.
    expect(report.theoreticalCents, 4800);
    expect(report.wastageCents, 800);
    expect(report.countedLossCents, 800);
    expect(report.actualCents, 6400);
    expect(report.percentOf(report.actualCents), closeTo(16, 0.001));
    final dish = report.dishes.single;
    expect(dish.sold, 2);
    expect(dish.foodCostPercent, closeTo(12, 0.001));
    expect(report.ingredients.first.id, 'rice');
    expect(report.reorder, isEmpty);
  });

  test('ingredients about to run out are suggested for buying', () async {
    await recipes.saveRecipe('biryani', [('oil', 500)]);
    await sellBiryani(3);
    // 1500 ml used, 500 ml left; waste most of the rest.
    await InventoryLocalService(database: database)
        .decreaseStock(productId: 'oil', quantity: 400, wastage: true);
    final now = DateTime.now();
    final report = await FoodCostService(database: database).report(
      from: now.subtract(const Duration(days: 1)),
      to: now.add(const Duration(days: 1)),
    );
    final oil = report.reorder.single;
    expect(oil.id, 'oil');
    expect(oil.stock, 100);
    // 1900 ml in 14 days, cover 7 days: 950 ml less the 100 ml left.
    expect(oil.suggestedQuantity, inInclusiveRange(850, 851));
  });

  test('recipes sync down, and deleting a line reaches the phones', () async {
    await recipes.saveRecipe('biryani', [('rice', 250), ('oil', 20)]);
    final pcDb = await database.database;
    final pull = await SyncCatalog.changesSince(pcDb, 0);
    expect(pull.tables['recipe_lines'], hasLength(2));

    final phone = createTestDatabase();
    addTearDown(phone.close);
    await _kitchen(phone);
    final phoneDb = await phone.database;
    await phoneDb.transaction((txn) => SyncCatalog.apply(txn, pull));
    expect((await RecipeService(database: phone).recipe('biryani')).length, 2);

    await recipes.saveRecipe('biryani', [('rice', 300)]);
    final next = await SyncCatalog.changesSince(pcDb, pull.rev);
    await phoneDb.transaction((txn) => SyncCatalog.apply(txn, next));
    final lines = await RecipeService(database: phone).recipe('biryani');
    expect(lines.single.ingredientId, 'rice');
    expect(lines.single.quantity, 300);
  });
}
