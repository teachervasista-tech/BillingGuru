import '../../../recipes/domain/stock_unit.dart';

export '../../../recipes/domain/stock_unit.dart' show ProductKind, StockUnit;

class Product {
  const Product({
    required this.id,
    required this.shortCode,
    required this.barcode,
    required this.name,
    required this.category,
    required this.priceCents,
    required this.taxRate,
    required this.stockQuantity,
    this.imagePath,
    this.isActive = true,
    this.costPriceCents = 0,
    this.hsnSac = '',
    int? gstRateBp,
    this.cessRateBp = 0,
    this.priceIncludesTax = true,
    this.trackStock = true,
    this.kind = ProductKind.item,
    this.unit = StockUnit.pieces,
  }) : gstRateBp = gstRateBp ?? taxRate * 100;

  final String id;
  final String shortCode;
  final String barcode;
  final String name;
  final String category;
  final int priceCents;
  final int taxRate;
  final int stockQuantity;
  final String? imagePath;
  final bool isActive;

  /// Purchase cost per unit (0 = unknown). Used for COGS and margins.
  final int costPriceCents;

  int get marginCents => priceCents - costPriceCents;

  /// HSN (goods) or SAC (services) code printed on GST invoices.
  final String hsnSac;

  /// GST rate in basis points (1800 = 18%). Used when GST billing is on.
  final int gstRateBp;

  /// Compensation cess in basis points.
  final int cessRateBp;

  /// Whether [priceCents] already includes GST (GST billing only).
  final bool priceIncludesTax;

  /// False for dishes made to order: they sell whatever the count says.
  final bool trackStock;

  /// Ingredients are only used in recipes and are not sold at the PoS.
  final ProductKind kind;

  /// What the stock is counted in (grams or millilitres for ingredients).
  final StockUnit unit;

  bool get isSellable => kind != ProductKind.ingredient;

  /// How many more can be put in a cart that already holds [inCart].
  bool canSellMore(int inCart) => !trackStock || inCart < stockQuantity;

  Product copyWith({
    String? id,
    String? shortCode,
    String? barcode,
    String? name,
    String? category,
    int? priceCents,
    int? taxRate,
    int? stockQuantity,
    String? imagePath,
    bool? isActive,
    int? costPriceCents,
    String? hsnSac,
    int? gstRateBp,
    int? cessRateBp,
    bool? priceIncludesTax,
    bool? trackStock,
    ProductKind? kind,
    StockUnit? unit,
  }) {
    return Product(
      id: id ?? this.id,
      shortCode: shortCode ?? this.shortCode,
      barcode: barcode ?? this.barcode,
      name: name ?? this.name,
      category: category ?? this.category,
      priceCents: priceCents ?? this.priceCents,
      taxRate: taxRate ?? this.taxRate,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      imagePath: imagePath ?? this.imagePath,
      isActive: isActive ?? this.isActive,
      costPriceCents: costPriceCents ?? this.costPriceCents,
      hsnSac: hsnSac ?? this.hsnSac,
      gstRateBp: gstRateBp ?? this.gstRateBp,
      cessRateBp: cessRateBp ?? this.cessRateBp,
      priceIncludesTax: priceIncludesTax ?? this.priceIncludesTax,
      trackStock: trackStock ?? this.trackStock,
      kind: kind ?? this.kind,
      unit: unit ?? this.unit,
    );
  }
}
