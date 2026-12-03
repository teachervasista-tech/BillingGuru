import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/printing/receipt_business_details_provider.dart';
import 'package:billing_guru/core/printing/receipt_logo.dart';
import 'package:billing_guru/core/printing/receipt_paper_size.dart';
import 'package:billing_guru/core/printing/receipt_printer_dialog.dart';
import 'package:billing_guru/core/printing/receipt_template_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/period_dropdown.dart';
import '../../../../app/widgets/responsive.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../checkout/domain/sale_item.dart';
import '../widgets/return_items_dialog.dart';
import '../../data/models/sale_summary.dart';
import '../../domain/sales_period.dart';
import '../view_models/sales_view_model.dart';
import '../../../../app/widgets/search_box.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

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
        leading: ShellMenuButton.maybe(context),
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

                          // Spreadsheet look: header row, then one
                          // bordered row per sale.
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SalesTableHeader(),
                                Expanded(
                                  child: RefreshIndicator(
                                    onRefresh: () {
                                      return ref
                                          .read(salesViewModelProvider.notifier)
                                          .loadSales();
                                    },
                                    child: ListView.builder(
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      itemCount: salesState.sales.length,
                                      itemBuilder: (context, index) {
                                        return SaleListTile(
                                          sale: salesState.sales[index],
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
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
              SearchBox(child: searchField),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: periodDropdown),
            ],
          );
        }
        return Row(
          children: [
            SearchBox.inRow(searchField),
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

/// Column widths shared by [SalesTableHeader] and [SaleListTile], so the
/// sales list reads like a spreadsheet.
const _invoiceFlex = 5;
const _dateFlex = 4;
const _amountFlex = 3;

/// Reprint and View (48 px touch targets each). Phones show only View: the
/// sale dialog it opens has Reprint, and the columns need the room.
double _actionsWidth(BuildContext context) =>
    Breakpoints.isCompact(context) ? 48 : 96;

/// Header row above a list of [SaleListTile]s.
class SalesTableHeader extends StatelessWidget {
  const SalesTableHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.bold,
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Container(
      key: const Key('salesTableHeader'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: _invoiceFlex,
            child: Text('Invoice', style: style),
          ),
          Expanded(
            flex: _dateFlex,
            child: Text('Date', style: style),
          ),
          Expanded(
            flex: _amountFlex,
            child: Text('Amount', style: style, textAlign: TextAlign.end),
          ),
          SizedBox(width: _actionsWidth(context)),
        ],
      ),
    );
  }
}

/// One sale as a table row: invoice, date, amount, reprint and view.
/// Tapping the row opens the sale.
class SaleListTile extends ConsumerWidget {
  const SaleListTile({required this.sale, super.key});

  final SaleSummary sale;

  /// `2.12.2026 09:30`; with [short] (phones) `2.12.26 09:30`.
  String formatDate(DateTime value, {bool short = false}) {
    final local = value.toLocal();

    String twoDigits(int number) {
      return number.toString().padLeft(2, '0');
    }

    final year = short ? twoDigits(local.year % 100) : '${local.year}';
    return '${local.day}.${twoDigits(local.month)}.$year '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final completed = sale.status == SaleStatus.completed;
    final compact = Breakpoints.isCompact(context);

    void viewSale() => showDialog<void>(
      context: context,
      builder: (dialogContext) => SaleDetailsDialog(sale: sale),
    );

    const compactButton = BoxConstraints.tightFor(width: 36, height: 36);

    return Material(
      color: colorScheme.surface,
      child: InkWell(
        onTap: viewSale,
        child: Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                flex: _invoiceFlex,
                child: Text(
                  completed
                      ? sale.invoiceNumber
                      : '${sale.invoiceNumber} (${sale.status.label})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    decoration: sale.status == SaleStatus.voided
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              Expanded(
                flex: _dateFlex,
                child: Text(
                  formatDate(sale.createdAt, short: compact),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Expanded(
                flex: _amountFlex,
                child: Text(
                  CurrencyFormatter.formatCents(
                    sale.netTotalCents,
                    currency: currency,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: completed ? null : colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SizedBox(
                width: _actionsWidth(context),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!compact)
                      IconButton(
                        tooltip: 'Reprint receipt',
                        constraints: compactButton,
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        icon: const Icon(Icons.print_outlined),
                        onPressed: () => reprintSaleReceipt(context, ref, sale),
                      ),
                    IconButton(
                      tooltip: 'View sale',
                      constraints: compactButton,
                      padding: EdgeInsets.zero,
                      iconSize: 20,
                      icon: const Icon(Icons.visibility_outlined),
                      onPressed: viewSale,
                    ),
                  ],
                ),
              ),
            ],
          ),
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
