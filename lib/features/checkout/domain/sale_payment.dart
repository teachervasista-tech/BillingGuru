import 'payment.dart';

/// One tender of a sale: e.g. ₹300 by UPI and ₹200 in cash.
class SalePayment {
  const SalePayment({
    required this.id,
    required this.saleId,
    required this.method,
    required this.amountCents,
    this.optionName,
    this.reference,
    this.tenderedCents,
    this.changeCents = 0,
  });

  final String id;
  final String saleId;
  final PaymentMethod method;

  /// Part of the bill paid this way (cash: after change).
  final int amountCents;

  /// Payment option chosen at checkout, e.g. "PhonePe".
  final String? optionName;

  /// UPI transaction (UTR) or card approval / last four digits.
  final String? reference;

  /// Cash handed over by the customer.
  final int? tenderedCents;
  final int changeCents;

  String get label => optionName?.trim().isNotEmpty == true
      ? optionName!.trim()
      : method.label;
}

/// A tender entered at checkout, before the sale exists.
class PaymentEntry {
  const PaymentEntry({
    required this.method,
    required this.amountCents,
    this.optionName,
    this.reference,
    this.tenderedCents,
  });

  final PaymentMethod method;
  final int amountCents;
  final String? optionName;
  final String? reference;
  final int? tenderedCents;

  int get changeCents {
    final tendered = tenderedCents;
    return tendered == null || tendered <= amountCents
        ? 0
        : tendered - amountCents;
  }
}
