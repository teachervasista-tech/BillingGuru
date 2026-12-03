import 'package:billing_guru/features/inventory/data/models/inventory_item.dart';
import 'package:billing_guru/features/inventory/presentation/screens/inventory_screen.dart';
import 'package:billing_guru/features/products/data/models/product.dart';
import 'package:billing_guru/features/products/presentation/screens/products_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('products CSV: one row per product, then the count', () {
    final rows = productsCsvRows(const [
      Product(
        id: 'tea',
        shortCode: 'TEA',
        barcode: '8901',
        name: 'Masala Tea',
        category: 'Drinks',
        priceCents: 250,
        taxRate: 5,
        stockQuantity: 12,
        costPriceCents: 150,
      ),
    ]);
    expect(rows.first.first, 'Code');
    expect(rows[1], [
      'TEA',
      '8901',
      'Masala Tea',
      'Drinks',
      '2.50',
      '1.50',
      5,
      12,
      'Yes',
    ]);
    expect(rows.last, ['Products', 1]);
  });

  test('inventory CSV: stock value per item and totals', () {
    final rows = inventoryCsvRows(const [
      InventoryItem(
        productId: 'a',
        name: 'Rice',
        barcode: '',
        stockQuantity: 4,
        priceCents: 1000,
        costPriceCents: 800,
        isActive: true,
      ),
      InventoryItem(
        productId: 'b',
        name: 'Oil',
        barcode: '',
        stockQuantity: 20,
        priceCents: 500,
        isActive: true,
      ),
    ], lowStockThreshold: 5);
    expect(rows[1][4], 'Low stock');
    expect(rows[2][4], 'In stock');
    expect(rows[1].sublist(7), ['32.00', '40.00']);
    expect(rows.last, [
      'Total (2 items)',
      '',
      '',
      24,
      '',
      '',
      '',
      '32.00',
      '140.00',
    ]);
  });
}
