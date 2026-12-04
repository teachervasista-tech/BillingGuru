import '../../../recipes/domain/stock_unit.dart';

class InventoryItem {
  const InventoryItem({
    required this.productId,
    required this.name,
    required this.barcode,
    required this.stockQuantity,
    required this.priceCents,
    required this.isActive,
    this.category = 'Other',
    this.costPriceCents = 0,
    this.kind = ProductKind.item,
    this.unit = StockUnit.pieces,
    this.trackStock = true,
  });

  final String category;
  final String productId;
  final String name;
  final String barcode;

  /// In [unit] (pieces, grams or millilitres).
  final int stockQuantity;
  final int priceCents;
  final bool isActive;

  /// Per piece, per kg or per litre ([unit]).
  final int costPriceCents;
  final ProductKind kind;
  final StockUnit unit;
  final bool trackStock;

  /// `12`, `2.5 kg`, `750 ml`.
  String get stockLabel =>
      unit == StockUnit.pieces ? '$stockQuantity' : unit.format(stockQuantity);

  /// Cost of the stock on hand.
  int get stockCostCents => unit.costOf(stockQuantity, costPriceCents);

  bool isLowStock({int threshold = 10}) {
    // Made-to-order dishes have no stock of their own; grams and
    // millilitres are not compared with a count of pieces.
    if (!trackStock || unit != StockUnit.pieces) return false;
    return stockQuantity <= threshold;
  }
}
