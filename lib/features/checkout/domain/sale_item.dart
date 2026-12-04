class SaleItem {
  const SaleItem({
    required this.id,
    required this.saleId,
    required this.productId,
    required this.quantity,
    required this.unitPriceCents,
    required this.totalCents,
    this.productName,
    this.unitCostCents = 0,
    this.returnedQuantity = 0,
    this.hsnSac,
    this.gstRateBp,
    this.taxableCents,
    this.cgstCents = 0,
    this.sgstCents = 0,
    this.igstCents = 0,
    this.cessCents = 0,
  });

  final String id;
  final String saleId;
  final String productId;
  final int quantity;
  final int unitPriceCents;

  /// `unitPriceCents * quantity`: what the line shows on the bill. With
  /// tax-inclusive GST prices this already contains the tax.
  final int totalCents;
  final String? productName;

  /// Product cost at the time of sale (snapshot for COGS).
  final int unitCostCents;

  int get totalCostCents => unitCostCents * quantity;

  /// Units already returned by the customer.
  final int returnedQuantity;

  int get returnableQuantity => quantity - returnedQuantity;

  // GST split frozen at sale time; null on non-GST sales.
  final String? hsnSac;
  final int? gstRateBp;
  final int? taxableCents;
  final int cgstCents;
  final int sgstCents;
  final int igstCents;
  final int cessCents;

  bool get hasGst => taxableCents != null;

  int get gstTaxCents => cgstCents + sgstCents + igstCents + cessCents;
}
