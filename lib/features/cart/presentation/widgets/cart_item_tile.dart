import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../orders/presentation/order_providers.dart';
import '../../domain/cart_item.dart';
import '../view_models/cart_view_model.dart';

/// One cart line in three columns: the name (price each underneath), the
/// quantity buttons (a fixed width that fits up to 3 digits, so every row
/// lines up) and the line total.
class CartItemTile extends ConsumerWidget {
  const CartItemTile({super.key, required this.item});

  final CartItem item;

  static const double _buttonSize = 48;

  /// Room for a 3-digit quantity at normal text size.
  static const double _countWidth = 36;

  /// Room for a typical line total at normal text size.
  static const double _priceWidth = 84;

  String formatMoney(WidgetRef ref, int cents) {
    final currency = ref.watch(currencyProvider);

    return CurrencyFormatter.formatCents(cents, currency: currency);
  }

  Future<void> _editNote(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: item.note ?? '');
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Note for ${item.product.name}'),
        content: TextField(
          key: const Key('cartNoteField'),
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(
            hintText: 'e.g. less spicy, no onion',
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog may still be animating out.
    if (note != null) {
      ref.read(cartProvider.notifier).setNote(item.product.id, note);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onOrder = ref.watch(activeOrderProvider) != null;
    final cartViewModel = ref.read(cartProvider.notifier);
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    const bold = TextStyle(fontWeight: FontWeight.bold);
    const buttonConstraints = BoxConstraints.tightFor(
      width: _buttonSize,
      height: _buttonSize,
    );

    // At 1, minus takes the item out of the cart: show that as a bin.
    final removes = item.quantity <= 1;
    final decrease = IconButton(
      tooltip: removes ? 'Remove item' : 'Decrease quantity',
      padding: EdgeInsets.zero,
      constraints: buttonConstraints,
      iconSize: 24,
      icon: Icon(removes ? Icons.delete_outline : Icons.remove_circle_outline),
      color: removes ? theme.colorScheme.error : null,
      onPressed: () => cartViewModel.decreaseQuantity(item.product.id),
    );
    final increase = IconButton(
      tooltip: 'Increase quantity',
      padding: EdgeInsets.zero,
      constraints: buttonConstraints,
      iconSize: 24,
      icon: const Icon(Icons.add_circle_outline),
      onPressed: !item.product.canSellMore(item.quantity)
          ? null
          : () => cartViewModel.increaseQuantity(item.product.id),
    );
    final quantity = SizedBox(
      width: scaler.scale(_countWidth),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${item.quantity}',
          key: Key('cartQuantity-${item.product.id}'),
          style: bold,
          textAlign: TextAlign.center,
        ),
      ),
    );

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            // Column 1: name, price each (and the kitchen note on orders;
            // tap to change it).
            Expanded(
              child: InkWell(
                onTap: onOrder ? () => _editNote(context, ref) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.product.name,
                      style: bold,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${formatMoney(ref, item.product.priceCents)} each',
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (onOrder)
                      Text(
                        item.note ?? 'Add note',
                        key: Key('cartNote-${item.product.id}'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                          color: item.note == null
                              ? theme.colorScheme.primary
                              : null,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ),
            // Column 2: - count +, always the same width.
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [decrease, quantity, increase],
            ),
            // Column 3: line total.
            SizedBox(
              width: scaler.scale(_priceWidth),
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(formatMoney(ref, item.totalCents), style: bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
