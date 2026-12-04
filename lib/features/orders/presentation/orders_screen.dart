import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/navigation/app_navigation_shell.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/printing/receipt_paper_size.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../cart/presentation/view_models/cart_view_model.dart';
import '../../channels/presentation/channel_providers.dart';
import '../../channels/presentation/online_order_widgets.dart';
import '../domain/restaurant.dart';
import 'order_providers.dart';

/// Tables and open takeaway / delivery orders. Tap a table or an order to
/// work on it in the PoS.
class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> {
  Timer? _refresh;
  void Function()? _releaseSync;

  @override
  void initState() {
    super.initState();
    // Orders taken on other tills arrive through sync.
    _refresh = Timer.periodic(const Duration(seconds: 4), (_) {
      ref.invalidate(openOrdersProvider);
    });
    _releaseSync = holdFastSync(ref);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _releaseSync?.call();
    super.dispose();
  }

  String _money(int cents) => CurrencyFormatter.formatCents(
    cents,
    currency: ref.read(currencyProvider),
  );

  /// The PoS cart holds something that is not saved on an order.
  Future<bool> _cartMayBeReplaced() async {
    final cart = ref.read(cartProvider);
    final active = ref.read(activeOrderProvider);
    if (cart.isEmpty && active == null) return true;
    final what = active == null
        ? 'The PoS cart has items that are not on an order.'
        : '${active.label} is open in the PoS with changes that may not '
              'be saved.';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave the current cart?'),
        content: Text('$what They will be discarded.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok == true) ref.read(activeOrderProvider.notifier).discard();
    return ok == true;
  }

  Future<void> _openOrder(RestaurantOrder order) async {
    if (ref.read(activeOrderProvider)?.id != order.id &&
        !await _cartMayBeReplaced()) {
      return;
    }
    final fresh = await ref.read(orderServiceProvider).order(order.id);
    if (fresh == null || fresh.status != OrderStatus.open) {
      ref.invalidate(openOrdersProvider);
      return;
    }
    await ref.read(activeOrderProvider.notifier).open(fresh);
    if (mounted) context.go('/pos');
  }

  Future<void> _newOrder(OrderType type, {DiningTable? table}) async {
    if (!await _cartMayBeReplaced()) return;
    String? customer;
    if (type != OrderType.dineIn) {
      if (!mounted) return;
      customer = await _askName(type);
      if (customer == null) return;
    }
    // Someone may have opened this table on another till meanwhile.
    if (table != null) {
      final existing = await ref
          .read(orderServiceProvider)
          .openOrderForTable(table.id);
      if (existing != null) {
        await _openOrder(existing);
        return;
      }
    }
    await ref
        .read(activeOrderProvider.notifier)
        .start(
          type: type,
          table: table,
          customerName: customer,
          userId: ref.read(currentUserProvider)?.id,
        );
    if (mounted) context.go('/pos');
  }

  Future<void> _newOnlineOrder() async {
    if (!await _cartMayBeReplaced()) return;
    final channels = await ref
        .read(channelServiceProvider)
        .channels(activeOnly: true);
    if (!mounted || channels.isEmpty) return;
    final choice = await showNewOnlineOrderDialog(context, channels);
    if (choice == null) return;
    await ref
        .read(activeOrderProvider.notifier)
        .start(
          type: OrderType.online,
          customerName: choice.customer,
          channel: choice.channel,
          externalOrderId: choice.orderNumber,
          userId: ref.read(currentUserProvider)?.id,
        );
    if (mounted) context.go('/pos');
  }

  Future<String?> _askName(OrderType type) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('New ${type.label.toLowerCase()} order'),
        content: TextField(
          key: const Key('orderCustomerField'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Customer name or phone (optional)',
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('startOrderButton'),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Start order'),
          ),
        ],
      ),
    );
  }

  Future<void> _orderMenu(RestaurantOrder order, String action) async {
    final service = ref.read(orderServiceProvider);
    switch (action) {
      case 'move':
        final tables = await ref.read(diningTablesProvider.future);
        final busy = {
          for (final o in await ref.read(openOrdersProvider.future)) ?o.tableId,
        };
        if (!mounted) return;
        final target = await showDialog<DiningTable>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text('Move ${order.label} to'),
            children: [
              for (final t in tables)
                if (!busy.contains(t.id))
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, t),
                    child: Text(
                      t.area.isEmpty ? t.name : '${t.name} · ${t.area}',
                    ),
                  ),
            ],
          ),
        );
        if (target == null) return;
        await service.moveToTable(order.id, target);
      case 'ready':
        await ref
            .read(channelInboxProvider)
            .markReady(order, ref.read(channelConnectorProvider));
      case 'cancel':
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Cancel ${order.label}?'),
            content: const Text(
              'The kitchen gets a cancellation ticket for anything already '
              'sent.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Cancel order'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        if (ref.read(activeOrderProvider)?.id == order.id) {
          ref.read(activeOrderProvider.notifier).discard();
        }
        final kots = await service.cancel(order.id);
        unawaited(
          printKitchenTickets(
            service,
            ref.read(receiptPaperSizeProvider),
            kots,
          ),
        );
    }
    ref.invalidate(openOrdersProvider);
    ref.invalidate(kitchenTicketsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final orders = ref.watch(openOrdersProvider).value;
    final tables = ref.watch(diningTablesProvider).value ?? const [];
    final byTable = {
      for (final o in orders ?? const <RestaurantOrder>[])
        if (o.tableId != null) o.tableId!: o,
    };
    final others = [
      for (final o in orders ?? const <RestaurantOrder>[])
        if (o.tableId == null && o.channelStatus != ChannelOrderStatus.incoming)
          o,
    ];
    final areas = <String, List<DiningTable>>{};
    for (final t in tables) {
      areas.putIfAbsent(t.area, () => []).add(t);
    }

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Orders'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.invalidate(openOrdersProvider);
              ref.invalidate(diningTablesProvider);
            },
          ),
        ],
      ),
      body: orders == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const Key('newTakeawayButton'),
                      onPressed: () => _newOrder(OrderType.takeaway),
                      icon: const Icon(Icons.takeout_dining),
                      label: const Text('New takeaway'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('newDeliveryButton'),
                      onPressed: () => _newOrder(OrderType.delivery),
                      icon: const Icon(Icons.delivery_dining),
                      label: const Text('New delivery'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('newOnlineOrderButton'),
                      onPressed: _newOnlineOrder,
                      icon: const Icon(Icons.phone_iphone),
                      label: const Text('New online order'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const IncomingOrdersPanel(),
                if (tables.isEmpty)
                  Text(
                    'No tables yet. Add them in Settings → Restaurant.',
                    style: theme.textTheme.bodyMedium,
                  ),
                for (final area in areas.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(
                      area.key.isEmpty ? 'Tables' : area.key,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final table in area.value)
                        _TableTile(
                          table: table,
                          order: byTable[table.id],
                          money: _money,
                          onTap: () => byTable[table.id] == null
                              ? _newOrder(OrderType.dineIn, table: table)
                              : _openOrder(byTable[table.id]!),
                          onMenu: byTable[table.id] == null
                              ? null
                              : (action) =>
                                    _orderMenu(byTable[table.id]!, action),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 24),
                Text(
                  'Takeaway, delivery and online',
                  style: theme.textTheme.titleMedium,
                ),
                if (others.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No open takeaway, delivery or online orders.'),
                  ),
                for (final order in others)
                  Card(
                    child: ListTile(
                      key: ValueKey('order-${order.id}'),
                      leading: Icon(switch (order.type) {
                        OrderType.delivery => Icons.delivery_dining,
                        OrderType.online => Icons.phone_iphone,
                        _ => Icons.takeout_dining,
                      }),
                      title: Text(order.label),
                      subtitle: Text(
                        '${order.lines.where((l) => l.quantity > 0).length} '
                        'dish(es) · ${_minutes(order.createdAt)}'
                        '${order.hasUnsent ? ' · not sent to kitchen' : ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_money(order.totalCents)),
                          _OrderMenuButton(
                            onSelected: (action) => _orderMenu(order, action),
                            canMove: !order.isOnline,
                            canMarkReady:
                                order.isOnline &&
                                order.upstreamId != null &&
                                order.channelStatus != ChannelOrderStatus.ready,
                          ),
                        ],
                      ),
                      onTap: () => _openOrder(order),
                    ),
                  ),
              ],
            ),
    );
  }
}

String _minutes(DateTime since) {
  final minutes = DateTime.now().difference(since).inMinutes;
  return minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} h ${minutes % 60} min';
}

class _OrderMenuButton extends StatelessWidget {
  const _OrderMenuButton({
    required this.onSelected,
    this.canMove = true,
    this.canMarkReady = false,
  });

  final void Function(String action) onSelected;
  final bool canMove;

  /// Online orders from a connector: tell the app the food is ready.
  final bool canMarkReady;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Order actions',
    onSelected: onSelected,
    itemBuilder: (_) => [
      if (canMarkReady)
        const PopupMenuItem(
          value: 'ready',
          child: Text('Food ready (tell app)'),
        ),
      if (canMove)
        const PopupMenuItem(value: 'move', child: Text('Move to table')),
      const PopupMenuItem(value: 'cancel', child: Text('Cancel order')),
    ],
  );
}

class _TableTile extends StatelessWidget {
  const _TableTile({
    required this.table,
    required this.order,
    required this.money,
    required this.onTap,
    required this.onMenu,
  });

  final DiningTable table;
  final RestaurantOrder? order;
  final String Function(int cents) money;
  final VoidCallback onTap;
  final void Function(String action)? onMenu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = order != null;
    final color = busy
        ? theme.colorScheme.primaryContainer
        : theme.colorScheme.surfaceContainerHigh;
    final onColor = busy
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurface;
    return SizedBox(
      width: 150,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('table-${table.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          onLongPress: onMenu == null ? null : () => onMenu!('move'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        table.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: onColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        busy ? money(order!.totalCents) : 'Free',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: onColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        busy
                            ? '${_minutes(order!.createdAt)}'
                                  '${order!.hasUnsent ? ' · unsent' : ''}'
                            : '${table.seats} seats',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: busy && order!.hasUnsent
                              ? theme.colorScheme.error
                              : onColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (onMenu != null) _OrderMenuButton(onSelected: onMenu!),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
