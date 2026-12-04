import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/export/csv_export.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../data/models/inventory_item.dart';
import '../../../recipes/domain/stock_unit.dart';

import '../../../../app/widgets/responsive.dart';
import '../../../products/presentation/widgets/product_category_pane.dart';
import '../view_models/inventory_view_model.dart';
import '../widgets/inventory_list_item.dart';
import '../../../../app/widgets/search_box.dart';
import '../../../../app/widgets/summary_tile.dart';
import '../../../../app/widgets/totals_and_filter_row.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() {
    return _InventoryScreenState();
  }
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();

    Future.microtask(() {
      ref.read(inventoryViewModelProvider.notifier).loadInventory();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Saves the listed items (current search, category and low-stock
  /// filter) as a CSV file, with stock value totals at the end.
  Future<void> _export(InventoryState state) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await CsvExport.save(
      suggestedName:
          'inventory-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv',
      rows: inventoryCsvRows(
        state.items,
        lowStockThreshold: ref.read(lowStockThresholdProvider),
      ),
    );
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final inventoryAsync = ref.watch(inventoryViewModelProvider);

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Inventory'),
        actions: [
          IconButton(
            key: const Key('exportInventoryCsv'),
            tooltip: 'Download CSV',
            icon: const Icon(Icons.download_outlined),
            onPressed: inventoryAsync.value == null
                ? null
                : () => _export(inventoryAsync.value!),
          ),
          IconButton(
            tooltip: 'Refresh inventory',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.read(inventoryViewModelProvider.notifier).loadInventory();
            },
          ),
        ],
      ),
      body: ScrollWhenShort(
        child: SidePaneLayout(
          pane: Consumer(
            builder: (context, ref, child) {
              final state = ref.watch(inventoryViewModelProvider).value;
              return CategoryNavigationPane(
                categories: state?.categories ?? const [],
                categoryCounts: state?.categoryCounts ?? const {},
                selectedCategory: state?.selectedCategory,
                onSelected: (category) => ref
                    .read(inventoryViewModelProvider.notifier)
                    .selectCategory(category),
              );
            },
          ),
          child: Builder(
            builder: (context) => Padding(
              padding: Breakpoints.pagePadding(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Consumer(
                    builder: (context, ref, child) {
                      final state = ref.watch(inventoryViewModelProvider).value;
                      final totalStock = state == null
                          ? 0
                          : state.items.fold<int>(
                              0,
                              // Grams and millilitres are not pieces.
                              (total, item) => item.unit == StockUnit.pieces
                                  ? total + item.stockQuantity
                                  : total,
                            );
                      final itemCount = state?.items.length ?? 0;
                      final lowStockOnly = state?.lowStockOnly ?? false;

                      return TotalsAndFilterRow(
                        tiles: [
                          SummaryTile(
                            label: 'Items',
                            value: '$itemCount',
                            icon: Icons.inventory_2_outlined,
                          ),
                          SummaryTile(
                            label: 'Total stock',
                            value: '$totalStock',
                            icon: Icons.widgets_outlined,
                          ),
                        ],
                        // A labelled chip instead of a bare switch inside
                        // the search box: reads well to TalkBack.
                        filter: FilterChip(
                          key: const Key('lowStockOnlyChip'),
                          label: const Text('Low stock only'),
                          selected: lowStockOnly,
                          onSelected: (value) => ref
                              .read(inventoryViewModelProvider.notifier)
                              .setLowStockOnly(value),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  SearchBox(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        labelText: 'Search inventory',
                        hintText: 'Search by name or barcode',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            ref
                                .read(inventoryViewModelProvider.notifier)
                                .search('');
                          },
                        ),
                      ),
                      onChanged: (value) {
                        ref
                            .read(inventoryViewModelProvider.notifier)
                            .search(value);
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: inventoryAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (error, stackTrace) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Unable to load inventory:\n$error',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: () {
                                  ref
                                      .read(inventoryViewModelProvider.notifier)
                                      .loadInventory();
                                },
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        );
                      },
                      data: (inventoryState) {
                        if (inventoryState.items.isEmpty) {
                          return const Center(
                            child: Text('No inventory items found'),
                          );
                        }

                        return RefreshIndicator(
                          onRefresh: () {
                            return ref
                                .read(inventoryViewModelProvider.notifier)
                                .loadInventory();
                          },
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount: inventoryState.items.length,
                            itemBuilder: (context, index) {
                              return InventoryListItem(
                                item: inventoryState.items[index],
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
        ),
      ),
    );
  }
}

/// Spreadsheet rows for [items]: one row each with its stock value at cost
/// and at selling price, then the totals.
List<List<Object?>> inventoryCsvRows(
  List<InventoryItem> items, {
  required int lowStockThreshold,
}) {
  var stock = 0;
  var costValue = 0;
  var saleValue = 0;
  for (final item in items) {
    if (item.unit == StockUnit.pieces) stock += item.stockQuantity;
    costValue += item.stockCostCents;
    // Ingredients are not sold by themselves.
    if (item.kind == ProductKind.item && item.unit == StockUnit.pieces) {
      saleValue += item.priceCents * item.stockQuantity;
    }
  }
  return [
    [
      'Name',
      'Barcode',
      'Category',
      'Stock',
      'Status',
      'Price',
      'Cost price',
      'Stock value at cost',
      'Stock value at price',
    ],
    for (final item in items)
      [
        item.name,
        item.barcode,
        item.category,
        item.unit == StockUnit.pieces ? item.stockQuantity : item.stockLabel,
        item.isLowStock(threshold: lowStockThreshold)
            ? 'Low stock'
            : 'In stock',
        CsvExport.amount(item.priceCents),
        CsvExport.amount(item.costPriceCents),
        CsvExport.amount(item.stockCostCents),
        CsvExport.amount(
          item.kind == ProductKind.item && item.unit == StockUnit.pieces
              ? item.priceCents * item.stockQuantity
              : 0,
        ),
      ],
    const <Object?>[],
    [
      'Total (${items.length} items)',
      '',
      '',
      stock,
      '',
      '',
      '',
      CsvExport.amount(costValue),
      CsvExport.amount(saleValue),
    ],
  ];
}
