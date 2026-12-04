import '../../channels/domain/sales_channel.dart';
import 'payment.dart';
import 'sale_item.dart';
import 'sale_payment.dart';

/// Kind of GST document a sale was issued as.
enum GstDocumentType {
  taxInvoice('tax_invoice', 'TAX INVOICE'),
  billOfSupply('bill_of_supply', 'BILL OF SUPPLY');

  const GstDocumentType(this.dbValue, this.title);

  final String dbValue;
  final String title;

  static GstDocumentType? parse(String? value) {
    for (final type in values) {
      if (type.dbValue == value) return type;
    }
    return null;
  }
}

/// GST details of a sale; null on sales made without GST billing.
class SaleGst {
  const SaleGst({
    required this.documentType,
    required this.financialYear,
    this.shopGstin,
    this.buyerGstin,
    this.buyerName,
    this.placeOfSupply,
    this.interState = false,
    this.roundOffCents = 0,
  });

  final GstDocumentType documentType;

  /// `2026-27`.
  final String financialYear;
  final String? shopGstin;
  final String? buyerGstin;

  /// Buyer's registered name, for B2B invoices.
  final String? buyerName;

  /// Two-digit state code.
  final String? placeOfSupply;
  final bool interState;
  final int roundOffCents;

  bool get isB2b => (buyerGstin ?? '').isNotEmpty;
}

class Sale {
  const Sale({
    required this.id,
    required this.invoiceNumber,
    required this.items,
    required this.subtotalCents,
    required this.discountCents,
    required this.taxCents,
    required this.totalCents,
    required this.paymentMethod,
    required this.createdAt,
    required this.syncStatus,
    this.customerId,
    this.customerName,
    this.userId,
    this.gst,
    this.payments = const [],
    this.channel,
  });

  final String id;
  final String invoiceNumber;
  final List<SaleItem> items;

  /// Before tax. On GST sales: the total taxable value.
  final int subtotalCents;
  final int discountCents;
  final int taxCents;

  /// What the customer pays (includes any GST round-off).
  final int totalCents;
  final PaymentMethod paymentMethod;
  final DateTime createdAt;
  final String syncStatus;
  final String? customerId;

  /// Printed on the receipt when set.
  final String? customerName;

  /// Signed-in user who made the sale.
  final String? userId;

  final SaleGst? gst;

  /// Tenders; empty on sales made before split payments existed (then
  /// [paymentMethod] paid the whole bill).
  final List<SalePayment> payments;

  bool get isSplit => payments.length > 1;

  /// Online orders: the app and its order number.
  final BillChannel? channel;
}
