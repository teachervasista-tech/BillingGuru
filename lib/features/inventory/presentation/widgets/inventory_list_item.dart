import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/features/auth/presentation/auth_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/responsive.dart';
import '../../data/models/inventory_item.dart';
import '../view_models/inventory_view_model.dart';
import 'stock_adjustment_dialog.dart';

class InventoryListItem extends ConsumerWidget {
  const InventoryListItem({super.key, required this.item});

  final InventoryItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLowStock = item.isLowStock(
      threshold: ref.watch(lowStockThresholdProvider),
    );
    // Narrow screens or large text: no room for a wide trailing column.
    final compact = Breakpoints.isCompactOrLargeText(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: isLowStock
              ? Colors.red.withValues(alpha: 0.15)
              : Colors.green.withValues(alpha: 0.15),
          foregroundColor: isLowStock ? Colors.red : Colors.green,
          child: Icon(isLowStock ? Icons.warning_amber : Icons.inventory_2),
        ),
        title: Text(
          item.name,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Barcode: ${item.barcode}\n'
              'Price: ${formatMoney(ref, item.priceCents)}'
              '${item.costPriceCents > 0 ? '  ·  Cost: ${formatMoney(ref, item.costPriceCents)}' : ''}',
            ),
            // Phones: stock level here instead of a wide trailing column.
            if (compact)
              Text(
                'Stock: ${item.stockQuantity} · '
                '${isLowStock ? 'Low stock' : 'In stock'}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isLowStock
                      ? Colors.red.shade800
                      : Colors.green.shade800,
                ),
              ),
          ],
        ),
        isThreeLine: true,
        trailing: compact
            ? (ref.watch(canProvider(Permission.manageProducts))
                  ? IconButton(
                      tooltip: 'Adjust stock',
                      icon: const Icon(Icons.tune),
                      onPressed: () => _adjustStock(context, ref),
                    )
                  : null)
            : SizedBox(
                width: 190,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${item.stockQuantity}',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: isLowStock ? Colors.red : Colors.green,
                              ),
                        ),
                        Text(
                          isLowStock ? 'Low stock' : 'In stock',
                          style: TextStyle(
                            color: isLowStock ? Colors.red : Colors.green,
                          ),
                        ),
                      ],
                    ),
                    if (ref.watch(canProvider(Permission.manageProducts)))
                      IconButton(
                        tooltip: 'Adjust stock',
                        icon: const Icon(Icons.tune),
                        onPressed: () {
                          _adjustStock(context, ref);
                        },
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  String formatMoney(WidgetRef ref, int cents) {
    final currency = ref.watch(currencyProvider);

    return CurrencyFormatter.formatCents(cents, currency: currency);
  }

  Future<void> _adjustStock(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<StockAdjustmentResult>(
      context: context,
      builder: (context) {
        return StockAdjustmentDialog(
          productName: item.name,
          currentStock: item.stockQuantity,
          currentCostCents: item.costPriceCents,
        );
      },
    );

    if (result == null || !context.mounted) {
      return;
    }

    final viewModel = ref.read(inventoryViewModelProvider.notifier);

    if (result.isIncrease) {
      await viewModel.increaseStock(
        productId: item.productId,
        quantity: result.quantity,
        unitCostCents: result.unitCostCents,
        supplier: result.supplier,
        recordExpense: result.recordExpense,
        paymentMethod: result.paymentMethod,
      );
    } else {
      await viewModel.decreaseStock(
        productId: item.productId,
        quantity: result.quantity,
      );
    }
  }
}
