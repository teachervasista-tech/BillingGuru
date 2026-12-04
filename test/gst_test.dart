import 'package:archive/archive.dart';
import 'package:billing_guru/core/currency/currency.dart';
import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/printing/receipt_printer_service.dart';
import 'package:billing_guru/core/printing/receipt_template.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/core/sync/sync_catalog.dart';
import 'package:billing_guru/core/tax/gst.dart';
import 'package:billing_guru/features/cart/presentation/view_models/bill_totals_provider.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/presentation/view_models/checkout_view_model.dart';
import 'package:billing_guru/features/products/data/models/product_mapper.dart';
import 'package:billing_guru/features/products/data/services/product_import.dart';
import 'package:billing_guru/features/reports/data/services/gstr1_service.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

void main() {
  group('GSTIN', () {
    test('accepts a GSTIN with a correct check digit', () {
      expect(Gstin.isValid('27AAPFU0939F1ZV'), isTrue);
      expect(Gstin.problem('27AAPFU0939F1ZV'), isNull);
    });

    test('rejects a wrong check digit, state or shape', () {
      expect(Gstin.isValid('27AAPFU0939F1ZW'), isFalse);
      expect(Gstin.problem('27AAPFU0939F1ZW'), contains('check digit'));
      expect(Gstin.problem('99AAPFU0939F1ZV'), contains('state code'));
      expect(Gstin.problem('27AAPFU0939'), contains('15 characters'));
    });

    test('check digit round-trips for another state', () {
      const body = '29ABCDE1234F1Z';
      final gstin = '$body${Gstin.checkDigit(body)}';
      expect(Gstin.isValid(gstin), isTrue);
    });
  });

  group('rates and financial year', () {
    test('formats and parses basis points', () {
      expect(formatRateBp(1800), '18%');
      expect(formatRateBp(25), '0.25%');
      expect(formatRateBp(300), '3%');
      expect(parseRateBp('0.25'), 25);
      expect(parseRateBp('18%'), 1800);
      expect(parseRateBp('abc'), isNull);
    });

    test('financial year turns over on 1 April', () {
      expect(GstFinancialYear.code(DateTime(2027, 3, 31)), '2627');
      expect(GstFinancialYear.code(DateTime(2027, 4, 1)), '2728');
      expect(GstFinancialYear.label(DateTime(2026, 12, 4)), '2026-27');
    });

    test('invoice numbers stay within 16 characters on a phone', () {
      final prefix = GstFinancialYear.invoicePrefix(
        InvoicePrefix.clean('kp-shop'),
        DateTime(2026, 12, 4),
      );
      expect(prefix, 'KPSH2627-');
      expect('M1-${prefix}9999'.length, lessThanOrEqualTo(16));
    });
  });

  group('calculator', () {
    test('tax-inclusive price keeps the shown total', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(unitPriceCents: 10500, quantity: 1, rateBp: 500),
      ], roundOff: false);
      expect(bill.taxableCents, 10000);
      expect(bill.cgstCents, 250);
      expect(bill.sgstCents, 250);
      expect(bill.totalCents, 10500);
    });

    test('tax-exclusive price adds tax on top', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(
          unitPriceCents: 10000,
          quantity: 2,
          rateBp: 1800,
          priceIncludesTax: false,
        ),
      ], roundOff: false);
      expect(bill.taxableCents, 20000);
      expect(bill.cgstCents, 1800);
      expect(bill.sgstCents, 1800);
      expect(bill.totalCents, 23600);
    });

    test('inter-state uses IGST', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(
          unitPriceCents: 10000,
          quantity: 1,
          rateBp: 1800,
          priceIncludesTax: false,
        ),
      ], interState: true);
      expect(bill.igstCents, 1800);
      expect(bill.cgstCents + bill.sgstCents, 0);
    });

    test('rounds the bill to the rupee', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(
          unitPriceCents: 1099,
          quantity: 1,
          rateBp: 500,
          priceIncludesTax: false,
        ),
      ]);
      // 10.99 + 0.27 + 0.27 = 11.53 -> 12.00
      expect(bill.cgstCents, 27);
      expect(bill.roundOffCents, 47);
      expect(bill.totalCents, 1200);
    });

    test('composition charges no tax', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(unitPriceCents: 10500, quantity: 1, rateBp: 500),
      ], composition: true);
      expect(bill.taxCents, 0);
      expect(bill.totalCents, 10500);
    });

    test('mixed rates are summarised by rate', () {
      final bill = GstCalculator.calculate([
        const GstLineInput(unitPriceCents: 10500, quantity: 1, rateBp: 500),
        const GstLineInput(unitPriceCents: 11800, quantity: 1, rateBp: 1800),
        const GstLineInput(unitPriceCents: 2100, quantity: 1, rateBp: 500),
      ], roundOff: false);
      final summary = bill.byRate;
      expect(summary.map((r) => r.rateBp), [500, 1800]);
      expect(summary.first.taxableCents, 12000);
      expect(summary.last.taxableCents, 10000);
    });

    test('inter-state only when the buyer GSTIN is from another state', () {
      expect(
        GstCalculator.isInterState(
          shopStateCode: '29',
          buyerGstin: '27AAPFU0939F1ZV',
        ),
        isTrue,
      );
      expect(
        GstCalculator.isInterState(shopStateCode: '27', buyerGstin: null),
        isFalse,
      );
    });
  });

  test('product import reads HSN, GST rate and inclusive columns', () {
    final parsed = parseProductRows([
      ['Name', 'Price', 'HSN', 'GST rate', 'Price includes GST'],
      ['Masala dosa', '120', '996331', '5', 'yes'],
      ['Gold coin', '6000', '7118', '3', 'no'],
      ['Bad', '10', '', 'abc', ''],
    ], defaultTaxRate: 19);
    expect(parsed.products, hasLength(2));
    expect(parsed.products.first.hsnSac, '996331');
    expect(parsed.products.first.gstRateBp, 500);
    expect(parsed.products.last.gstRateBp, 300);
    expect(parsed.products.last.priceIncludesTax, isFalse);
    expect(parsed.errors.single, contains('GST rate'));
  });

  test('the PC sends its GST settings to phones', () async {
    final pc = createTestDatabase();
    final phone = createTestDatabase();
    final pcDb = await pc.database;
    for (final entry in const GstSettings(
      enabled: true,
      invoicePrefix: 'KP',
    ).toStore().entries) {
      await pcDb.insert('app_settings', {
        'key': entry.key,
        'value': entry.value,
      });
    }
    await pcDb.insert('app_settings', {'key': 'currency_code', 'value': 'INR'});

    final pull = CatalogPull.fromJson(
      (await SyncCatalog.changesSince(pcDb, 0)).toJson(),
    );
    expect(pull.settings[GstSettings.keyEnabled], 'true');
    expect(pull.settings.containsKey('currency_code'), isFalse);

    final phoneDb = await phone.database;
    expect(
      await phoneDb.transaction((txn) => SyncCatalog.applySettings(txn, pull)),
      isTrue,
    );
    expect(
      await phoneDb.transaction((txn) => SyncCatalog.applySettings(txn, pull)),
      isFalse,
    );
    final stored = {
      for (final row in await phoneDb.query('app_settings'))
        row['key'] as String: row['value'] as String,
    };
    expect(GstSettings.fromStore(stored).invoicePrefix, 'KP');
    await pc.close();
    await phone.close();
  });

  group('GST billing end to end', () {
    late AppDatabase database;
    late ProviderContainer container;
    final shopGstin = '29ABCDE1234F1Z${Gstin.checkDigit('29ABCDE1234F1Z')}';

    setUp(() async {
      expect(Gstin.isValid(shopGstin), isTrue);
      database = createTestDatabase();
      final db = await database.database;
      await db.insert('products', {
        'id': 'dosa',
        'short_code': 'DOSA',
        'name': 'Masala dosa',
        'price_cents': 10500,
        'tax_rate': 5,
        'gst_rate_bp': 500,
        'hsn_sac': '996331',
        'price_includes_tax': 1,
        'stock_quantity': 100,
      });
      await db.insert('products', {
        'id': 'juice',
        'short_code': 'JUICE',
        'name': 'Packed juice',
        'price_cents': 5000,
        'tax_rate': 12,
        'gst_rate_bp': 1200,
        'hsn_sac': '2202',
        'price_includes_tax': 0,
        'stock_quantity': 100,
      });
      container = await createTestContainer(
        database: database,
        user: testAdmin,
        storedSettings: GstSettings(
          enabled: true,
          gstin: shopGstin,
          invoicePrefix: 'KP',
        ).toStore(),
      );
    });

    tearDown(() async {
      container.dispose();
      await database.close();
    });

    Future<Sale> sell({String? buyerGstin}) async {
      final db = await database.database;
      final cart = container.read(cartProvider.notifier);
      for (final id in ['dosa', 'dosa', 'juice']) {
        final row = (await db.query(
          'products',
          where: 'id = ?',
          whereArgs: [id],
        )).single;
        cart.addProduct(ProductMapper.fromMap(row));
      }
      if (buyerGstin != null) {
        container.read(buyerGstinOverrideProvider.notifier).set(buyerGstin);
      }
      final checkout = container.read(checkoutViewModelProvider.notifier);
      final sale = await checkout.recordSale(
        container.read(cartProvider),
        PaymentMethod.cash,
      );
      cart.clear();
      return sale;
    }

    test('a B2C sale is a tax invoice with CGST and SGST per line', () async {
      final totals = container.read(billTotalsProvider);
      expect(totals.gst, isNotNull);

      final sale = await sell();
      final year = GstFinancialYear.code(DateTime.now());
      expect(sale.invoiceNumber, 'KP$year-0001');
      expect(sale.gst!.documentType, GstDocumentType.taxInvoice);
      expect(sale.gst!.placeOfSupply, '29');
      // 2 x 105.00 incl. 5% -> 200.00 + 5.00 + 5.00;
      // 50.00 + 12% -> 50.00 + 3.00 + 3.00.
      final dosa = sale.items.first;
      expect(dosa.taxableCents, 20000);
      expect(dosa.cgstCents, 500);
      expect(sale.subtotalCents, 25000);
      expect(sale.taxCents, 1600);
      expect(sale.totalCents, 26600);

      final second = await sell();
      expect(second.invoiceNumber, 'KP$year-0002');

      final stored = await SalesLocalService(database: database)
          .getSaleById(sale.id);
      expect(stored!.gst!.shopGstin, shopGstin);
      final items = await SalesLocalService(database: database)
          .getSaleItems(sale.id);
      expect(items.first.hsnSac, '996331');
      expect(items.first.sgstCents, 500);

      final receipt = ReceiptFormatter.format(
        stored.toSale(items),
        AppCurrency.inr,
        template: ReceiptTemplate.detailed,
        businessDetails: 'Dosa Corner',
      );
      expect(receipt, contains('TAX INVOICE'));
      expect(receipt, contains('GSTIN: $shopGstin'));
      expect(receipt, contains('HSN/SAC 996331'));
      expect(receipt, contains('CGST'));
      expect(receipt, contains('Place of supply: 29-Karnataka'));
    });

    test('an out-of-state business buyer gets IGST', () async {
      final sale = await sell(buyerGstin: '27AAPFU0939F1ZV');
      expect(sale.gst!.interState, isTrue);
      expect(sale.gst!.placeOfSupply, '27');
      expect(sale.items.first.igstCents, 1000);
      expect(sale.items.first.cgstCents, 0);
    });

    test('returns get a credit note and refund the line tax', () async {
      final sale = await sell();
      final service = SalesLocalService(database: database);
      final items = await service.getSaleItems(sale.id);
      await service.returnItems(sale.id, {items.first.id: 1});

      final db = await database.database;
      final ret = (await db.query('sale_returns')).single;
      expect(
        ret['credit_note_number'],
        'CN${GstFinancialYear.code(DateTime.now())}-0001',
      );
      expect(ret['refund_cents'], 10500);
      expect(ret['refund_tax_cents'], 500);
    });

    test('voiding cancels the invoice without a credit note', () async {
      final sale = await sell();
      await SalesLocalService(database: database).voidSale(sale.id);
      final db = await database.database;
      expect(
        (await db.query('sale_returns')).single['credit_note_number'],
        isNull,
      );
    });

    test('GSTR-1 lists B2B, B2CS, credit notes, HSN and documents', () async {
      await sell();
      final b2b = await sell(buyerGstin: '27AAPFU0939F1ZV');
      final voided = await sell();
      final service = SalesLocalService(database: database);
      await service.voidSale(voided.id);
      final b2bItems = await service.getSaleItems(b2b.id);
      await service.returnItems(b2b.id, {b2bItems.first.id: 1});

      final report = await Gstr1Service(database: database)
          .build(DateTime.now());

      expect(report.totals.invoices, 2);
      expect(report.totals.cancelled, 1);
      expect(report.totals.creditNotes, 1);
      // B2B invoice: one row per rate.
      expect(report.b2b, hasLength(2));
      expect(report.b2b.first[0], '27AAPFU0939F1ZV');
      expect(report.b2b.first[5], '27-Maharashtra');
      // B2CS: the one B2C sale in Karnataka at 5% and 12%.
      expect(report.b2cs.map((r) => r[2]), ['12', '5']);
      expect(report.b2cs.firstWhere((r) => r[2] == '5')[4], '200.00');
      expect(report.cdnr.single[2], startsWith('CN'));
      expect(report.cdnr.single[11], '100.00');
      expect(report.hsnB2c.map((r) => r[0]), containsAll(['996331', '2202']));
      expect(report.hsnB2c.first[2], anyOf('NA', 'NOS-NUMBERS'));
      final invoiceDocs = report.docs.firstWhere(
        (r) => r[0] == 'Invoices for outward supply',
      );
      expect(invoiceDocs[3], 3);
      expect(invoiceDocs[4], 1);

      final zip = ZipDecoder().decodeBytes(report.toZip());
      expect(zip.files.map((f) => f.name), [
        'b2b.csv',
        'b2cs.csv',
        'cdnr.csv',
        'hsn_b2b.csv',
        'hsn_b2c.csv',
        'docs.csv',
      ]);
    });

    test('with GST off the old single tax rate still applies', () async {
      await container
          .read(appSettingsProvider.notifier)
          .update((s) => s.copyWith(gst: const GstSettings()));
      final sale = await sell();
      expect(sale.gst, isNull);
      expect(sale.invoiceNumber, startsWith('INV-'));
      expect(sale.subtotalCents, 10500 * 2 + 5000);
    });
  });
}
