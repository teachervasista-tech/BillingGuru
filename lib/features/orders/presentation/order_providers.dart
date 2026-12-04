import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_platform.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/printing/receipt_paper_size.dart';
import '../../../core/printing/receipt_printer_dialog.dart';
import '../../../core/sync/sync_providers.dart';
import '../../cart/domain/cart_item.dart';
import '../../cart/presentation/view_models/cart_view_model.dart';
import '../../channels/data/channel_service.dart';
import '../../channels/domain/sales_channel.dart';
import '../../products/data/models/product.dart';
import '../../products/data/models/product_mapper.dart';
import '../data/order_service.dart';
import '../domain/restaurant.dart';

final orderServiceProvider = Provider<OrderService>(
  (ref) => OrderService(database: ref.watch(appDatabaseProvider)),
);

final openOrdersProvider = FutureProvider.autoDispose<List<RestaurantOrder>>(
  (ref) => ref.watch(orderServiceProvider).openOrders(),
);

final diningTablesProvider = FutureProvider.autoDispose<List<DiningTable>>(
  (ref) => ref.watch(orderServiceProvider).tables(),
);

final kitchenStationsProvider =
    FutureProvider.autoDispose<List<KitchenStation>>(
      (ref) => ref.watch(orderServiceProvider).stations(),
    );

final categoryStationsProvider =
    FutureProvider.autoDispose<Map<String, String?>>(
      (ref) => ref.watch(orderServiceProvider).categoryStations(),
    );

/// Kitchen screen tickets; null = every station.
final kitchenTicketsProvider = FutureProvider.autoDispose
    .family<List<Kot>, String?>(
      (ref, stationId) =>
          ref.watch(orderServiceProvider).kitchenTickets(stationId: stationId),
    );

/// The restaurant order the PoS cart is working on, if any.
final activeOrderProvider =
    NotifierProvider<ActiveOrderNotifier, RestaurantOrder?>(
      ActiveOrderNotifier.new,
    );

class ActiveOrderNotifier extends Notifier<RestaurantOrder?> {
  @override
  RestaurantOrder? build() => null;

  OrderService get _service => ref.read(orderServiceProvider);

  /// Online orders: the app's prices and GST rule apply to the bill.
  Future<void> _setChannel(RestaurantOrder order) async {
    final channelId = order.channelId;
    ref
        .read(billChannelProvider.notifier)
        .set(
          channelId == null
              ? null
              : await ChannelService(database: ref.read(appDatabaseProvider))
                    .billChannel(
                      channelId,
                      externalOrderId: order.externalOrderId,
                    ),
        );
  }

  /// Puts [order] in the PoS cart.
  Future<void> open(RestaurantOrder order) async {
    await _setChannel(order);
    final db = await ref.read(appDatabaseProvider).database;
    final ids = [for (final line in order.lines) line.productId];
    final products = <String, Product>{};
    if (ids.isNotEmpty) {
      final rows = await db.query(
        'products',
        where: 'id IN (${List.filled(ids.length, '?').join(',')})',
        whereArgs: ids,
      );
      for (final row in rows) {
        final product = ProductMapper.fromMap(row);
        products[product.id] = product;
      }
    }
    ref.read(cartProvider.notifier).replaceAll([
      for (final line in order.lines)
        if (line.quantity > 0)
          CartItem(
            // The order keeps the price it was taken at.
            product:
                (products[line.productId] ??
                        Product(
                          id: line.productId,
                          shortCode: '',
                          barcode: '',
                          name: line.productName,
                          category: '',
                          priceCents: line.unitPriceCents,
                          taxRate: 0,
                          stockQuantity: 0,
                          trackStock: false,
                        ))
                    .copyWith(priceCents: line.unitPriceCents),
            quantity: line.quantity,
            note: line.notes,
          ),
    ]);
    state = order;
  }

  /// Starts a new order and puts it in the (empty) cart.
  Future<RestaurantOrder> start({
    required OrderType type,
    DiningTable? table,
    String? customerName,
    int covers = 0,
    String? userId,
    SalesChannel? channel,
    String? externalOrderId,
  }) async {
    final order = await _service.create(
      type: type,
      table: table,
      customerName: customerName,
      covers: covers,
      userId: userId,
      channel: channel,
      externalOrderId: externalOrderId,
      channelStatus: channel == null ? null : ChannelOrderStatus.accepted,
    );
    await _setChannel(order);
    ref.read(cartProvider.notifier).clear();
    state = order;
    _changed();
    return order;
  }

  static List<OrderLineDraft> draftsOf(List<CartItem> cart) => [
    for (final item in cart)
      OrderLineDraft(
        productId: item.product.id,
        productName: item.product.name,
        unitPriceCents: item.product.priceCents,
        quantity: item.quantity,
        notes: item.note,
      ),
  ];

  /// True when the cart differs from what the kitchen has been sent.
  bool hasUnsent(List<CartItem> cart) {
    final order = state;
    if (order == null) return false;
    final sent = {for (final l in order.lines) l.productId: l};
    for (final item in cart) {
      final line = sent[item.product.id];
      if (line == null || line.sentQuantity != item.quantity) return true;
    }
    final inCart = {for (final item in cart) item.product.id};
    return order.lines.any(
      (l) => l.sentQuantity > 0 && !inCart.contains(l.productId),
    );
  }

  /// Saves the cart on the order and leaves it (nothing sent).
  Future<void> saveAndLeave() async {
    final order = state;
    if (order == null) return;
    await _service.saveLines(order.id, draftsOf(ref.read(cartProvider)));
    _leave();
  }

  /// Saves the cart, makes kitchen tickets for the changes and leaves the
  /// order. Returns the tickets (already sent to station printers).
  Future<List<Kot>> sendAndLeave() async {
    final order = state;
    if (order == null) return const [];
    final kots = await _service.sendToKitchen(
      order.id,
      drafts: draftsOf(ref.read(cartProvider)),
    );
    _leave();
    unawaited(_print(kots));
    return kots;
  }

  /// Called by checkout once the bill is saved.
  Future<void> billed(List<CartItem> cart, String saleId) async {
    final order = state;
    if (order == null) return;
    final kots = await _service.closeWithSale(
      order.id,
      drafts: draftsOf(cart),
      saleId: saleId,
    );
    state = null;
    ref.read(billChannelProvider.notifier).set(null);
    _changed();
    unawaited(_print(kots));
  }

  Future<void> cancelOrder() async {
    final order = state;
    if (order == null) return;
    final kots = await _service.cancel(order.id);
    _leave();
    unawaited(_print(kots));
  }

  /// Leaves the order without saving the cart.
  void _leave() {
    state = null;
    ref.read(billChannelProvider.notifier).set(null);
    ref.read(cartProvider.notifier).clear();
    _changed();
  }

  void discard() => _leave();

  Future<void> _print(List<Kot> kots) async {
    if (!await hasTicketPrinters(_service, kots) || !ref.mounted) return;
    await printKitchenTickets(
      _service,
      ref.read(receiptPaperSizeProvider),
      kots,
    );
  }

  void _changed() {
    ref.invalidate(openOrdersProvider);
    ref.invalidate(kitchenTicketsProvider);
  }
}

/// Whether any of [kots] goes to a station with a printer (on a PC).
Future<bool> hasTicketPrinters(OrderService service, List<Kot> kots) async {
  if (kots.isEmpty || !AppPlatform.isDesktop) return false;
  final printers = {
    for (final s in await service.stations())
      if (s.printerName != null) s.id,
  };
  return kots.any((k) => printers.contains(k.stationId));
}

/// Prints each ticket on its station's printer. Tickets of stations
/// without a printer (or when printing fails) are only on the kitchen
/// screen. Returns how many were printed.
Future<int> printKitchenTickets(
  OrderService service,
  ReceiptPaperSize paper,
  List<Kot> kots,
) async {
  if (kots.isEmpty || !AppPlatform.isDesktop) return 0;
  final stations = {for (final s in await service.stations()) s.id: s};
  var printed = 0;
  for (final kot in kots) {
    final printer = stations[kot.stationId]?.printerName;
    if (printer == null) continue;
    final ok = await printTextDirect(
      printer,
      formatKot(kot, width: paper.columns),
      paperSize: paper,
      jobName: 'KOT ${kot.kotNumber}',
    );
    if (ok) printed++;
  }
  return printed;
}

/// Makes a paired phone sync every few seconds until the returned function
/// is called (while an order or kitchen screen is open).
void Function() holdFastSync(WidgetRef ref) {
  if (!AppPlatform.isMobile) return () {};
  return ref.read(syncClientProvider).holdFast();
}
