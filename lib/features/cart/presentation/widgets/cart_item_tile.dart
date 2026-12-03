import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/cart_item.dart';
import '../view_models/cart_view_model.dart';

class CartItemTile extends ConsumerWidget {
  const CartItemTile({super.key, required this.item});

  final CartItem item;

  String formatMoney(WidgetRef ref, int cents) {
    final currency = ref.watch(currencyProvider);

    return CurrencyFormatter.formatCents(cents, currency: currency);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartViewModel = ref.read(cartProvider.notifier);
    const bold = TextStyle(fontWeight: FontWeight.bold);

    final decrease = IconButton(
      tooltip: 'Decrease quantity',
      icon: const Icon(Icons.remove_circle_outline),
      onPressed: () => cartViewModel.decreaseQuantity(item.product.id),
    );
    final quantity = Text('${item.quantity}', style: bold);
    final increase = IconButton(
      tooltip: 'Increase quantity',
      icon: const Icon(Icons.add_circle_outline),
      onPressed: item.quantity >= item.product.stockQuantity
          ? null
          : () => cartViewModel.increaseQuantity(item.product.id),
    );
    final total = Text(formatMoney(ref, item.totalCents), style: bold);
    final remove = IconButton(
      tooltip: 'Remove item',
      icon: const Icon(Icons.delete_outline),
      onPressed: () => cartViewModel.removeProduct(item.product.id),
    );
    final each = Text('${formatMoney(ref, item.product.priceCents)} each');

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Narrow cart column (a phone held sideways): name and line
            // total on top, price and quantity buttons below.
            if (constraints.maxWidth < 380) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.product.name,
                          style: bold,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      total,
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(child: each),
                      decrease,
                      quantity,
                      increase,
                      remove,
                    ],
                  ),
                ],
              );
            }
            return Row(
              children: [
                const Icon(Icons.shopping_bag_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.product.name, style: bold),
                      each,
                    ],
                  ),
                ),
                decrease,
                quantity,
                increase,
                const SizedBox(width: 8),
                total,
                remove,
              ],
            );
          },
        ),
      ),
    );
  }
}
