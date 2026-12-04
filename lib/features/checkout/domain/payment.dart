enum PaymentMethod {
  cash('Cash'),
  card('Card'),
  upi('UPI'),
  digital('Digital / bank');

  const PaymentMethod(this.label);

  final String label;

  /// Value stored in `sales.payment_method` when a bill was paid with more
  /// than one tender.
  static const splitValue = 'split';

  static PaymentMethod? tryParse(String? value) {
    for (final method in values) {
      if (method.name == value) return method;
    }
    return null;
  }

  /// Label for a stored method name, including `split`.
  static String labelOf(String? value) => value == splitValue
      ? 'Split'
      : tryParse(value)?.label ?? (value ?? '');
}
