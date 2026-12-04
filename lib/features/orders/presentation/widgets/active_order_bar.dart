import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/currency/currency_formatter.dart';
import '../../../../core/currency/currency_provider.dart';
import '../../../../core/printing/receipt_paper_size.dart';
import '../../../../core/printing/receipt_printer_dialog.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../cart/domain/bill_totals.dart';
import '../../../cart/domain/cart_item.dart';
import '../../../cart/presentation/view_models/bill_totals_provider.dart';
import '../../../cart/presentation/view_models/cart_view_model.dart';
import '../../../checkout/domain/payment_option.dart';
import '../../../checkout/presentation/providers/payment_options_provider.dart';
import '../../domain/restaurant.dart';
import '../order_providers.dart';

/// Strip above the PoS while it works on a restaurant order: which order,
/// send to the kitchen, save, print the bill, cancel.
class ActiveOrderBar extends ConsumerWidget {
  const ActiveOrderBar({super.key});

  void _back(BuildContext context, WidgetRef ref) {
    if (ref.read(appFeaturesProvider).ordersEnabled) context.go('/orders');
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<String?> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final message = await action();
      if (message != null) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
      if (context.mounted) _back(context, ref);
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _printBill(
    BuildContext context,
    WidgetRef ref,
    RestaurantOrder order,
  ) async {
    final cart = ref.read(cartProvider);
    final totals = ref.read(billTotalsProvider);
    final paper = ref.read(receiptPaperSizeProvider);
    final currency = ref.read(currencyProvider);
    final business = ref.read(appSettingsProvider).business.displayName;
    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);
    final upi = ref
        .read(paymentOptionsProvider)
        .where((o) => o.hasUpiQr)
        .firstOrNull;
    await showTextPrintDialog(
      context,
      title: 'Print bill',
      text: formatPreBill(
        businessName: business,
        order: order,
        cart: cart,
        totals: totals,
        money: money,
        width: paper.columns,
      ),
      // Online orders are paid through their app.
      qrData: upi == null || totals.totalCents <= 0 || order.isOnline
          ? null
          : upiPaymentUri(
              upiId: upi.upiId,
              payeeName: business,
              amountCents: totals.totalCents,
              note: order.label,
            ),
      qrCaption: upi == null || order.isOnline ? null : 'Scan to pay by UPI',
      paperSize: paper,
    );
  }

  Future<bool> _confirm(BuildContext context, String title, String text) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(title),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(activeOrderProvider);
    if (order == null) return const SizedBox.shrink();
    final cart = ref.watch(cartProvider);
    final notifier = ref.read(activeOrderProvider.notifier);
    final unsent = notifier.hasUnsent(cart);
    final theme = Theme.of(context);

    Future<void> send() => _run(context, ref, () async {
      final kots = await notifier.sendAndLeave();
      return kots.isEmpty
          ? 'Order saved.'
          : 'Sent ${kots.length} ticket(s) to the kitchen.';
    });
    Future<void> save() => _run(context, ref, () async {
      await notifier.saveAndLeave();
      return 'Order saved.';
    });

    final menu = PopupMenuButton<String>(
      key: const Key('orderMenuButton'),
      tooltip: 'More',
      onSelected: (value) async {
        switch (value) {
          case 'bill':
            await _printBill(context, ref, order);
          case 'cancel':
            if (await _confirm(
                  context,
                  'Cancel order',
                  'The kitchen gets a cancellation ticket for anything '
                      'already sent.',
                ) &&
                context.mounted) {
              await _run(context, ref, () async {
                await notifier.cancelOrder();
                return 'Order cancelled.';
              });
            }
          case 'leave':
            notifier.discard();
            if (context.mounted) _back(context, ref);
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'bill', child: Text('Print bill')),
        PopupMenuItem(value: 'leave', child: Text('Leave without saving')),
        PopupMenuItem(value: 'cancel', child: Text('Cancel order')),
      ],
    );

    return Material(
      key: const Key('activeOrderBar'),
      color: theme.colorScheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              return Row(
                children: [
                  Icon(
                    order.type == OrderType.dineIn
                        ? Icons.table_restaurant
                        : order.type == OrderType.delivery
                        ? Icons.delivery_dining
                        : Icons.takeout_dining,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      order.type == OrderType.dineIn
                          ? '${order.label} · #${order.orderNumber}'
                          : order.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (narrow) ...[
                    IconButton(
                      key: const Key('saveOrderButton'),
                      tooltip: 'Save order',
                      onPressed: save,
                      icon: const Icon(Icons.save_outlined),
                    ),
                    IconButton.filled(
                      key: const Key('sendToKitchenButton'),
                      tooltip: 'Send to kitchen',
                      onPressed: unsent ? send : null,
                      icon: const Icon(Icons.soup_kitchen_outlined),
                    ),
                  ] else ...[
                    TextButton.icon(
                      key: const Key('saveOrderButton'),
                      onPressed: save,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Save'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.icon(
                      key: const Key('sendToKitchenButton'),
                      onPressed: unsent ? send : null,
                      icon: const Icon(Icons.soup_kitchen_outlined),
                      label: const Text('Send to kitchen'),
                    ),
                  ],
                  menu,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Bill printed before payment (dine-in): dishes and totals, marked as not
/// paid. A UPI QR code can be printed under it.
String formatPreBill({
  required String businessName,
  required RestaurantOrder order,
  required List<CartItem> cart,
  required BillTotals totals,
  required String Function(int cents) money,
  int width = 42,
}) {
  String row(String left, String right) {
    final gap = width - left.length - right.length;
    if (gap > 0) return '$left${' ' * gap}$right';
    final cut = (width - right.length - 1).clamp(1, left.length);
    return '${left.substring(0, cut)} $right';
  }

  String center(String text) => text.length >= width
      ? text
      : '${' ' * ((width - text.length) ~/ 2)}$text';
  final rule = '-' * width;
  final out = StringBuffer()
    ..writeln(center(businessName))
    ..writeln(center('BILL - NOT PAID'))
    ..writeln()
    ..writeln(row(order.label, '#${order.orderNumber}'))
    ..writeln(rule);
  for (final item in cart) {
    out.writeln(
      row('${item.quantity} x ${item.product.name}', money(item.totalCents)),
    );
  }
  out
    ..writeln(rule)
    ..writeln(
      row(
        totals.gst == null ? 'Subtotal' : 'Taxable value',
        money(totals.subtotalCents),
      ),
    )
    ..writeln(row(totals.gst == null ? 'Tax' : 'GST', money(totals.taxCents)));
  if (totals.roundOffCents != 0) {
    out.writeln(row('Round off', money(totals.roundOffCents)));
  }
  out
    ..writeln(rule)
    ..writeln(row('TOTAL', money(totals.totalCents)));
  return out.toString();
}
