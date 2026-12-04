import 'dart:convert';

import 'payment.dart';

class PaymentOption {
  const PaymentOption({
    required this.id,
    required this.name,
    required this.method,
    this.upiId = '',
  });

  final String id;
  final String name;

  /// Underlying method persisted with the sale.
  final PaymentMethod method;

  /// UPI ID (VPA) the customer pays to, e.g. `shop@okhdfcbank`. When set on
  /// a UPI option, checkout shows a QR code with the amount filled in.
  final String upiId;

  bool get hasUpiQr => method == PaymentMethod.upi && upiId.trim().isNotEmpty;

  static final _upiPattern = RegExp(r'^[A-Za-z0-9.\-_]{2,256}@[A-Za-z]{2,64}$');

  static bool isValidUpiId(String value) => _upiPattern.hasMatch(value.trim());

  PaymentOption copyWith({String? name, PaymentMethod? method, String? upiId}) {
    return PaymentOption(
      id: id,
      name: name ?? this.name,
      method: method ?? this.method,
      upiId: upiId ?? this.upiId,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'method': method.name,
    if (upiId.isNotEmpty) 'upiId': upiId,
  };

  factory PaymentOption.fromJson(Map<String, Object?> json) {
    return PaymentOption(
      id: json['id'] as String,
      name: json['name'] as String,
      method: PaymentMethod.values.firstWhere(
        (value) => value.name == json['method'],
        orElse: () => PaymentMethod.digital,
      ),
      upiId: json['upiId'] as String? ?? '',
    );
  }

  static String encodeList(List<PaymentOption> options) {
    return jsonEncode(options.map((option) => option.toJson()).toList());
  }

  static List<PaymentOption> decodeList(String source) {
    final decoded = jsonDecode(source) as List<dynamic>;
    return decoded
        .map(
          (item) =>
              PaymentOption.fromJson(Map<String, Object?>.from(item as Map)),
        )
        .toList();
  }
}

/// `upi://pay` link encoded in the checkout QR code. Any UPI app (GPay,
/// PhonePe, Paytm, BHIM…) opens it with the payee and amount filled in.
String upiPaymentUri({
  required String upiId,
  required String payeeName,
  required int amountCents,
  String? note,
}) {
  final params = {
    'pa': upiId.trim(),
    'pn': payeeName.trim(),
    'am': (amountCents / 100).toStringAsFixed(2),
    'cu': 'INR',
    if (note != null && note.trim().isNotEmpty) 'tn': note.trim(),
  };
  return 'upi://pay?${params.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&')}';
}

const defaultPaymentOptions = [
  PaymentOption(id: 'cash', name: 'Pay by Cash', method: PaymentMethod.cash),
  PaymentOption(id: 'card', name: 'Pay by Card', method: PaymentMethod.card),
  PaymentOption(id: 'upi', name: 'Pay by UPI', method: PaymentMethod.upi),
];
