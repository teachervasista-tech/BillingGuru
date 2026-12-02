import 'dart:io';

import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/sync/sync_catalog.dart';
import 'package:billing_guru/core/sync/sync_change.dart';
import 'package:billing_guru/core/sync/sync_client.dart';
import 'package:billing_guru/core/sync/sync_crypto.dart';
import 'package:billing_guru/core/sync/sync_ingest.dart';
import 'package:billing_guru/core/sync/sync_meta.dart';
import 'package:billing_guru/core/sync/sync_outbox.dart';
import 'package:billing_guru/core/sync/sync_pairing.dart';
import 'package:billing_guru/core/sync/sync_server.dart';
import 'package:billing_guru/features/auth/data/user_service.dart';
import 'package:billing_guru/features/auth/domain/app_user.dart';
import 'package:billing_guru/features/checkout/data/repositories/checkout_repository.dart';
import 'package:billing_guru/features/checkout/domain/invoice_sequence.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/checkout/domain/sale_item.dart';
import 'package:billing_guru/features/products/data/product_category_service.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

Future<void> _addTea(AppDatabase database, {int stock = 20}) async {
  final db = await database.database;
  await db.insert('products', {
    'id': 'tea',
    'short_code': 'TEA',
    'name': 'Tea',
    'category': 'Drinks',
    'price_cents': 200,
    'tax_rate': 10,
    'stock_quantity': stock,
  });
}

Future<int> _stock(AppDatabase database, String id) async {
  final db = await database.database;
  final rows = await db.query('products', where: 'id = ?', whereArgs: [id]);
  return rows.first['stock_quantity'] as int;
}

Sale _sale(String id, String invoice, {int quantity = 2}) => Sale(
  id: id,
  invoiceNumber: invoice,
  items: [
    SaleItem(
      id: '$id-1',
      saleId: id,
      productId: 'tea',
      quantity: quantity,
      unitPriceCents: 200,
      totalCents: 200 * quantity,
    ),
  ],
  subtotalCents: 200 * quantity,
  discountCents: 0,
  taxCents: 0,
  totalCents: 200 * quantity,
  paymentMethod: PaymentMethod.cash,
  createdAt: DateTime.now(),
  syncStatus: 'pending',
);

void main() {
  tearDown(() {
    SyncOutbox.enabled = false;
    SyncOutbox.invoicePrefix = '';
    SyncOutbox.onRecorded = null;
  });

  group('schema v9', () {
    test('catalog changes get increasing sync revs', () async {
      final database = createTestDatabase();
      final db = await database.database;
      final before = await SyncMeta.currentRev(db);
      await _addTea(database);
      final afterInsert = await SyncMeta.currentRev(db);
      expect(afterInsert, greaterThan(before));

      await db.update('products', {'price_cents': 250}, where: "id = 'tea'");
      final pull = await SyncCatalog.changesSince(db, afterInsert);
      expect(pull.tables['products']!.single['price_cents'], 250);
      expect(pull.tables['products']!.single.containsKey('sync_rev'), isFalse);
    });

    test('deleting a category leaves a tombstone', () async {
      final database = createTestDatabase();
      final db = await database.database;
      final service = ProductCategoryService(database: database);
      await ProductCategoryService.ensure(db, 'Snacks');
      final snacks = (await service.getCategories()).firstWhere(
        (c) => c.name == 'Snacks',
      );
      final rev = await SyncMeta.currentRev(db);
      await service.delete(snacks, moveProductsTo: 'Other');
      final pull = await SyncCatalog.changesSince(db, rev);
      expect(pull.tombstones.map((t) => t.id), contains(snacks.id));
    });

    test('a failed sale leaves nothing in the outbox', () async {
      final database = createTestDatabase();
      await _addTea(database, stock: 1);
      SyncOutbox.enabled = true;
      await expectLater(
        CheckoutRepository(database: database).saveSale(_sale('s1', 'X-1')),
        throwsException,
      );
      final db = await database.database;
      expect(await db.query('sync_outbox'), isEmpty);
    });
  });

  group('ingest', () {
    late AppDatabase pc;
    late SyncIngestService ingest;

    setUp(() async {
      pc = createTestDatabase();
      ingest = SyncIngestService(database: pc);
      await _addTea(pc);
    });

    SyncChange saleChange(String changeId, {int quantity = 3}) => SyncChange(
      id: changeId,
      kind: 'sale',
      createdAt: DateTime.now(),
      rows: [
        SyncRow('sales', SyncRowMode.insert, {
          'id': 'sale-$changeId',
          'invoice_number': 'M1-INV-$changeId',
          'subtotal_cents': 600,
          'discount_cents': 0,
          'tax_cents': 0,
          'total_cents': 600,
          'payment_method': 'cash',
          'created_at': DateTime.now().toIso8601String(),
          'sync_status': 'pending',
          'device_id': 'spoofed',
        }),
      ],
      deltas: [SyncDelta('products', 'tea', 'stock_quantity', -quantity)],
    );

    test('a change is applied once, even when pushed twice', () async {
      final first = await ingest.apply(saleChange('c1'), deviceId: 'phone-1');
      final again = await ingest.apply(saleChange('c1'), deviceId: 'phone-1');
      expect(first.status, IngestStatus.applied);
      expect(again.status, IngestStatus.duplicate);
      expect(await _stock(pc, 'tea'), 17);
      final db = await pc.database;
      final sale = (await db.query('sales')).single;
      expect(sale['device_id'], 'phone-1', reason: 'the PC decides');
    });

    test('a phone sale is kept even if the PC is short of stock', () async {
      final result = await ingest.apply(
        saleChange('c2', quantity: 25),
        deviceId: 'phone-1',
      );
      expect(result.status, IngestStatus.applied);
      expect(await _stock(pc, 'tea'), -5);
    });

    test('a product edit never overwrites the PC stock', () async {
      final result = await ingest.apply(
        SyncChange(
          id: 'p1',
          kind: 'product',
          createdAt: DateTime.now(),
          rows: [
            SyncRow('products', SyncRowMode.upsert, {
              'id': 'tea',
              'short_code': 'TEA',
              'name': 'Masala tea',
              'category': 'Hot drinks',
              'price_cents': 300,
              'tax_rate': 10,
              'stock_quantity': 999,
            }),
          ],
        ),
        deviceId: 'phone-1',
      );
      expect(result.status, IngestStatus.applied);
      final db = await pc.database;
      final tea = (await db.query('products', where: "id = 'tea'")).single;
      expect(tea['name'], 'Masala tea');
      expect(tea['stock_quantity'], 20);
      expect(
        await db.query('product_categories', where: "name = 'Hot drinks'"),
        hasLength(1),
      );
    });

    test('tables outside the whitelist are refused', () async {
      final result = await ingest.apply(
        SyncChange(
          id: 'evil',
          kind: 'sale',
          createdAt: DateTime.now(),
          rows: [
            SyncRow('users', SyncRowMode.insert, {'id': 'x', 'username': 'x'}),
          ],
        ),
        deviceId: 'phone-1',
      );
      expect(result.status, IngestStatus.failed);
    });

    test('a clashing short code is reported, not thrown', () async {
      final result = await ingest.apply(
        SyncChange(
          id: 'p2',
          kind: 'product',
          createdAt: DateTime.now(),
          rows: [
            SyncRow('products', SyncRowMode.upsert, {
              'id': 'other-tea',
              'short_code': 'TEA',
              'name': 'Other tea',
              'price_cents': 100,
              'tax_rate': 0,
              'stock_quantity': 1,
            }),
          ],
        ),
        deviceId: 'phone-1',
      );
      expect(result.status, IngestStatus.failed);
      expect(result.error, contains('short code'));
    });
  });

  test('pairing QR round-trips through the Play Store link', () {
    const qr = PairingQr(
      host: '192.168.1.20',
      port: 47321,
      shopId: 'shop-1',
      code: 'abc_DEF-123',
    );
    final url = qr.toUrl();
    expect(url, startsWith('https://play.google.com/store/apps/details'));
    expect(url, contains('id=com.vasttech.billingguru'));
    final parsed = PairingQr.parse(url)!;
    expect(parsed.host, qr.host);
    expect(parsed.port, qr.port);
    expect(parsed.shopId, qr.shopId);
    expect(parsed.code, qr.code);
    expect(PairingQr.parse('890000000001'), isNull);
  });

  test('cipher refuses a message sealed for another purpose', () async {
    final cipher = SyncCipher(SyncCipher.randomBytes(32));
    final sealed = await cipher.sealJson({'a': 1}, aad: 'sync:one');
    expect(await cipher.openJson(sealed, aad: 'sync:one'), {'a': 1});
    expect(
      () => cipher.openJson(sealed, aad: 'sync:two'),
      throwsA(isA<SyncCryptoException>()),
    );
  });

  group('phone and PC end to end', () {
    late AppDatabase pc;
    late AppDatabase phone;
    late PairingService pairing;
    late SyncServer server;
    late SyncClient client;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      pc = createTestDatabase();
      phone = createTestDatabase();
      await _addTea(pc, stock: 50);
      await UserService(database: pc).createUser(
        username: 'owner',
        displayName: 'Shop Owner',
        password: 'Secret123',
        role: UserRole.admin,
      );
      pairing = PairingService(database: pc);
      server = SyncServer(
        database: pc,
        pairing: pairing,
        ingest: SyncIngestService(database: pc),
        port: 0,
        discoveryPort: 0,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      await server.start();
      client = SyncClient(
        database: phone,
        discoverPort: 0,
        interval: const Duration(hours: 1),
      );
      await client.init();
    });

    tearDown(() async {
      await client.dispose();
      await server.dispose();
    });

    Future<PairingQr> qr() async => PairingQr(
      host: '127.0.0.1',
      port: server.status.value.port!,
      shopId: await SyncMeta.shopId(await pc.database),
      code: pairing.newCode().value,
    );

    test('pair, sign in with the PC user, bill on the phone', () async {
      final paired = await client.pair(await qr(), deviceName: 'Counter 2');
      expect(paired.invoicePrefix, 'M1-');
      expect((await pairing.devices()).single.name, 'Counter 2');

      // Same login as the PC.
      final user = await UserService(database: phone)
          .authenticate('owner', 'Secret123');
      expect(user.displayName, 'Shop Owner');

      // The PC's catalog, with its stock.
      expect(await _stock(phone, 'tea'), 50);

      // Bill on the phone; it is numbered for this phone.
      final checkout = CheckoutRepository(database: phone);
      final invoice = await checkout.nextInvoiceNumber(
        InvoiceSequenceReset.daily,
        DateTime.now(),
      );
      expect(invoice, startsWith('M1-INV-'));
      await checkout.saveSale(_sale('phone-sale', invoice, quantity: 4));
      expect(await _stock(phone, 'tea'), 46);

      await client.syncNow();
      final pcDb = await pc.database;
      final sale = (await pcDb.query('sales')).single;
      expect(sale['invoice_number'], invoice);
      expect(sale['device_id'], paired.deviceId);
      expect(await _stock(pc, 'tea'), 46);
      expect(client.status.value.pending, 0);

      // Sending everything again changes nothing on the PC.
      final phoneDb = await phone.database;
      await phoneDb.update('sync_outbox', {'status': 'pending'});
      await client.syncNow();
      expect(await pcDb.query('sales'), hasLength(1));
      expect(await _stock(pc, 'tea'), 46);

      // A return on the phone reaches the PC too.
      await SalesLocalService(database: phone)
          .returnItems('phone-sale', {'phone-sale-1': 1});
      await client.syncNow();
      expect(await _stock(pc, 'tea'), 47);
      final returned = (await pcDb.query('sales')).single;
      expect(returned['status'], 'partially_refunded');

      // A price change on the PC reaches the phone.
      await pcDb.update('products', {'price_cents': 250}, where: "id = 'tea'");
      await client.syncNow();
      final phoneTea = (await phoneDb.query(
        'products',
        where: "id = 'tea'",
      )).single;
      expect(phoneTea['price_cents'], 250);
      expect(phoneTea['stock_quantity'], 47);
    });

    test('unsent phone sales still count after a pull', () async {
      await client.pair(await qr(), deviceName: 'Phone');
      await server.stop();
      await CheckoutRepository(database: phone)
          .saveSale(_sale('offline', 'M1-X-1', quantity: 5));
      expect(await _stock(phone, 'tea'), 45);
      // A pull carrying the PC's stock (50) while the sale is still queued.
      final phoneDb = await phone.database;
      await phoneDb.transaction((txn) async {
        final pull = await SyncCatalog.changesSince(await pc.database, 0);
        await SyncCatalog.apply(txn, pull);
        await SyncClient.reapplyPendingStock(txn, pull);
      });
      expect(await _stock(phone, 'tea'), 45);
    });

    test('a pairing code works once', () async {
      final code = await qr();
      await client.pair(code, deviceName: 'First');
      final second = SyncClient(
        database: createTestDatabase(),
        discoverPort: 0,
      );
      await expectLater(
        second.pair(code, deviceName: 'Second'),
        throwsA(isA<SyncPairException>()),
      );
      await second.dispose();
    });

    test('a revoked phone is told it is no longer paired', () async {
      final paired = await client.pair(await qr(), deviceName: 'Phone');
      await pairing.revoke(paired.deviceId);
      await client.syncNow();
      expect(client.status.value.pairing!.revoked, isTrue);
      expect(SyncOutbox.enabled, isFalse);
    });

    test('phone data from before pairing is sent once', () async {
      await _addTea(phone, stock: 9);
      final phoneDb = await phone.database;
      await phoneDb.insert('products', {
        'id': 'samosa',
        'short_code': 'SAM',
        'name': 'Samosa',
        'price_cents': 100,
        'tax_rate': 0,
        'stock_quantity': 30,
      });
      await CheckoutRepository(database: phone)
          .saveSale(_sale('early', 'INV-20261201-0001', quantity: 1));

      await client.pair(await qr(), deviceName: 'Phone');
      final pcDb = await pc.database;
      final sale = (await pcDb.query('sales')).single;
      expect(sale['invoice_number'], 'M1-INV-20261201-0001');
      // History only: the PC's own count of an existing product stays.
      expect(await _stock(pc, 'tea'), 50);
      // A product new to the PC arrives with the phone's count.
      expect(await _stock(pc, 'samosa'), 30);
    });
  });
}
