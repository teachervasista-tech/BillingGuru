import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/sync/sync_catalog.dart';
import 'package:billing_guru/core/sync/sync_change.dart';
import 'package:billing_guru/core/sync/sync_ingest.dart';
import 'package:billing_guru/core/sync/sync_outbox.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/presentation/view_models/checkout_view_model.dart';
import 'package:billing_guru/features/orders/data/order_service.dart';
import 'package:billing_guru/features/orders/domain/restaurant.dart';
import 'package:billing_guru/features/orders/presentation/order_providers.dart';
import 'package:billing_guru/features/products/data/models/product_mapper.dart';
import 'package:billing_guru/features/products/data/product_category_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

Future<void> _menu(AppDatabase database) async {
  final db = await database.database;
  for (final (id, name, category, price, track) in [
    ('naan', 'Butter naan', 'Breads', 6000, 0),
    ('curry', 'Paneer curry', 'Mains', 24000, 0),
    ('cola', 'Cola', 'Drinks', 4000, 1),
  ]) {
    await ProductCategoryService.ensure(db, category);
    await db.insert('products', {
      'id': id,
      'short_code': id.toUpperCase(),
      'name': name,
      'category': category,
      'price_cents': price,
      'tax_rate': 0,
      'stock_quantity': track == 1 ? 10 : 0,
      'track_stock': track,
    });
  }
}

OrderLineDraft _line(String id, String name, int price, int qty, [String? n]) =>
    OrderLineDraft(
      productId: id,
      productName: name,
      unitPriceCents: price,
      quantity: qty,
      notes: n,
    );

void main() {
  late AppDatabase database;
  late OrderService service;

  setUp(() async {
    database = createTestDatabase();
    service = OrderService(database: database);
    await _menu(database);
  });
  tearDown(() async {
    SyncOutbox.enabled = false;
    SyncOutbox.invoicePrefix = '';
    await database.close();
  });

  group('kitchen tickets', () {
    test('split by station, drinks skipped, only changes sent again', () async {
      await service.saveStation(name: 'Kitchen');
      await service.saveStation(name: 'Tandoor', printerName: 'TandoorPrn');
      final stations = await service.stations();
      final tandoor = stations.firstWhere((s) => s.name == 'Tandoor');
      await service.setCategoryStation('Breads', tandoor.id);
      await service.setCategoryStation('Drinks', noKitchenStation);
      await service.saveTable(name: 'T1');
      final table = (await service.tables()).single;

      final order = await service.create(type: OrderType.dineIn, table: table);
      expect(order.orderNumber, '1');
      expect(order.label, 'T1');

      var kots = await service.sendToKitchen(
        order.id,
        drafts: [
          _line('naan', 'Butter naan', 6000, 2),
          _line('curry', 'Paneer curry', 24000, 1, 'less spicy'),
          _line('cola', 'Cola', 4000, 2),
        ],
      );
      expect(kots, hasLength(2));
      final bread = kots.firstWhere((k) => k.stationId == tandoor.id);
      final mains = kots.firstWhere((k) => k.stationName == 'Kitchen');
      expect(bread.lines.single.quantity, 2);
      expect(mains.lines.single.notes, 'less spicy');
      expect({bread.kotNumber, mains.kotNumber}, {'1', '2'});

      var saved = (await service.order(order.id))!;
      expect(saved.totalCents, 2 * 6000 + 24000 + 2 * 4000);
      expect(saved.hasUnsent, isFalse);

      // One more naan, curry taken off: a new ticket and a cancellation.
      kots = await service.sendToKitchen(
        order.id,
        drafts: [
          _line('naan', 'Butter naan', 6000, 3),
          _line('cola', 'Cola', 4000, 2),
        ],
      );
      expect(kots, hasLength(2));
      final more = kots.firstWhere((k) => !k.isCancel);
      final cancel = kots.firstWhere((k) => k.isCancel);
      expect(more.lines.single.quantity, 1);
      expect(cancel.lines.single.productName, 'Paneer curry');
      expect(cancel.lines.single.quantity, -1);
      expect(formatKot(cancel), contains('CANCEL'));

      // Nothing changed: no ticket.
      expect(await service.sendToKitchen(order.id), isEmpty);

      final board = await service.kitchenTickets();
      expect(board, hasLength(4));
      expect(await service.kitchenTickets(stationId: tandoor.id), hasLength(2));

      await service.setKotStatus(more.id, KotStatus.preparing);
      final updated = (await service.kitchenTickets()).firstWhere(
        (k) => k.id == more.id,
      );
      expect(updated.status, KotStatus.preparing);
      saved = (await service.order(order.id))!;
      expect(saved.lines.where((l) => l.quantity > 0), hasLength(2));
    });

    test('without stations everything goes on one kitchen ticket', () async {
      final order = await service.create(type: OrderType.takeaway);
      final kots = await service.sendToKitchen(
        order.id,
        drafts: [
          _line('naan', 'Butter naan', 6000, 1),
          _line('curry', 'Paneer curry', 24000, 1),
        ],
      );
      expect(kots.single.stationId, isNull);
      expect(kots.single.lines, hasLength(2));
      expect(kots.single.orderLabel, 'Takeaway #1');
    });

    test('cancelling an order sends cancellations and closes it', () async {
      final order = await service.create(type: OrderType.takeaway);
      await service.sendToKitchen(
        order.id,
        drafts: [_line('curry', 'Paneer curry', 24000, 2)],
      );
      final kots = await service.cancel(order.id);
      expect(kots.single.isCancel, isTrue);
      expect(kots.single.lines.single.quantity, -2);
      expect(await service.openOrders(), isEmpty);
      expect((await service.order(order.id))!.status, OrderStatus.cancelled);
    });

    test('order numbers restart each day and keep the phone prefix', () async {
      var now = DateTime(2026, 12, 4, 10);
      final clocked = OrderService(database: database, clock: () => now);
      expect((await clocked.create(type: OrderType.takeaway)).orderNumber, '1');
      expect((await clocked.create(type: OrderType.takeaway)).orderNumber, '2');
      now = DateTime(2026, 12, 5, 9);
      expect((await clocked.create(type: OrderType.takeaway)).orderNumber, '1');
      SyncOutbox.invoicePrefix = 'M1-';
      expect(
        (await clocked.create(type: OrderType.takeaway)).orderNumber,
        'M1-1',
      );
      SyncOutbox.invoicePrefix = '';
      expect((await clocked.create(type: OrderType.takeaway)).orderNumber, '2');
    });
  });

  group('billing an order', () {
    test('made-to-order dishes sell without stock; the order closes', () async {
      final container = await createTestContainer(database: database);
      addTearDown(container.dispose);
      final active = container.read(activeOrderProvider.notifier);
      await active.start(type: OrderType.takeaway);
      final db = await database.database;
      final products = {
        for (final row in await db.query('products'))
          row['id']: ProductMapper.fromMap(row),
      };
      final cart = container.read(cartProvider.notifier)
        ..addProduct(products['curry']!)
        ..addProduct(products['curry']!)
        ..addProduct(products['cola']!);
      expect(container.read(cartProvider).first.quantity, 2);
      cart.setNote('curry', 'no onion');
      expect(active.hasUnsent(container.read(cartProvider)), isTrue);

      final sale = await container
          .read(checkoutViewModelProvider.notifier)
          .recordSale(container.read(cartProvider), PaymentMethod.cash);
      expect(sale.subtotalCents, 2 * 24000 + 4000);
      expect(container.read(activeOrderProvider), isNull);

      final closed = (await db.query('orders')).single;
      expect(closed['status'], 'billed');
      expect(closed['sale_id'], sale.id);
      final tickets = await service.kitchenTickets();
      expect(
        tickets.single.lines
            .firstWhere((l) => l.productName == 'Paneer curry')
            .notes,
        'no onion',
      );
      final curry = (await db.query('products', where: "id = 'curry'")).single;
      expect(curry['stock_quantity'], -2);
    });

    test('a saved order comes back into the cart', () async {
      final container = await createTestContainer(database: database);
      addTearDown(container.dispose);
      final order = await service.create(type: OrderType.delivery);
      await service.saveLines(order.id, [
        _line('naan', 'Butter naan', 5500, 3, 'crispy'),
      ]);
      await container
          .read(activeOrderProvider.notifier)
          .open((await service.order(order.id))!);
      final cart = container.read(cartProvider);
      expect(cart.single.quantity, 3);
      expect(cart.single.note, 'crispy');
      // The order keeps its price even if the menu changed.
      expect(cart.single.product.priceCents, 5500);
      expect(
        container.read(activeOrderProvider.notifier).hasUnsent(cart),
        isTrue,
      );
    });
  });

  group('sync', () {
    test('a phone order reaches the PC and comes back to every till', () async {
      final pc = createTestDatabase();
      addTearDown(pc.close);
      await _menu(pc);

      SyncOutbox.enabled = true;
      SyncOutbox.invoicePrefix = 'M1-';
      final order = await service.create(type: OrderType.takeaway);
      final kots = await service.sendToKitchen(
        order.id,
        drafts: [_line('curry', 'Paneer curry', 24000, 1)],
      );
      await service.setKotStatus(kots.single.id, KotStatus.ready);
      SyncOutbox.enabled = false;

      final phoneDb = await database.database;
      final changes = [
        for (final row in await phoneDb.query('sync_outbox', orderBy: 'seq'))
          SyncChange.decode(row['payload_json'] as String),
      ];
      final ingest = SyncIngestService(database: pc);
      final results = await ingest.applyAll(changes, deviceId: 'phone-1');
      expect(
        results.map((r) => r.status),
        everyElement(IngestStatus.applied),
        reason: results.map((r) => r.error).join(', '),
      );

      final pcDb = await pc.database;
      final pcOrder = (await pcDb.query('orders')).single;
      expect(pcOrder['order_number'], 'M1-1');
      expect(pcOrder['device_id'], 'phone-1');
      final pcKot = (await pcDb.query('kots')).single;
      expect(pcKot['status'], 'ready');

      // The kitchen on the PC has served it; a late "preparing" from a phone
      // does not move it back.
      await OrderService(database: pc)
          .setKotStatus(kots.single.id, KotStatus.served);
      final late = SyncChange(
        id: 'late',
        kind: 'kitchen',
        createdAt: DateTime.now(),
        sets: [
          SyncSet('kots', kots.single.id, {'status': 'preparing'}),
        ],
      );
      expect(
        (await ingest.apply(late, deviceId: 'phone-1')).status,
        IngestStatus.applied,
      );
      expect((await pcDb.query('kots')).single['status'], 'served');

      // Everyone gets the order, its lines and tickets back down.
      final pull = await SyncCatalog.changesSince(pcDb, 0);
      expect(pull.tables['orders'], hasLength(1));
      expect(pull.tables['order_items'], hasLength(1));
      expect(pull.tables['kots'], hasLength(1));
      expect(pull.tables['kot_items'], hasLength(1));

      // A second phone applies it.
      final other = createTestDatabase();
      addTearDown(other.close);
      await _menu(other);
      final otherDb = await other.database;
      await otherDb.transaction((txn) => SyncCatalog.apply(txn, pull));
      final otherOrders = await OrderService(database: other).openOrders();
      expect(otherOrders.single.lines.single.productName, 'Paneer curry');
    });

    test('a first pull only carries recent orders', () async {
      final db = await database.database;
      final old = DateTime.now().subtract(const Duration(days: 5));
      final oldService = OrderService(database: database, clock: () => old);
      await oldService.create(type: OrderType.takeaway);
      await service.create(type: OrderType.takeaway);
      expect(await db.query('orders'), hasLength(2));
      final first = await SyncCatalog.changesSince(db, 0);
      expect(first.tables['orders'], hasLength(1));
    });
  });
}
