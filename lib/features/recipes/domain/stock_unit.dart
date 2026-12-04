/// How a product's stock is counted. Stock is always a whole number of the
/// base unit (pieces, grams or millilitres); the cost price is per piece,
/// per kilogram or per litre, as suppliers quote it.
enum StockUnit {
  pieces('pcs', 'pcs', 'piece', 1),
  grams('g', 'g', 'kg', 1000),
  millilitres('ml', 'ml', 'litre', 1000);

  const StockUnit(this.dbValue, this.symbol, this.priceUnit, this.perPriceUnit);

  final String dbValue;

  /// Base unit symbol (recipes are written in it).
  final String symbol;

  /// What the cost price is quoted per.
  final String priceUnit;

  /// Base units in one [priceUnit] (1000 g in a kg).
  final int perPriceUnit;

  static StockUnit parse(String? value) =>
      values.firstWhere((u) => u.dbValue == value, orElse: () => pieces);

  /// `2.5 kg`, `750 g`, `12 pcs`, `1.25 l`.
  String format(num quantity) {
    if (this == pieces) return '${_trim(quantity)} pcs';
    final big = this == grams ? 'kg' : 'l';
    if (quantity.abs() >= 1000) return '${_trim(quantity / 1000)} $big';
    return '${_trim(quantity)} $symbol';
  }

  /// Cost of [quantity] base units at [costCents] per [priceUnit].
  int costOf(num quantity, int costCents) =>
      (quantity * costCents / perPriceUnit).round();

  /// Parses a quantity typed in [priceUnit]s (`2.5` kg → 2500 g).
  int? parseInPriceUnits(String text) {
    final value = double.tryParse(text.trim().replaceAll(',', '.'));
    if (value == null) return null;
    return (value * perPriceUnit).round();
  }

  static String _trim(num value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value
        .toStringAsFixed(value.abs() < 10 ? 2 : 1)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}

/// What a product is in a restaurant.
enum ProductKind {
  /// Sold at the PoS (the default; every product before 4.0.0).
  item('item', 'Sold item'),

  /// Only used in recipes: hidden from the PoS.
  ingredient('ingredient', 'Ingredient');

  const ProductKind(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static ProductKind parse(String? value) =>
      values.firstWhere((k) => k.dbValue == value, orElse: () => item);
}
