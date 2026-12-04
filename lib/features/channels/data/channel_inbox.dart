import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../orders/data/order_service.dart';
import '../../orders/domain/restaurant.dart';
import '../connectors/channel_connector.dart';
import 'channel_service.dart';

/// Turns orders arriving from a connector into restaurant orders: they wait
/// for the cashier to accept them, then go to the kitchen like any other.
class ChannelInbox {
  ChannelInbox({required this.database, required this.orders})
    : channels = ChannelService(database: database);

  final AppDatabase database;
  final OrderService orders;
  final ChannelService channels;

  /// Adds [incoming] as a new online order; null when it is already here.
  /// Dishes are found by their item code (short code) or id; others are
  /// listed in the order notes.
  Future<RestaurantOrder?> ingest(ExternalOrder incoming) async {
    final db = await database.database;
    final existing = await db.query(
      'orders',
      columns: ['id'],
      where: 'channel_id = ? AND external_order_id = ?',
      whereArgs: [incoming.channelId, incoming.externalOrderId],
      limit: 1,
    );
    if (existing.isNotEmpty) return null;

    final channel = await channels.ensureChannel(incoming.channelId);
    final refs = {for (final l in incoming.lines) l.merchantRef};
    final products = <String, Map<String, Object?>>{};
    if (refs.isNotEmpty) {
      final marks = List.filled(refs.length, '?').join(',');
      for (final row in await db.rawQuery(
        '''
        SELECT id, short_code, name FROM products
        WHERE is_active = 1 AND (short_code IN ($marks) OR id IN ($marks))
        ''',
        [...refs, ...refs],
      )) {
        products[row.stringOf('short_code')] = row;
        products[row.stringOf('id')] = row;
      }
    }

    final drafts = <String, OrderLineDraft>{};
    final unknown = <String>[];
    for (final line in incoming.lines) {
      final product = products[line.merchantRef];
      if (product == null) {
        unknown.add('${line.quantity} x ${line.name} (${line.merchantRef})');
        continue;
      }
      final id = product.stringOf('id');
      final before = drafts[id];
      drafts[id] = OrderLineDraft(
        productId: id,
        productName: product.stringOf('name'),
        unitPriceCents: line.unitPriceCents,
        quantity: (before?.quantity ?? 0) + line.quantity,
        notes: [?before?.notes, ?line.notes].join('; ').trim().isEmpty
            ? null
            : [?before?.notes, ?line.notes].join('; '),
      );
    }

    final notes = [
      ?incoming.instructions,
      if (unknown.isNotEmpty) 'Not on the menu here: ${unknown.join(', ')}',
    ].join('\n');
    final order = await orders.create(
      type: OrderType.online,
      customerName: incoming.customerName,
      channel: channel,
      externalOrderId: incoming.externalOrderId,
      upstreamId: incoming.upstreamId,
      channelStatus: ChannelOrderStatus.incoming,
      notes: notes.isEmpty ? null : notes,
    );
    if (drafts.isNotEmpty) {
      await orders.saveLines(order.id, drafts.values.toList());
    }
    return orders.order(order.id);
  }

  /// Accepts the order on the app and sends it to the kitchen.
  Future<List<Kot>> accept(
    RestaurantOrder order,
    ChannelConnector? connector, {
    int prepMinutes = 20,
  }) async {
    if (connector != null && order.upstreamId != null) {
      await connector.acceptOrder(
        ExternalOrder(
          channelId: order.channelId ?? '',
          externalOrderId: order.externalOrderId ?? '',
          upstreamId: order.upstreamId!,
          placedAt: order.createdAt,
          lines: const [],
        ),
        prepMinutes: prepMinutes,
      );
    }
    await orders.setChannelStatus(order.id, ChannelOrderStatus.accepted);
    return orders.sendToKitchen(
      order.id,
      drafts: [
        for (final line in order.lines)
          if (line.quantity > 0)
            OrderLineDraft(
              productId: line.productId,
              productName: line.productName,
              unitPriceCents: line.unitPriceCents,
              quantity: line.quantity,
              notes: line.notes,
            ),
      ],
    );
  }

  /// Rejects the order on the app and cancels it here.
  Future<void> reject(
    RestaurantOrder order,
    ChannelConnector? connector,
    String reason,
  ) async {
    if (connector != null && order.upstreamId != null) {
      await connector.rejectOrder(order.upstreamId!, reason);
    }
    await orders.setChannelStatus(order.id, ChannelOrderStatus.rejected);
    await orders.cancel(order.id);
  }

  /// Tells the app the food is ready for the rider.
  Future<void> markReady(
    RestaurantOrder order,
    ChannelConnector? connector,
  ) async {
    if (connector != null && order.upstreamId != null) {
      await connector.markReady(order.upstreamId!);
    }
    await orders.setChannelStatus(order.id, ChannelOrderStatus.ready);
  }
}
