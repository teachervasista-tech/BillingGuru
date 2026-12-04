import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/sales/data/models/sale_summary.dart';
import 'package:billing_guru/features/sales/presentation/screens/sales_history_screen.dart';
import 'package:billing_guru/features/sales/presentation/view_models/sales_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

SaleSummary _sale(
  String invoice,
  int totalCents,
  String payment, {
  int refundedCents = 0,
}) => SaleSummary(
  id: invoice,
  invoiceNumber: invoice,
  subtotalCents: totalCents,
  discountCents: 0,
  taxCents: 0,
  totalCents: totalCents,
  paymentMethod: payment,
  createdAt: DateTime(2026, 12, 3, 10, 30),
  syncStatus: 'synced',
  refundedCents: refundedCents,
);

void main() {
  final state = SalesState(
    sales: [
      _sale('INV-1', 1000, 'cash'),
      _sale('INV-2', 2500, 'card'),
      _sale('INV-3', 400, 'cash', refundedCents: 100),
      _sale('INV-4', 700, 'digital'),
    ],
  );

  test('totals by payment type add up to the gross total before returns', () {
    expect(state.totalsByPayment, {
      PaymentMethod.cash: 1400,
      PaymentMethod.card: 2500,
      PaymentMethod.upi: 0,
      PaymentMethod.digital: 700,
      PaymentMethod.online: 0,
    });
    expect(state.grossTotalCents, 4600);
    expect(state.refundedCents, 100);
    expect(state.netTotalCents, 4500);
  });

  test('CSV has one row per sale, then the totals', () {
    final rows = salesCsvRows(state);
    expect(rows.first.first, 'Invoice');
    expect(rows[1], [
      'INV-1',
      '2026-12-03 10:30',
      'Completed',
      'Cash',
      '',
      '',
      '10.00',
      '0.00',
      '0.00',
      '10.00',
      '0.00',
      '10.00',
    ]);
    expect(rows[3].last, '3.00', reason: 'net after the refund');
    expect(
      rows.firstWhere((r) => r.isNotEmpty && r.first == 'Cash total').last,
      '14.00',
    );
    String totalOf(String label) =>
        rows.firstWhere((r) => r.isNotEmpty && r.first == label).last as String;
    expect(totalOf('Gross total'), '46.00');
    expect(totalOf('Returns'), '1.00');
    expect(rows.last, ['Net total', ...List.filled(10, ''), '45.00']);
  });
}
