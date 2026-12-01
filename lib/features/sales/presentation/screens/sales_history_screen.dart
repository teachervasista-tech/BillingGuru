import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/printing/receipt_business_details_provider.dart';
import 'package:billing_guru/core/printing/receipt_logo.dart';
import 'package:billing_guru/core/printing/receipt_paper_size.dart';
import 'package:billing_guru/core/printing/receipt_printer_dialog.dart';
import 'package:billing_guru/core/printing/receipt_template_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/copyright_banner.dart';
import '../../../../app/widgets/period_dropdown.dart';
import '../../../../app/widgets/responsive.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../checkout/domain/sale_item.dart';
import '../widgets/return_items_dialog.dart';
import '../../data/models/sale_summary.dart';
import '../../domain/sales_period.dart';
import '../view_models/sales_view_model.dart';

class SalesHistoryScreen extends ConsumerStatefulWidget {
  const SalesHistoryScreen({super.key});

  @override
  ConsumerState<SalesHistoryScreen> createState() {
    return _SalesHistoryScreenState();
  }
}

class _SalesHistoryScreenState extends ConsumerState<SalesHistoryScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();

    Future.microtask(() {
      ref.read(salesViewModelProvider.notifier).loadSales();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final salesAsync = ref.watch(salesViewModelProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales History'),
        actions: [
          IconButton(
            tooltip: 'Refresh sales',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.read(salesViewModelProvider.notifier).loadSales();
            },
          ),
        ],
      ),
      // Same layout as the product catalog: header, search row, card list.
      body: ScrollWhenShort(
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: Breakpoints.pagePadding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Sales history',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    if (salesAsync.value case final state?)
                      Text(
                        '${state.sales.length} '
                        'sale${state.sales.length == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    const SizedBox(height: 16),
                    _buildSearchAndPeriodRow(salesAsync.value?.period),
                    const SizedBox(height: 16),
                    Expanded(
                      child: salesAsync.when(
                        loading: () {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        },
                        error: (error, stackTrace) {
                          return _ErrorView(
                            message: 'Unable to load sales:\n$error',
                            onRetry: () {
                              ref
                                  .read(salesViewModelProvider.notifier)
                                  .loadSales();
                            },
                          );
                        },
                        data: (salesState) {
                          if (salesState.sales.isEmpty) {
                            return const _EmptySalesView();
                          }

                          return RefreshIndicator(
                            onRefresh: () {
                              return ref
                                  .read(salesViewModelProvider.notifier)
                                  .loadSales();
                            },
                            child: ListView.builder(
                              padding: const EdgeInsets.only(right: 16),
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: salesState.sales.length,
                              itemBuilder: (context, index) {
                                return SaleListTile(
                                  sale: salesState.sales[index],
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: const CopyrightBanner(),
    );
  }

  /// Search box with the period selector beside it; stacked on phones
  /// (same breakpoint as the product catalog's search row).
  Widget _buildSearchAndPeriodRow(PeriodPreset? period) {
    final searchField = TextField(
      controller: _searchController,
      decoration: InputDecoration(
        labelText: 'Search sales',
        hintText: 'Search by invoice number',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          tooltip: 'Clear search',
          icon: const Icon(Icons.clear),
          onPressed: () {
            _searchController.clear();
            ref.read(salesViewModelProvider.notifier).clearSearch();
          },
        ),
      ),
      onChanged: (value) {
        ref.read(salesViewModelProvider.notifier).search(value);
      },
    );
    final periodDropdown = PeriodDropdown(
      selected: period ?? PeriodPreset.all,
      onChanged: (period) =>
          ref.read(salesViewModelProvider.notifier).setPeriod(period),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 640) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: periodDropdown),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: searchField),
            const SizedBox(width: 16),
            periodDropdown,
          ],
        );
      },
    );
  }
}

/// Loads the sale's items and opens the receipt print dialog.
Future<void> reprintSaleReceipt(
  BuildContext context,
  WidgetRef ref,
  SaleSummary sale,
) async {
  final items = await ref.read(saleItemsProvider(sale.id).future);
  final currency = ref.read(currencyProvider);
  final template = ref.read(receiptTemplateProvider);
  final details = await ref.read(receiptBusinessDetailsProvider.future);
  final logo = await ref.read(receiptLogoProvider.future);

  if (!context.mounted) return;
  await showReceiptPrintDialog(
    context,
    paperSize: ref.read(receiptPaperSizeProvider),
    sale: sale.toSale(items),
    currency: currency,
    template: template,
    businessDetails: details,
    logo: logo,
  );
}

class SaleListTile extends ConsumerWidget {
  const SaleListTile({required this.sale, super.key});

  final SaleSummary sale;

  String formatDate(DateTime value) {
    final local = value.toLocal();

    String twoDigits(int number) {
      return number.toString().padLeft(2, '0');
    }

    return '${local.day}.${twoDigits(local.month)}.'
        '${local.year} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final completed = sale.status == SaleStatus.completed;

    void viewSale() => showDialog<void>(
      context: context,
      builder: (dialogContext) => SaleDetailsDialog(sale: sale),
    );

    // Same card as a product in the product catalog (ProductListItem):
    // icon on the left, bold title, three detail lines, amount and actions
    // on the right; tapping the card opens the sale.
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListTile(
        minTileHeight: 88,
        titleAlignment: ListTileTitleAlignment.center,
        onTap: viewSale,
        leading: Container(
          width: 56,
          height: 88,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.receipt_long, color: colorScheme.onSurfaceVariant),
        ),
        title: Text(
          sale.invoiceNumber,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            decoration: sale.status == SaleStatus.voided
                ? TextDecoration.lineThrough
                : null,
          ),
        ),
        subtitle: Text(
          'Date: ${formatDate(sale.createdAt)}\n'
          'Payment: ${sale.paymentMethod}\n'
          '${completed ? 'Customer: ${sale.customerName ?? 'Walk-in'}' : 'Status: ${sale.status.label}'}',
        ),
        isThreeLine: true,
        trailing: Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              CurrencyFormatter.formatCents(
                sale.netTotalCents,
                currency: currency,
              ),
              style: TextStyle(
                color: completed ? colorScheme.primary : colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
            IconButton(
              tooltip: 'Reprint receipt',
              icon: const Icon(Icons.print_outlined),
              onPressed: () => reprintSaleReceipt(context, ref, sale),
            ),
            IconButton(
              tooltip: 'View sale',
              icon: const Icon(Icons.visibility_outlined),
              onPressed: viewSale,
            ),
          ],
        ),
      ),
    );
  }
}

class SaleDetailsDialog extends ConsumerWidget {
  const SaleDetailsDialog({required this.sale, super.key});

  final SaleSummary sale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyProvider);
    final itemsAsync = ref.watch(saleItemsProvider(sale.id));

    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);

    return AlertDialog(
      title: Text(sale.invoiceNumber),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              itemsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, stackTrace) =>
                    Text('Unable to load items: $error'),
                data: (items) => items.isEmpty
                    ? const Text('No items in this sale')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final item in items)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.productName ?? 'Unknown product',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${item.quantity} x '
                                          '${money(item.unitPriceCents)}'
                                          '${item.returnedQuantity > 0 ? '  (${item.returnedQuantity} returned)' : ''}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ),
                                      Text(money(item.totalCents)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              const Divider(),
              _DetailRow(label: 'Subtotal', value: money(sale.subtotalCents)),
              _DetailRow(label: 'Discount', value: money(sale.discountCents)),
              _DetailRow(label: 'Tax', value: money(sale.taxCents)),
              const Divider(),
              _DetailRow(
                label: 'Total',
                value: money(sale.totalCents),
                isTotal: true,
              ),
              if (sale.refundedCents > 0) ...[
                _DetailRow(
                  label: 'Refunded',
                  value: '- ${money(sale.refundedCents)}',
                ),
                _DetailRow(
                  label: 'Net',
                  value: money(sale.netTotalCents),
                  isTotal: true,
                ),
              ],
              const SizedBox(height: 12),
              Text('Payment: ${sale.paymentMethod}'),
              if (sale.customerName != null)
                Text('Customer: ${sale.customerName}'),
              if (sale.sellerName != null) Text('Sold by: ${sale.sellerName}'),
              if (sale.status != SaleStatus.completed)
                Text('Status: ${sale.status.label}'),
            ],
          ),
        ),
      ),
      actions: [
        if (sale.status.isOpen &&
            itemsAsync.hasValue &&
            ref.watch(canProvider(Permission.voidSales))) ...[
          TextButton.icon(
            key: const Key('voidSaleButton'),
            onPressed: () => _void(context, ref),
            icon: const Icon(Icons.block),
            label: const Text('Void sale'),
          ),
          TextButton.icon(
            key: const Key('returnItemsButton'),
            onPressed: () => _return(context, ref, itemsAsync.value!),
            icon: const Icon(Icons.assignment_return_outlined),
            label: const Text('Return items'),
          ),
        ],
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: const Text('Close'),
        ),
        FilledButton.icon(
          onPressed: itemsAsync.isLoading
              ? null
              : () => reprintSaleReceipt(context, ref, sale),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Reprint'),
        ),
      ],
    );
  }
}

extension on SaleDetailsDialog {
  Future<void> _void(BuildContext context, WidgetRef ref) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const ReasonDialog(
        title: 'Void sale',
        message:
            'The full amount is refunded and all items go back into stock.',
        confirmLabel: 'Void sale',
      ),
    );
    if (reason == null || !context.mounted) return;
    await _run(
      context,
      () => ref
          .read(salesViewModelProvider.notifier)
          .voidSale(sale.id, reason: reason),
      'Sale ${sale.invoiceNumber} voided',
    );
  }

  Future<void> _return(
    BuildContext context,
    WidgetRef ref,
    List<SaleItem> items,
  ) async {
    final result = await showDialog<ReturnItemsResult>(
      context: context,
      builder: (_) => ReturnItemsDialog(items: items),
    );
    if (result == null || !context.mounted) return;
    await _run(
      context,
      () => ref
          .read(salesViewModelProvider.notifier)
          .returnItems(sale.id, result.quantities, reason: result.reason),
      'Return recorded for ${sale.invoiceNumber}',
    );
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String success,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await action();
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(success)));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.isTotal = false,
  });

  final String label;
  final String value;
  final bool isTotal;

  @override
  Widget build(BuildContext context) {
    final style = isTotal
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.bodyMedium;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _EmptySalesView extends StatelessWidget {
  const _EmptySalesView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 64,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          const Text('No sales found'),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
