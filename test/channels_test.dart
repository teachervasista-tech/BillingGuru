import 'dart:convert';

import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/sync/sync_catalog.dart';
import 'package:billing_guru/core/tax/gst.dart';
import 'package:billing_guru/features/cart/presentation/view_models/bill_totals_provider.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/channels/connectors/channel_connector.dart';
import 'package:billing_guru/features/channels/connectors/urbanpiper_connector.dart';
import 'package:billing_guru/features/channels/data/channel_inbox.dart';
import 'package:billing_guru/features/channels/data/channel_service.dart';
import 'package:billing_guru/features/channels/data/payout_service.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/presentation/view_models/checkout_view_model.dart';
import 'package:billing_guru/features/orders/data/order_service.dart';
import 'package:billing_guru/features/orders/domain/restaurant.dart';
import 'package:billing_guru/features/orders/presentation/order_providers.dart';
import 'package:billing_guru/features/products/data/models/product_mapper.dart';
import 'package:billing_guru/features/products/data/product_category_service.dart';
import 'package:billing_guru/features/reports/data/services/gstr1_service.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers/test_container.dart';

final _shopGstin = '29ABCDE1234F1Z${Gstin.checkDigit('29ABCDE1234F1Z')}';

Future<void> _menu(AppDatabase database) async {
  final db = await database.database;
  await ProductCategoryService.ensure(db, 'Mains');
  for (final (id, code, name, price) in [
    ('biryani', 'BIR', 'Veg biryani', 20000),
    ('naan', 'NAN', 'Butter naan', 5000),
  ]) {
    await db.insert('products', {
      'id': id,
      'short_code': code,
      'name': name,
      'category': 'Mains',
      'price_cents': price,
      'tax_rate': 0,
      'gst_rate_bp': 500,
      'hsn_sac': '996331',
      'price_includes_tax': 1,
      'stock_quantity': 0,
      'track_stock': 0,
    });
  }
}

/// Records what was asked of it.
class _FakeConnector implements ChannelConnector {
  final calls = <String>[];

  @override
  String get name => 'Fake';

  @override
  Future<List<ExternalOrder>> fetchNewOrders() async => const [];

  @override
  Future<void> acceptOrder(ExternalOrder order, {int prepMinutes = 20}) async =>
      calls.add('accept ${order.upstreamId} $prepMinutes');

  @override
  Future<void> rejectOrder(String upstreamId, String reason) async =>
      calls.add('reject $upstreamId $reason');

  @override
  Future<void> markReady(String upstreamId) async =>
      calls.add('ready $upstreamId');

  @override
  Future<void> setItemAvailability(Map<String, bool> byMerchantRef) async {}
}

void main() {
  late AppDatabase database;
  late ChannelService channels;

  setUp(() async {
    database = createTestDatabase();
    channels = ChannelService(database: database);
    await _menu(database);
  });
  tearDown(() => database.close());

  test('Zomato and Swiggy are there; payout maths', () async {
    final list = await channels.channels();
    expect(list.map((c) => c.id), ['zomato', 'swiggy']);
    expect(list.first.ecoPaysGst, isTrue);

    final zomato = list.first.copyWith(commissionBp: 2500, feeCents: 500);
    final estimate = zomato.estimate(40000);
    expect(estimate.commissionCents, 10000);
    // 18% GST on commission + fee.
    expect(estimate.feeGstCents, 1890);
    // 0.1% TDS.
    expect(estimate.tdsCents, 40);
    expect(estimate.netCents, 40000 - 10000 - 500 - 1890 - 40);
  });

  test('app prices, availability and the menu file', () async {
    await channels.setPrice('zomato', 'biryani', priceCents: 23000);
    await channels.setPrice('zomato', 'naan', available: false);
    final rows = await channels.menuRows('zomato');
    expect(rows.first, ChannelService.menuHeader);
    final byCode = {for (final r in rows.skip(1)) r.first: r};
    expect(byCode['BIR'], [
      'BIR',
      'Veg biryani',
      'Mains',
      '230.00',
      '5%',
      '996331',
      'Yes',
    ]);
    expect(byCode['NAN']!.last, 'No');
    // Back to the shop price and available: the row goes.
    await channels.setPrice('zomato', 'naan');
    expect((await channels.prices('zomato')).keys, ['biryani']);
  });

  group('billing an online order', () {
    Future<void> billOnline({required bool gst}) async {
      final container = await createTestContainer(
        database: database,
        user: testAdmin,
        storedSettings: gst
            ? GstSettings(
                enabled: true,
                gstin: _shopGstin,
                invoicePrefix: 'KP',
              ).toStore()
            : null,
      );
      addTearDown(container.dispose);
      await channels.setPrice('zomato', 'biryani', priceCents: 23000);
      final zomato = (await channels.channel('zomato'))!;
      await container
          .read(activeOrderProvider.notifier)
          .start(
            type: OrderType.online,
            channel: zomato,
            externalOrderId: '5821',
          );
      expect(container.read(activeOrderProvider)!.label, 'Zomato #5821');
      final db = await database.database;
      final biryani = ProductMapper.fromMap(
        (await db.query('products', where: "id = 'biryani'")).single,
      );
      container.read(cartProvider.notifier)
        ..addProduct(biryani)
        ..addProduct(biryani);
      // The app price, and no tax: Zomato pays the GST.
      expect(container.read(cartProvider).single.product.priceCents, 23000);
      final totals = container.read(billTotalsProvider);
      expect(totals.taxCents, 0);
      expect(totals.totalCents, 46000);

      final sale = await container
          .read(checkoutViewModelProvider.notifier)
          .recordSale(container.read(cartProvider), PaymentMethod.cash);
      expect(sale.paymentMethod, PaymentMethod.online);
      expect(container.read(billChannelProvider), isNull);

      final row = (await db.query('sales')).single;
      expect(row['channel_id'], 'zomato');
      expect(row['external_order_id'], '5821');
      expect(row['eco_pays_gst'], 1);
      expect(row['tax_cents'], 0);
      final payment = (await db.query('sale_payments')).single;
      expect(payment['method'], 'online');
      expect(payment['reference'], '5821');
      expect(payment['option_name'], 'Zomato');
      final order = (await db.query('orders')).single;
      expect(order['status'], 'billed');
      // Reprints from sales history know the app.
      final summary = (await SalesLocalService(
        database: database,
      ).getSales()).single;
      expect(summary.channel!.channel.name, 'Zomato');
      expect(summary.channel!.externalOrderId, '5821');
    }

    test('without GST billing', () => billOnline(gst: false));

    test('GST bill goes to GSTR-1 table 14, not B2CS', () async {
      await billOnline(gst: true);
      final report = await Gstr1Service(database: database)
          .build(DateTime.now());
      expect(report.b2cs, isEmpty);
      expect(report.eco, [
        [
          Gstr1Report.ecoNature,
          '',
          'Zomato',
          '460.00',
          '0.00',
          '0.00',
          '0.00',
          '0.00',
        ],
      ]);
      expect(report.totals.ecoTaxableCents, 46000);
      expect(report.totals.taxCents, 0);
      expect(report.hsnB2c.single[6], '460.00');
    });
  });

  test(
    'payouts: paid, paid less, not paid, and payouts without a bill',
    () async {
      final zomato = (await channels.channel('zomato'))!;
      await channels.saveChannel(zomato.copyWith(commissionBp: 2000));
      final db = await database.database;
      final day = DateTime(2026, 11, 2, 13);
      Future<void> sale(String id, String orderNo, int food) async {
        await db.insert('sales', {
          'id': id,
          'invoice_number': 'INV-$id',
          'subtotal_cents': food,
          'discount_cents': 0,
          'tax_cents': 0,
          'total_cents': food,
          'payment_method': 'online',
          'created_at': day.toIso8601String(),
          'sync_status': 'pending',
          'channel_id': 'zomato',
          'external_order_id': orderNo,
          'eco_pays_gst': 1,
        });
      }

      // Expected net of 500.00: 500 - 100 commission - 18 GST - 0.50 TDS.
      await sale('a', '1001', 50000);
      await sale('b', '1002', 50000);
      await sale('c', '1003', 50000);

      final rows = [
        ['Payout report Nov'],
        ['Order ID', 'Order value', 'Net Payout', 'Payout Date', 'UTR'],
        ['1001', '500', '381.50', '09/11/2026', 'UTR1'],
        ['1002', '500', '350.00', '09/11/2026', 'UTR1'],
        ['9999', '200', '150.00', '09/11/2026', 'UTR1'],
        ['', '', '', '', ''],
      ];
      final mapping = PayoutMapping.guess(rows);
      expect(mapping.headerRow, 1);
      expect(mapping.orderId, 0);
      expect(mapping.net, 2);
      expect(mapping.gross, 1);
      expect(mapping.reference, 4);
      final parsed = PayoutService.parse(rows, mapping);
      expect(parsed, hasLength(3));

      final payouts = PayoutService(database: database);
      var result = await payouts.importPayouts('zomato', parsed);
      expect(result.added, 3);
      result = await payouts.importPayouts('zomato', parsed);
      expect(result.duplicates, 3);

      final report = await payouts.report(
        from: DateTime(2026, 11),
        to: DateTime(2026, 12),
        now: DateTime(2026, 11, 20),
      );
      final byOrder = {for (final r in report.rows) r.externalOrderId: r};
      expect(byOrder['1001']!.expected.netCents, 38150);
      expect(byOrder['1001']!.status, PayoutStatus.paid);
      expect(byOrder['1002']!.status, PayoutStatus.short);
      expect(byOrder['1002']!.differenceCents, 35000 - 38150);
      expect(byOrder['1003']!.status, PayoutStatus.overdue);
      expect(report.overdueCents, 38150);
      expect(report.unmatched.single.externalOrderId, '9999');

      final early = await payouts.report(
        from: DateTime(2026, 11),
        to: DateTime(2026, 12),
        now: DateTime(2026, 11, 5),
      );
      expect(
        early.rows.firstWhere((r) => r.externalOrderId == '1003').status,
        PayoutStatus.due,
      );
    },
  );

  group('connector orders', () {
    ExternalOrder incoming({String id = 'up-1'}) => ExternalOrder(
      channelId: 'swiggy',
      externalOrderId: 'SW-77',
      upstreamId: id,
      placedAt: DateTime.now(),
      customerName: 'Ravi',
      instructions: 'Less spicy',
      lines: const [
        ExternalOrderLine(
          merchantRef: 'BIR',
          name: 'Veg Biryani',
          quantity: 1,
          unitPriceCents: 24000,
        ),
        ExternalOrderLine(
          merchantRef: 'BIR',
          name: 'Veg Biryani',
          quantity: 1,
          unitPriceCents: 24000,
          notes: 'no raita',
        ),
        ExternalOrderLine(
          merchantRef: 'XYZ',
          name: 'Mystery dish',
          quantity: 2,
          unitPriceCents: 1000,
        ),
      ],
    );

    test('arrive, wait, and go to the kitchen when accepted', () async {
      final orders = OrderService(database: database);
      final inbox = ChannelInbox(database: database, orders: orders);
      final order = (await inbox.ingest(incoming()))!;
      expect(await inbox.ingest(incoming()), isNull, reason: 'duplicate');

      expect(order.type, OrderType.online);
      expect(order.channelStatus, ChannelOrderStatus.incoming);
      expect(order.label, 'Swiggy #SW-77 · Ravi');
      expect(order.lines.single.quantity, 2);
      expect(order.lines.single.unitPriceCents, 24000);
      expect(order.lines.single.notes, 'no raita');
      expect(order.notes, contains('Less spicy'));
      expect(order.notes, contains('Mystery dish (XYZ)'));

      final connector = _FakeConnector();
      final kots = await inbox.accept(order, connector, prepMinutes: 15);
      expect(connector.calls, ['accept up-1 15']);
      expect(kots.single.lines.single.quantity, 2);
      final accepted = (await orders.order(order.id))!;
      expect(accepted.channelStatus, ChannelOrderStatus.accepted);

      await inbox.markReady(accepted, connector);
      expect(connector.calls.last, 'ready up-1');
    });

    test('rejected orders are cancelled', () async {
      final orders = OrderService(database: database);
      final inbox = ChannelInbox(database: database, orders: orders);
      final order = (await inbox.ingest(incoming(id: 'up-2')))!;
      final connector = _FakeConnector();
      await inbox.reject(order, connector, 'Kitchen is too busy');
      expect(connector.calls, ['reject up-2 Kitchen is too busy']);
      final row = (await orders.order(order.id))!;
      expect(row.status, OrderStatus.cancelled);
      expect(row.channelStatus, ChannelOrderStatus.rejected);
    });

    test('UrbanPiper payloads and status calls', () async {
      final payload = {
        'order': {
          'details': {
            'id': 123456,
            'ext_platforms': [
              {'name': 'zomato', 'id': '5821'},
            ],
            'order_total': 480.0,
            'instructions': 'Ring the bell',
            'created': 1764900000000,
          },
          'items': [
            {
              'merchant_id': 'BIR',
              'title': 'Veg Biryani',
              'quantity': 2,
              'price': 230.0,
            },
          ],
        },
        'customer': {'name': 'Asha'},
      };
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode([
              payload,
              {'not': 'an order'},
            ]),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      final connector = UrbanPiperConnector(
        const ConnectorSettings(
          provider: 'urbanpiper',
          feedUrl: 'https://relay.example/orders',
          apiUser: 'shop',
          apiKey: 'secret',
        ),
        client: client,
      );
      final orders = await connector.fetchNewOrders();
      final order = orders.single;
      expect(order.channelId, 'zomato');
      expect(order.externalOrderId, '5821');
      expect(order.upstreamId, '123456');
      expect(order.customerName, 'Asha');
      expect(order.totalCents, 48000);
      expect(order.lines.single.unitPriceCents, 23000);
      expect(requests.first.headers['Authorization'], 'apikey shop:secret');

      await connector.acceptOrder(order);
      expect(requests.last.method, 'PUT');
      expect(requests.last.url.path, '/external/api/v1/orders/123456/status/');
      expect(jsonDecode(requests.last.body)['new_status'], 'Acknowledged');
    });
  });

  test('apps and app prices sync down to phones', () async {
    await channels.setPrice('swiggy', 'naan', priceCents: 5500);
    final pcDb = await database.database;
    final pull = await SyncCatalog.changesSince(pcDb, 0);
    expect(pull.tables['sales_channels'], hasLength(2));
    expect(pull.tables['channel_prices'], hasLength(1));

    final phone = createTestDatabase();
    addTearDown(phone.close);
    await _menu(phone);
    final phoneDb = await phone.database;
    await phoneDb.transaction((txn) => SyncCatalog.apply(txn, pull));
    expect(
      (await ChannelService(
        database: phone,
      ).prices('swiggy'))['naan']!.priceCents,
      5500,
    );

    await channels.setPrice('swiggy', 'naan');
    final next = await SyncCatalog.changesSince(pcDb, pull.rev);
    await phoneDb.transaction((txn) => SyncCatalog.apply(txn, next));
    expect(await ChannelService(database: phone).prices('swiggy'), isEmpty);
  });

  test('connector settings stay off until complete', () async {
    expect((await ConnectorSettings.load(database)).enabled, isFalse);
    await const ConnectorSettings(
      provider: 'urbanpiper',
      feedUrl: 'https://relay.example/orders',
      apiUser: 'shop',
      apiKey: 'secret',
      prepMinutes: 25,
    ).save(database);
    final loaded = await ConnectorSettings.load(database);
    expect(loaded.enabled, isTrue);
    expect(loaded.prepMinutes, 25);
    // Not a shared (synced) setting.
    expect(isSharedSetting('channels.connector.api_key'), isFalse);
  });
}
