import 'package:billing_guru/core/currency/currency.dart';
import 'package:billing_guru/core/printing/receipt_paper_size.dart';
import 'package:billing_guru/core/printing/receipt_printer_dialog.dart';
import 'package:billing_guru/core/printing/receipt_template.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/domain/sale_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Sale _sale() => Sale(
  id: 's',
  invoiceNumber: 'INV-20261129-000042',
  items: const [
    SaleItem(
      id: '1',
      saleId: 's',
      productId: 'a',
      productName: 'Waffelroellchen Long Name',
      quantity: 3,
      unitPriceCents: 159,
      totalCents: 477,
    ),
  ],
  subtotalCents: 477,
  discountCents: 0,
  taxCents: 33,
  totalCents: 510,
  paymentMethod: PaymentMethod.card,
  createdAt: DateTime(2026, 11, 29, 15, 42),
  syncStatus: 'pending',
);

/// Opens the print dialog on a phone-sized screen and collects errors.
Future<List<String>> _openDialog(
  WidgetTester tester, {
  required PrinterLoader printerLoader,
}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(360 * 3, 740 * 3);
  addTearDown(tester.view.reset);

  final problems = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) => problems.add(details.exceptionAsString());

  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showReceiptPrintDialog(
              context,
              sale: _sale(),
              currency: AppCurrency.eur,
              template: ReceiptTemplate.values.first,
              businessDetails: 'Billing Guru\nMain Street 1',
              paperSize: ReceiptPaperSize.threeInch,
              printerLoader: printerLoader,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  try {
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  } finally {
    FlutterError.onError = previous;
  }
  return problems;
}

void main() {
  testWidgets('no printer: friendly warning instead of the platform error', (
    tester,
  ) async {
    final problems = await _openDialog(
      tester,
      printerLoader: () async =>
          throw Exception('MissingPluginException(listPrinters)'),
    );

    final warning = find.byKey(const Key('printerWarning'));
    expect(warning, findsOneWidget);
    expect(
      find.descendant(
        of: warning,
        matching: find.textContaining('No printer was found'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('MissingPluginException'), findsNothing);
    expect(find.textContaining('Unable to detect'), findsNothing);
    // Warning colours, not the plain dialog text.
    final box = tester.widget<Container>(warning).decoration! as BoxDecoration;
    expect(box.color, PrinterWarning.background);
    expect(problems, isEmpty);
  });

  testWidgets('an empty printer list shows the same warning', (tester) async {
    await _openDialog(tester, printerLoader: () async => const []);
    expect(find.byKey(const Key('printerWarning')), findsOneWidget);
  });

  testWidgets('the preview shows the whole receipt width on a phone', (
    tester,
  ) async {
    final problems = await _openDialog(
      tester,
      printerLoader: () async => const [],
    );
    expect(problems.where((p) => p.contains('overflowed')), isEmpty);

    // The receipt text is laid out at its full width (no clipped columns)
    // and scaled down so it sits inside the dialog.
    final text = find.textContaining('TOTAL');
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(
        paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
      ),
    );
    final dialog = tester.getRect(find.byType(AlertDialog));
    final receipt = tester.getRect(text);
    expect(receipt.left, greaterThanOrEqualTo(dialog.left));
    expect(receipt.right, lessThanOrEqualTo(dialog.right));
  });
}
