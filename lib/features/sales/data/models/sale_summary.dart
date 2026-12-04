import '../../../channels/domain/sales_channel.dart';
import '../../../checkout/domain/payment.dart';
import '../../../checkout/domain/sale.dart';
import '../../../checkout/domain/sale_item.dart';
import '../../../checkout/domain/sale_payment.dart';

/// Lifecycle of a sale after checkout.
enum SaleStatus {
  completed('Completed'),
  partiallyRefunded('Partly returned'),
  refunded('Returned'),
  voided('Voided');

  const SaleStatus(this.label);

  final String label;

  String get dbValue => switch (this) {
    SaleStatus.completed => 'completed',
    SaleStatus.partiallyRefunded => 'partially_refunded',
    SaleStatus.refunded => 'refunded',
    SaleStatus.voided => 'voided',
  };

  static SaleStatus parse(String? value) => SaleStatus.values.firstWhere(
    (s) => s.dbValue == value,
    orElse: () => SaleStatus.completed,
  );

  /// Items can still be returned / the sale voided.
  bool get isOpen =>
      this == SaleStatus.completed || this == SaleStatus.partiallyRefunded;
}

class SaleSummary {
  const SaleSummary({
    required this.id,
    required this.invoiceNumber,
    required this.subtotalCents,
    required this.discountCents,
    required this.taxCents,
    required this.totalCents,
    required this.paymentMethod,
    required this.createdAt,
    required this.syncStatus,
    this.status = SaleStatus.completed,
    this.refundedCents = 0,
    this.customerId,
    this.customerName,
    this.sellerName,
    this.gst,
    this.splitTotals = const {},
    this.channel,
  });

  final String id;
  final String invoiceNumber;
  final int subtotalCents;
  final int discountCents;
  final int taxCents;
  final int totalCents;
  final String paymentMethod;
  final DateTime createdAt;
  final String syncStatus;
  final SaleStatus status;
  final int refundedCents;
  final String? customerId;
  final String? customerName;

  /// Display name of the user who made the sale.
  final String? sellerName;

  /// GST details when the sale was billed with GST.
  final SaleGst? gst;

  /// Amount per method when the bill was split; empty otherwise.
  final Map<PaymentMethod, int> splitTotals;

  /// Online orders: the app and its order number.
  final BillChannel? channel;

  /// Readable payment, e.g. `UPI` or `Split (Cash, UPI)`.
  String get paymentLabel => splitTotals.isEmpty
      ? PaymentMethod.labelOf(paymentMethod)
      : 'Split (${splitTotals.keys.map((m) => m.label).join(', ')})';

  /// Amount actually kept after refunds.
  int get netTotalCents => totalCents - refundedCents;

  Sale toSale(List<SaleItem> items, {List<SalePayment> payments = const []}) =>
      Sale(
        id: id,
        invoiceNumber: invoiceNumber,
        items: items,
        subtotalCents: subtotalCents,
        discountCents: discountCents,
        taxCents: taxCents,
        totalCents: totalCents,
        paymentMethod:
            PaymentMethod.tryParse(paymentMethod) ??
            (payments.isNotEmpty ? payments.first.method : PaymentMethod.cash),
        createdAt: createdAt,
        syncStatus: syncStatus,
        customerId: customerId,
        customerName: customerName,
        gst: gst,
        payments: payments,
        channel: channel,
      );
}
