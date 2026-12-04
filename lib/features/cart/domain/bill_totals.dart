import '../../../core/tax/gst.dart';
import 'cart_item.dart';

/// Totals of the cart as they will be billed.
class BillTotals {
  const BillTotals({
    required this.subtotalCents,
    required this.taxCents,
    required this.totalCents,
    this.roundOffCents = 0,
    this.gst,
  });

  /// Before tax (GST: total taxable value).
  final int subtotalCents;
  final int taxCents;
  final int roundOffCents;
  final int totalCents;

  /// Per-line GST, in cart order; null when GST billing is off.
  final GstBill? gst;

  static const empty = BillTotals(subtotalCents: 0, taxCents: 0, totalCents: 0);

  /// [legacyRatePercent] is the single shop-wide rate used when GST billing
  /// is off: tax is added on top of the subtotal. [taxPaidByOperator]: an
  /// online order whose app charges and pays the GST (no tax on the bill).
  static BillTotals of(
    List<CartItem> cart, {
    required GstSettings gst,
    required int legacyRatePercent,
    String? buyerGstin,
    bool taxPaidByOperator = false,
  }) {
    if (!gst.enabled) {
      final subtotal = cart.fold<int>(0, (sum, item) => sum + item.totalCents);
      // An ordering app that collects the tax itself: none on this bill.
      final tax = taxPaidByOperator ? 0 : subtotal * legacyRatePercent ~/ 100;
      return BillTotals(
        subtotalCents: subtotal,
        taxCents: tax,
        totalCents: subtotal + tax,
      );
    }
    final bill = GstCalculator.calculate(
      [
        for (final item in cart)
          GstLineInput(
            unitPriceCents: item.product.priceCents,
            quantity: item.quantity,
            rateBp: item.product.gstRateBp,
            cessBp: item.product.cessRateBp,
            priceIncludesTax: item.product.priceIncludesTax,
          ),
      ],
      interState: GstCalculator.isInterState(
        shopStateCode: gst.effectiveStateCode,
        buyerGstin: buyerGstin,
      ),
      composition: gst.isComposition,
      roundOff: gst.roundOff,
      taxPaidByOperator: taxPaidByOperator,
    );
    return BillTotals(
      subtotalCents: bill.taxableCents,
      taxCents: bill.taxCents,
      roundOffCents: bill.roundOffCents,
      totalCents: bill.totalCents,
      gst: bill,
    );
  }
}
