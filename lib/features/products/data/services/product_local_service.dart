import 'package:sqflite/sqflite.dart';

import '../../../../core/sync/sync_change.dart';
import '../../../../core/sync/sync_outbox.dart';
import '../../../../core/database/app_database.dart';
import '../product_category_service.dart';
import '../models/product.dart';
import '../models/product_mapper.dart';
import '../../../../licensing/license_guard.dart';

class ProductLocalService {
  ProductLocalService({required this.database});

  final AppDatabase database;

  Future<List<Product>> getAllProducts() async {
    final db = await database.database;

    final rows = await db.query(
      'products',
      where: 'is_active = ?',
      whereArgs: [1],
      orderBy: 'name COLLATE NOCASE ASC',
    );

    return rows.map(ProductMapper.fromMap).toList();
  }

  Future<List<Product>> searchProducts(String query, {String? category}) async {
    final db = await database.database;

    final searchText = query.trim();
    final conditions = <String>['is_active = ?'];
    final arguments = <Object?>[1];

    if (searchText.isNotEmpty) {
      conditions.add('''
      (
        short_code LIKE ?
        OR barcode LIKE ?
        OR name LIKE ?
      )
      ''');

      arguments.add('%$searchText%');
      arguments.add('%$searchText%');
      arguments.add('%$searchText%');
    }

    if (category != null && category.isNotEmpty) {
      conditions.add('category = ?');
      arguments.add(category);
    }

    final rows = await db.query(
      'products',
      where: conditions.join(' AND '),
      whereArgs: arguments,
      orderBy: 'name COLLATE NOCASE ASC',
    );

    return rows.map(ProductMapper.fromMap).toList();
  }

  Future<List<String>> getActiveCategories() async {
    final db = await database.database;

    // Managed display order first; categories not (yet) managed sort last.
    final rows = await db.rawQuery('''
    SELECT DISTINCT p.category
    FROM products p
    LEFT JOIN product_categories c ON c.name = p.category COLLATE NOCASE
    WHERE p.is_active = 1
    ORDER BY COALESCE(c.sort_order, 1000000) ASC, p.category COLLATE NOCASE ASC
    ''');

    return rows
        .map((row) => row['category'] as String)
        .where((category) => category.trim().isNotEmpty)
        .toList();
  }

  Future<Map<String, int>> getActiveCategoryCounts() async {
    final db = await database.database;

    final rows = await db.rawQuery('''
    SELECT category, COUNT(*) AS product_count
    FROM products
    WHERE is_active = 1
    GROUP BY category
    ORDER BY category COLLATE NOCASE ASC
    ''');

    return {
      for (final row in rows)
        row['category'] as String: row['product_count'] as int,
    };
  }

  Future<Product?> getProductById(String id) async {
    final db = await database.database;

    final rows = await db.query(
      'products',
      where: 'id = ? AND is_active = ?',
      whereArgs: [id, 1],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    return ProductMapper.fromMap(rows.first);
  }

  Future<Product?> getProductByBarcode(String barcode) async {
    final normalizedBarcode = barcode.trim();

    if (normalizedBarcode.isEmpty) {
      return null;
    }

    final db = await database.database;

    final rows = await db.query(
      'products',
      where: 'barcode = ? AND is_active = ?',
      whereArgs: [normalizedBarcode, 1],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    return ProductMapper.fromMap(rows.first);
  }

  Future<void> insertProduct(Product product) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;
    final barcode = product.barcode.trim();

    if (barcode.isNotEmpty) {
      final existingProduct = await db.query(
        'products',
        columns: ['id'],
        where: 'barcode = ?',
        whereArgs: [barcode],
        limit: 1,
      );

      if (existingProduct.isNotEmpty) {
        throw Exception('A product with barcode $barcode already exists.');
      }
    }

    await db.transaction((txn) async {
      final category = await ProductCategoryService.ensure(
        txn,
        product.category,
      );
      await txn.insert('products', {
        ...ProductMapper.toMap(product),
        'category': category,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      await _recordProduct(txn, product.id);
    });
  }

  Future<void> updateProduct(Product product) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;
    final barcode = product.barcode.trim();

    if (barcode.isNotEmpty) {
      final duplicateBarcode = await db.query(
        'products',
        columns: ['id'],
        where: 'barcode = ? AND id != ?',
        whereArgs: [barcode, product.id],
        limit: 1,
      );

      if (duplicateBarcode.isNotEmpty) {
        throw Exception('A different product already uses barcode $barcode.');
      }
    }

    final updatedRows = await db.transaction((txn) async {
      final category = await ProductCategoryService.ensure(
        txn,
        product.category,
      );
      final count = await txn.update(
        'products',
        {...ProductMapper.toMap(product), 'category': category},
        where: 'id = ?',
        whereArgs: [product.id],
      );
      if (count > 0) await _recordProduct(txn, product.id);
      return count;
    });

    if (updatedRows == 0) {
      throw Exception('Product ${product.id} was not found.');
    }
  }

  Future<void> deactivateProduct(String productId) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;

    final updatedRows = await db.transaction((txn) async {
      final count = await txn.update(
        'products',
        {'is_active': 0},
        where: 'id = ?',
        whereArgs: [productId],
      );
      if (count > 0) await _recordActive(txn, productId, false);
      return count;
    });

    if (updatedRows == 0) {
      throw Exception('Product $productId was not found.');
    }
  }

  Future<void> activateProduct(String productId) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;

    final updatedRows = await db.transaction((txn) async {
      final count = await txn.update(
        'products',
        {'is_active': 1},
        where: 'id = ? AND is_active = ?',
        whereArgs: [productId, 0],
      );
      if (count > 0) await _recordActive(txn, productId, true);
      return count;
    });

    if (updatedRows == 0) {
      throw Exception('Inactive product $productId was not found.');
    }
  }

  Future<List<Product>> getInactiveProducts({String search = ''}) async {
    final db = await database.database;
    final trimmedSearch = search.trim();

    final rows = await db.query(
      'products',
      where: trimmedSearch.isEmpty
          ? 'is_active = ?'
          : '''
          is_active = ?
          AND (
            short_code LIKE ?
            OR name LIKE ?
            OR barcode LIKE ?
          )
        ''',
      whereArgs: trimmedSearch.isEmpty
          ? [0]
          : [0, '%$trimmedSearch%', '%$trimmedSearch%', '%$trimmedSearch%'],
      orderBy: 'name COLLATE NOCASE ASC',
    );

    return rows.map(ProductMapper.fromMap).toList();
  }

  Future<Product?> findByBarcode(String barcode) async {
    final db = await database.database;

    final result = await db.query(
      'products',
      where: 'barcode = ? AND is_active = 1',
      whereArgs: [barcode],
      limit: 1,
    );

    if (result.isEmpty) {
      return null;
    }

    return ProductMapper.fromMap(result.first);
  }

  /// Paired phone: send the product to the PC (stock is not overwritten
  /// there; it only moves with sales and stock adjustments).
  Future<void> _recordProduct(DatabaseExecutor txn, String id) async {
    if (!SyncOutbox.enabled) return;
    await SyncOutbox.record(
      txn,
      kind: 'product',
      rows: [
        await SyncOutbox.rowOf(txn, 'products', id, mode: SyncRowMode.upsert),
      ],
    );
  }

  Future<void> _recordActive(
    DatabaseExecutor txn,
    String id,
    bool active,
  ) async {
    if (!SyncOutbox.enabled) return;
    await SyncOutbox.record(
      txn,
      kind: 'product',
      sets: [
        SyncSet('products', id, {'is_active': active ? 1 : 0}),
      ],
    );
  }
}
