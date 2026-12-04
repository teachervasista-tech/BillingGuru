enum PaymentMethod {
  cash('Cash'),
  card('Card'),
  upi('UPI'),
  digital('Digital / bank'),

  /// Paid through Zomato, Swiggy or another ordering app, which pays the
  /// shop later (see Payments → Online payouts).
  online('Online app');

  const PaymentMethod(this.label);

  final String label;

  /// Methods a cashier can take or a shop can pay with.
  static List<PaymentMethod> get tillMethods => [
    for (final m in values)
      if (m != online) m,
  ];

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
  static String labelOf(String? value) =>
      value == splitValue ? 'Split' : tryParse(value)?.label ?? (value ?? '');
}
