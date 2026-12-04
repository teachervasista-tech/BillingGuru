import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/features/checkout/data/repositories/checkout_repository.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/domain/sale_item.dart';
import 'package:billing_guru/features/checkout/domain/sale_payment.dart';
import 'package:billing_guru/features/reconciliation/data/reconciliation_service.dart';
import 'package:billing_guru/features/reconciliation/data/statement_parser.dart';
import 'package:billing_guru/features/reconciliation/presentation/payments_screen.dart';
import 'package:billing_guru/features/reconciliation/presentation/reconciliation_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

Future<void> _sale(
  AppDatabase database,
  String id,
  int total,
  PaymentMethod method,
) async {
  await CheckoutRepository(database: database).saveSale(
    Sale(
      id: id,
      invoiceNumber: 'INV-$id',
      items: [
        SaleItem(
          id: 'i-$id',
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
      paymentMethod: method,
      createdAt: DateTime.now(),
      syncStatus: 'pending',
      payments: [
        SalePayment(
          id: 'p-$id',
          saleId: id,
          method: method,
          amountCents: total,
        ),
      ],
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  Future<AppDatabase> seeded(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = createTestDatabase();
    await tester.runAsync(() async {
      final db = await database.database;
      await db.update('products', {'stock_quantity': 100});
      await _sale(database, 'a', 1000, PaymentMethod.cash);
      await _sale(database, 'b', 2500, PaymentMethod.upi);
    });
    return database;
  }

  testWidgets('day close shows takings by method and the cash difference', (
    tester,
  ) async {
    final database = await seeded(tester);
    final container = await createTestContainer(
      database: database,
      user: testAdmin,
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PaymentsScreen()),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Durations.long2));
    await tester.pumpAndSettle();

    expect(find.text('Reconciliation'), findsOneWidget);
    expect(find.textContaining('Cash · 1 bill(s)'), findsOneWidget);
    expect(find.textContaining('UPI · 1 bill(s)'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('openingCashField')), '5');
    await tester.enterText(find.byKey(const Key('countedCashField')), '14');
    await tester.pump();
    final variance = tester.widget<Text>(find.byKey(const Key('cashVariance')));
    expect(variance.data, startsWith('Short by'));
  });

  testWidgets('import dialog guesses columns and previews credits', (
    tester,
  ) async {
    final rows = StatementParser.parseCsv(
      'Account,1234\n'
      'Txn Date,Narration,Ref No,Debit,Credit\n'
      '01/12/2026 10:15,UPI/PAYER,UTR123456,,250.00\n'
      '01/12/2026 11:00,ATM,,500.00,\n',
    );
    _ImportResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final choice = await showDialog<Object>(
                context: context,
                builder: (_) => StatementImportDialog(
                  rows: rows,
                  fileName: 'phonepe_dec.csv',
                ),
              );
              result = _ImportResult(choice);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final count = tester.widget<Text>(
      find.byKey(const Key('statementPreviewCount')),
    );
    expect(count.data, startsWith('1 credit(s) to import'));
    expect(find.text(StatementSource.upi.label), findsOneWidget);

    await tester.tap(find.byKey(const Key('confirmImportButton')));
    await tester.pumpAndSettle();
    expect(result?.choice, isNotNull);
  });

  testWidgets('manual match shows the difference to the statement line', (
    tester,
  ) async {
    final at = DateTime(2026, 12, 1, 10);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ManualMatchDialog(
            line: SettlementLine(
              id: 'l1',
              source: StatementSource.card,
              at: at,
              hasTime: false,
              amountCents: 2950,
            ),
            candidates: [
              AppPayment(
                id: 'p1',
                saleId: 's1',
                invoiceNumber: 'INV-1',
                method: 'card',
                amountCents: 1000,
                at: at,
              ),
              AppPayment(
                id: 'p2',
                saleId: 's2',
                invoiceNumber: 'INV-2',
                method: 'card',
                amountCents: 2000,
                at: at,
              ),
            ],
            money: (c) => (c / 100).toStringAsFixed(2),
          ),
        ),
      ),
    );
    await tester.tap(find.textContaining('INV-1'));
    await tester.tap(find.textContaining('INV-2'));
    await tester.pump();
    final diff = tester.widget<Text>(find.byKey(const Key('matchDifference')));
    expect(diff.data, startsWith('Difference -0.50'));
  });
}

class _ImportResult {
  const _ImportResult(this.choice);

  final Object? choice;
}
