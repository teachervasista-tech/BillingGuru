import 'package:billing_guru/core/currency/currency.dart';
import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/printing/receipt_printer_service.dart';
import 'package:billing_guru/core/printing/receipt_template.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/checkout/data/repositories/checkout_repository.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/payment_option.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/domain/sale_item.dart';
import 'package:billing_guru/features/checkout/domain/sale_payment.dart';
import 'package:billing_guru/features/checkout/presentation/view_models/checkout_view_model.dart';
import 'package:billing_guru/features/products/data/models/product_mapper.dart';
import 'package:billing_guru/features/reconciliation/data/day_close_service.dart';
import 'package:billing_guru/features/reconciliation/data/reconciliation_service.dart';
import 'package:billing_guru/features/reconciliation/data/statement_parser.dart';
import 'package:billing_guru/features/reports/data/services/report_local_service.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

void main() {
  late AppDatabase database;

  setUp(() async {
    database = createTestDatabase();
    final db = await database.database;
    await db.update('products', {'stock_quantity': 1000});
  });
  tearDown(() => database.close());

  var counter = 0;

  /// One line of the seeded TestCoffee for [total] (no tax), paid with
  /// [payments] (default: all [method]).
  Future<Sale> sale(
    int total, {
    PaymentMethod method = PaymentMethod.cash,
    List<(PaymentMethod, int, String?)>? payments,
    DateTime? at,
  }) async {
    counter++;
    final id = 's$counter';
    final parts = payments ?? [(method, total, null)];
    final s = Sale(
      id: id,
      invoiceNumber: 'INV-$counter',
      items: [
        SaleItem(
          id: 'i$counter',
          saleId: id,
          productId: 'Test-001',
          quantity: 1,
          unitPriceCents: total,
          totalCents: total,
        ),
      ],
      subtotalCents: total,
      discountCents: 0,
      taxCents: 0,
      totalCents: total,
      paymentMethod: parts.first.$1,
      createdAt: at ?? DateTime.now(),
      syncStatus: 'pending',
      payments: [
        for (final (i, (m, amount, ref)) in parts.indexed)
          SalePayment(
            id: 'p$counter-$i',
            saleId: id,
            method: m,
            amountCents: amount,
            reference: ref,
          ),
      ],
    );
    await CheckoutRepository(database: database).saveSale(s);
    return s;
  }

  group('split payments at checkout', () {
    test('a bill paid by UPI and cash is saved as split', () async {
      final container = await createTestContainer(
        database: database,
        user: testAdmin,
      );
      addTearDown(container.dispose);
      final db = await database.database;
      final coffee = ProductMapper.fromMap(
        (await db.query('products', where: "id = 'Test-001'")).single,
      );
      container.read(cartProvider.notifier)
        ..addProduct(coffee)
        ..addProduct(coffee);
      final checkout = container.read(checkoutViewModelProvider.notifier);
      final cart = container.read(cartProvider);

      // TestCoffee 2.99 x 2 = 5.98 + 19% default tax = 7.11.
      await expectLater(
        checkout.recordSale(
          cart,
          PaymentMethod.cash,
          payments: const [
            PaymentEntry(method: PaymentMethod.upi, amountCents: 100),
          ],
        ),
        throwsStateError,
      );

      final sale = await checkout.recordSale(
        cart,
        PaymentMethod.cash,
        payments: const [
          PaymentEntry(
            method: PaymentMethod.upi,
            amountCents: 500,
            optionName: 'PhonePe',
            reference: '  412345678901 ',
          ),
          PaymentEntry(
            method: PaymentMethod.cash,
            amountCents: 211,
            tenderedCents: 500,
          ),
        ],
      );
      expect(sale.totalCents, 711);
      expect(sale.isSplit, isTrue);

      final stored = (await db.query(
        'sales',
        where: 'id = ?',
        whereArgs: [sale.id],
      )).single;
      expect(stored['payment_method'], 'split');
      final rows = await db.query('sale_payments', orderBy: 'rowid');
      expect(rows.map((r) => r['method']), ['upi', 'cash']);
      expect(rows.first['reference'], '412345678901');
      expect(rows.last['change_cents'], 289);

      final service = SalesLocalService(database: database);
      final summary = await service.getSaleById(sale.id);
      expect(
        summary!.paymentLabel,
        allOf(startsWith('Split ('), contains('UPI'), contains('Cash')),
      );
      expect(summary.splitTotals[PaymentMethod.upi], 500);

      final receipt = ReceiptFormatter.format(
        summary.toSale(
          await service.getSaleItems(sale.id),
          payments: await service.getSalePayments(sale.id),
        ),
        AppCurrency.inr,
        template: ReceiptTemplate.classic,
        businessDetails: 'Shop',
      );
      expect(receipt, contains('UPI'));
      expect(receipt, contains('412345678901'));
      expect(receipt, contains('Cash received'));
      expect(receipt, contains('2.89'));
    });

    test('UPI link carries payee and amount', () {
      final uri = upiPaymentUri(
        upiId: 'shop@okhdfcbank',
        payeeName: 'Dosa Corner',
        amountCents: 25050,
      );
      expect(uri, startsWith('upi://pay?pa=shop%40okhdfcbank'));
      expect(uri, contains('pn=Dosa%20Corner'));
      expect(uri, contains('am=250.50'));
      expect(uri, contains('cu=INR'));
      expect(PaymentOption.isValidUpiId('shop@okhdfcbank'), isTrue);
      expect(PaymentOption.isValidUpiId('not a vpa'), isFalse);
    });
  });

  test('payment report counts each tender and refunds by method', () async {
    await sale(1000, method: PaymentMethod.upi);
    await sale(
      600,
      payments: [
        (PaymentMethod.card, 400, null),
        (PaymentMethod.cash, 200, null),
      ],
    );
    final returned = await sale(300, method: PaymentMethod.cash);
    final service = SalesLocalService(database: database);
    final items = await service.getSaleItems(returned.id);
    await service.returnItems(returned.id, {items.single.id: 1});

    final now = DateTime.now();
    final report = await ReportLocalService(database: database)
        .getPaymentMethods(
          from: now.subtract(const Duration(days: 1)),
          to: now.add(const Duration(days: 1)),
        );
    final byMethod = {for (final r in report) r.paymentMethod: r.totalCents};
    expect(byMethod['upi'], 1000);
    expect(byMethod['card'], 400);
    // 200 split cash + 300 sold - 300 refunded.
    expect(byMethod['cash'], 200);
  });

  group('day close', () {
    test('expected cash, refunds and variance; then a new session', () async {
      final service = DayCloseService(database: database);
      final start = await service.sessionStart();
      await sale(1000);
      await sale(500, method: PaymentMethod.upi);
      await sale(
        700,
        payments: [
          (PaymentMethod.upi, 300, null),
          (PaymentMethod.cash, 400, null),
        ],
      );
      final refunded = await sale(200);
      final sales = SalesLocalService(database: database);
      await sales.voidSale(refunded.id);

      final summary = await service.summary(
        from: start,
        to: DateTime.now().add(const Duration(seconds: 1)),
      );
      expect(summary.cash.receivedCents, 1600);
      expect(summary.cash.refundedCents, 200);
      expect(summary.byMethod['upi']!.receivedCents, 800);
      expect(summary.byMethod['upi']!.bills, 2);
      expect(summary.voided, 1);
      expect(summary.expectedCash(5000), 6400);

      final shift = await service.close(
        summary: summary,
        openingCashCents: 5000,
        countedCashCents: 6350,
        notes: 'Short by 50',
      );
      expect(shift.varianceCents, -50);

      final text = formatZReport(
        shift,
        businessName: 'Shop',
        amount: (c) => (c / 100).toStringAsFixed(2),
      );
      expect(text, contains('Z REPORT'));
      expect(text, contains('Short'));
      expect(text, contains('0.50'));

      expect(await service.sessionStart(), shift.closedAt);
      final history = await service.history();
      expect(history.single.byMethod['cash']!.netCents, 1400);
    });
  });

  group('statement parsing', () {
    test('finds the header below account details and reads credits', () {
      final rows = StatementParser.parseCsv(
        'Account,1234\n'
        'Statement period,Nov 2026\n'
        'Txn Date,Narration,Ref No.,Debit,Credit,Balance\n'
        '12/11/2026,UPI/412345678901/Ravi,412345678901,,"1,050.00",5000\n'
        '12/11/2026,ATM withdrawal,,500.00,,4500\n'
        '13-Nov-2026 14:05,POS settlement,BATCH7,,2300.50,6800\n'
        ',Closing balance,,,,6800\n',
      );
      final mapping = StatementMapping.guess(rows);
      expect(mapping.headerRow, 2);
      expect(mapping.credit, 4);
      expect(mapping.reference, 2);
      final parsed = StatementParser.parse(rows, mapping);
      expect(parsed.lines, hasLength(2));
      expect(parsed.lines.first.amountCents, 105000);
      expect(parsed.lines.first.at, DateTime(2026, 11, 12));
      expect(parsed.lines.first.hasTime, isFalse);
      expect(parsed.lines.last.at, DateTime(2026, 11, 13, 14, 5));
      expect(parsed.skipped, 2);
      expect(parsed.errors, isEmpty);
    });

    test('reads amounts and dates in common formats', () {
      expect(StatementParser.parseAmount('₹ 1,234.50 Cr'), 123450);
      expect(StatementParser.parseAmount('250.00 Dr'), -25000);
      expect(StatementParser.parseAmount('(99.10)'), -9910);
      expect(StatementParser.parseAmount(''), isNull);
      expect(
        StatementParser.parseDate('2026-11-12 09:30:00')!.at,
        DateTime(2026, 11, 12, 9, 30),
      );
      expect(
        StatementParser.parseDate('12/11/26 9:30 PM')!.at,
        DateTime(2026, 11, 12, 21, 30),
      );
      expect(
        StatementParser.parseDate('Nov 12, 2026')!.at,
        DateTime(2026, 11, 12),
      );
      expect(StatementParser.parseDate('46338')!.at, DateTime(2026, 11, 12));
      expect(StatementParser.parseDate('31/02/2026'), isNull);
    });
  });

  group('reconciliation', () {
    late ReconciliationService service;
    final day = DateTime(2026, 11, 12);
    final from = DateTime(2026, 11, 12);
    final to = DateTime(2026, 11, 13);

    setUp(() => service = ReconciliationService(database: database));

    Future<void> statement(StatementSource source, List<StatementLine> lines) =>
        service.importStatement(
          ParsedStatement(lines: lines, skipped: 0, errors: const []),
          source: source,
        );

    test('matches by reference, then by amount and time', () async {
      await sale(
        1050,
        method: PaymentMethod.upi,
        at: day.add(const Duration(hours: 10)),
        payments: [(PaymentMethod.upi, 1050, '8901')],
      );
      await sale(
        700,
        method: PaymentMethod.upi,
        at: day.add(const Duration(hours: 12)),
      );
      // Two identical amounts at the same time: left for the user.
      await sale(
        300,
        method: PaymentMethod.upi,
        at: day.add(const Duration(hours: 15)),
      );
      await sale(
        300,
        method: PaymentMethod.upi,
        at: day.add(const Duration(hours: 15, minutes: 5)),
      );
      await sale(999, at: day.add(const Duration(hours: 16))); // cash: ignored

      await statement(StatementSource.upi, [
        StatementLine(
          at: day.add(const Duration(hours: 10, minutes: 1)),
          hasTime: true,
          amountCents: 1050,
          reference: '412345678901',
        ),
        StatementLine(
          at: day.add(const Duration(hours: 12, minutes: 2)),
          hasTime: true,
          amountCents: 700,
        ),
        StatementLine(
          at: day.add(const Duration(hours: 15, minutes: 1)),
          hasTime: true,
          amountCents: 300,
        ),
      ]);

      expect(await service.autoMatch(from: from, to: to), 2);
      final lines = await service.lines(
        from: from,
        to: to.add(const Duration(days: 3)),
      );
      expect(lines.where((l) => l.isMatched).map((l) => l.matchType), [
        'reference',
        'amount',
      ]);
      final summary = await service.summary(from: from, to: to);
      final upi = summary.single;
      expect(upi.method, 'upi');
      expect(upi.appCents, 2350);
      expect(upi.matchedCents, 1750);
      expect(upi.unmatchedCount, 2);

      // The user picks one of the two 300s by hand.
      final payments = await service.payments(from: from, to: to);
      final open = payments.firstWhere((p) => !p.isMatched);
      await service.match([open.id], lines.last.id);
      expect(
        (await service.summary(from: from, to: to)).single.unmatchedCount,
        1,
      );

      await service.unmatchLine(lines.last.id);
      expect(
        (await service.summary(from: from, to: to)).single.unmatchedCount,
        2,
      );
    });

    test('a card settlement matches the day\'s card total', () async {
      await sale(
        400,
        method: PaymentMethod.card,
        at: day.add(const Duration(hours: 9)),
      );
      await sale(
        600,
        method: PaymentMethod.card,
        at: day.add(const Duration(hours: 18)),
      );
      await statement(StatementSource.card, [
        StatementLine(
          at: day.add(const Duration(days: 1)),
          hasTime: false,
          amountCents: 1000,
        ),
      ]);
      expect(await service.autoMatch(from: from, to: to), 2);
      final line = (await service.lines(
        from: from,
        to: to.add(const Duration(days: 3)),
      )).single;
      expect(line.matchType, 'batch');
      expect(line.differenceCents, 0);
    });

    test('importing the same statement twice adds nothing', () async {
      final lines = [
        StatementLine(
          at: day,
          hasTime: false,
          amountCents: 500,
          reference: 'A1',
        ),
      ];
      final first = await service.importStatement(
        ParsedStatement(lines: lines, skipped: 0, errors: const []),
        source: StatementSource.bank,
      );
      final again = await service.importStatement(
        ParsedStatement(lines: lines, skipped: 0, errors: const []),
        source: StatementSource.bank,
      );
      expect(first.added, 1);
      expect(again.added, 0);
      expect(again.duplicates, 1);
    });

    test('older sales without payment rows still count', () async {
      final db = await database.database;
      await db.insert('sales', {
        'id': 'old',
        'invoice_number': 'INV-OLD',
        'subtotal_cents': 800,
        'discount_cents': 0,
        'tax_cents': 0,
        'total_cents': 800,
        'payment_method': 'card',
        'created_at': day.add(const Duration(hours: 11)).toIso8601String(),
        'sync_status': 'synced',
      });
      final payments = await service.payments(from: from, to: to);
      expect(payments.single.id, 'pay-old');
      expect(payments.single.amountCents, 800);
    });
  });
}
