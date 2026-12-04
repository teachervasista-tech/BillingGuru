import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/printing/receipt_paper_size.dart';
import '../../orders/domain/restaurant.dart';
import '../../orders/presentation/order_providers.dart';
import '../domain/sales_channel.dart';
import 'channel_providers.dart';

/// Which app, its order number and the customer, for an online order typed
/// in by hand.
typedef NewOnlineOrder = ({
  SalesChannel channel,
  String orderNumber,
  String? customer,
});

Future<NewOnlineOrder?> showNewOnlineOrderDialog(
  BuildContext context,
  List<SalesChannel> channels,
) {
  return showDialog<NewOnlineOrder>(
    context: context,
    builder: (_) => _NewOnlineOrderDialog(channels: channels),
  );
}

class _NewOnlineOrderDialog extends StatefulWidget {
  const _NewOnlineOrderDialog({required this.channels});

  final List<SalesChannel> channels;

  @override
  State<_NewOnlineOrderDialog> createState() => _NewOnlineOrderDialogState();
}

class _NewOnlineOrderDialogState extends State<_NewOnlineOrderDialog> {
  late SalesChannel _channel = widget.channels.first;
  final _number = TextEditingController();
  final _customer = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    _customer.dispose();
    super.dispose();
  }

  void _submit() {
    if (_number.text.trim().isEmpty) return;
    Navigator.pop(context, (
      channel: _channel,
      orderNumber: _number.text.trim(),
      customer: _customer.text.trim().isEmpty ? null : _customer.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New online order'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final c in widget.channels)
                  ChoiceChip(
                    key: ValueKey('channelChip-${c.id}'),
                    label: Text(c.name),
                    selected: c.id == _channel.id,
                    onSelected: (_) => setState(() => _channel = c),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('externalOrderField'),
              controller: _number,
              autofocus: true,
              decoration: InputDecoration(
                labelText: '${_channel.name} order number',
                helperText: 'As on the app; it matches the payout report.',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _customer,
              decoration: const InputDecoration(
                labelText: 'Customer name (optional)',
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('startOnlineOrderButton'),
          onPressed: _number.text.trim().isEmpty ? null : _submit,
          child: const Text('Start order'),
        ),
      ],
    );
  }
}

/// Orders that arrived from a connector and wait to be accepted.
class IncomingOrdersPanel extends ConsumerWidget {
  const IncomingOrdersPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final incoming = ref.watch(incomingOrdersProvider).value ?? const [];
    final error = ref.watch(connectorErrorProvider);
    if (incoming.isEmpty && error == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final currency = ref.watch(currencyProvider);

    Future<void> run(Future<void> Function() task) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await task();
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text('$e')));
      }
      ref.invalidate(openOrdersProvider);
      ref.invalidate(kitchenTicketsProvider);
    }

    Future<void> accept(RestaurantOrder order) => run(() async {
      final settings = await ref.read(connectorSettingsProvider.future);
      final kots = await ref
          .read(channelInboxProvider)
          .accept(
            order,
            ref.read(channelConnectorProvider),
            prepMinutes: settings.prepMinutes,
          );
      unawaited(
        printKitchenTickets(
          ref.read(orderServiceProvider),
          ref.read(receiptPaperSizeProvider),
          kots,
        ),
      );
    });

    Future<void> reject(RestaurantOrder order) => run(() async {
      final reason = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Reject ${order.label}?'),
          children: [
            for (final r in const [
              'Items out of stock',
              'Kitchen is too busy',
              'Shop is closing',
            ])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, r),
                child: Text(r),
              ),
          ],
        ),
      );
      if (reason == null) return;
      await ref
          .read(channelInboxProvider)
          .reject(order, ref.read(channelConnectorProvider), reason);
    });

    return Card(
      key: const Key('incomingOrdersPanel'),
      color: theme.colorScheme.tertiaryContainer,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New online orders', style: theme.textTheme.titleMedium),
            if (error != null)
              Text(
                'Could not read new orders: $error',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            for (final order in incoming)
              ListTile(
                key: ValueKey('incoming-${order.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(order.label),
                subtitle: Text(
                  [
                    for (final l in order.lines)
                      if (l.quantity > 0) '${l.quantity} x ${l.productName}',
                    ?order.notes,
                  ].join('\n'),
                ),
                isThreeLine: true,
                trailing: Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      CurrencyFormatter.formatCents(
                        order.totalCents,
                        currency: currency,
                      ),
                    ),
                    OutlinedButton(
                      key: ValueKey('reject-${order.id}'),
                      onPressed: () => reject(order),
                      child: const Text('Reject'),
                    ),
                    FilledButton(
                      key: ValueKey('accept-${order.id}'),
                      onPressed: () => accept(order),
                      child: const Text('Accept'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
