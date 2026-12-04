import 'product.dart';

class ProductMapper {
  static Product fromMap(Map<String, Object?> map) {
    return Product(
      id: map['id'] as String,
      shortCode: map['short_code'] as String,
      barcode: map['barcode'] as String? ?? '',
      name: map['name'] as String,
      category: (map['category'] as String?) ?? 'Other',
      priceCents: map['price_cents'] as int,
      taxRate: map['tax_rate'] as int,
      stockQuantity: map['stock_quantity'] as int,
      imagePath: map['image_path'] as String?,
      isActive: (map['is_active'] as int? ?? 1) == 1,
      costPriceCents: map['cost_price_cents'] as int? ?? 0,
      hsnSac: map['hsn_sac'] as String? ?? '',
      gstRateBp: map['gst_rate_bp'] as int?,
      cessRateBp: map['cess_rate_bp'] as int? ?? 0,
      priceIncludesTax: (map['price_includes_tax'] as int? ?? 1) == 1,
      trackStock: (map['track_stock'] as int? ?? 1) == 1,
      kind: ProductKind.parse(map['kind'] as String?),
      unit: StockUnit.parse(map['unit'] as String?),
    );
  }

  static Map<String, Object?> toMap(Product product) {
    return {
      'id': product.id,
      'short_code': product.shortCode,
      'barcode': product.barcode.trim().isEmpty ? null : product.barcode.trim(),
      'name': product.name,
      'category': product.category,
      'image_path': product.imagePath,
      'price_cents': product.priceCents,
      'tax_rate': product.taxRate,
      'stock_quantity': product.stockQuantity,
      'is_active': product.isActive ? 1 : 0,
      'cost_price_cents': product.costPriceCents,
      'hsn_sac': product.hsnSac.trim().isEmpty ? null : product.hsnSac.trim(),
      'gst_rate_bp': product.gstRateBp,
      'cess_rate_bp': product.cessRateBp,
      'price_includes_tax': product.priceIncludesTax ? 1 : 0,
      'track_stock': product.trackStock ? 1 : 0,
      'kind': product.kind.dbValue,
      'unit': product.unit.dbValue,
    };
  }
}
