import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/export/csv_export.dart';
import '../../data/models/product.dart';

import '../../../../app/widgets/responsive.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../view_models/product_view_model.dart';
import '../widgets/inactive_product_list_item.dart';
import '../widgets/product_category_pane.dart';
import '../widgets/product_form_dialog.dart';
import '../widgets/product_list_item.dart';
import '../../../../app/widgets/search_box.dart';
import '../../../../app/widgets/summary_tile.dart';
import '../../../../app/widgets/totals_and_filter_row.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() {
    return _ProductsScreenState();
  }
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  late final TextEditingController _searchController;

  bool _showInactive = false;

  @override
  void initState() {
    super.initState();

    _searchController = TextEditingController();

    Future.microtask(() {
      ref
          .read(productViewModelProvider.notifier)
          .loadProducts(resetFilters: true);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final productsAsync = ref.watch(productViewModelProvider);

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Products'),
        actions: [
          IconButton(
            key: const Key('exportProductsCsv'),
            tooltip: 'Download CSV',
            icon: const Icon(Icons.download_outlined),
            onPressed: productsAsync.value == null
                ? null
                : () => _export(productsAsync.value!),
          ),
          IconButton(
            tooltip: 'Refresh products',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.read(productViewModelProvider.notifier).loadProducts();
            },
          ),
        ],
      ),
      body: ScrollWhenShort(
        child: SidePaneLayout(
          pane: !_showInactive && productsAsync.asData != null
              ? ProductCategoryPane(productState: productsAsync.asData!.value)
              : null,
          child: Padding(
            padding: Breakpoints.pagePadding(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTotalsAndFilterRow(productsAsync.value),
                const SizedBox(height: 8),
                _buildSearchRow(ref),
                const SizedBox(height: 8),
                Expanded(child: _buildProductBody(context, ref, productsAsync)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Saves the listed products (current search, category and active or
  /// inactive view) as a CSV file.
  Future<void> _export(ProductState state) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await CsvExport.save(
      suggestedName:
          'products-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv',
      rows: productsCsvRows(
        _showInactive ? state.inactiveProducts : state.products,
      ),
    );
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// Totals for the listed products (active or inactive) on the left, the
  /// inactive filter on the right; the same layout as Inventory.
  Widget _buildTotalsAndFilterRow(ProductState? state) {
    final products = state == null
        ? const <Product>[]
        : _showInactive
        ? state.inactiveProducts
        : state.products;
    final totalStock = products.fold<int>(
      0,
      (total, product) => total + product.stockQuantity,
    );

    return TotalsAndFilterRow(
      tiles: [
        SummaryTile(
          key: const Key('productsCount'),
          // "Inactive", not "Inactive products": the longer label widened
          // the tile and pushed Total stock onto a second line.
          label: _showInactive ? 'Inactive' : 'Products',
          value: '${products.length}',
          icon: Icons.sell_outlined,
        ),
        SummaryTile(
          key: const Key('productsTotalStock'),
          label: 'Total stock',
          value: '$totalStock',
          icon: Icons.widgets_outlined,
        ),
      ],
      filter: FilterChip(
        key: const Key('inactiveProductsChip'),
        label: const Text('Inactive products'),
        selected: _showInactive,
        onSelected: (value) {
          setState(() => _showInactive = value);
          ref.read(productViewModelProvider.notifier).setShowInactive(value);
        },
      ),
    );
  }

  /// The search field across the row, with Add beside it. With large text
  /// Add moves under the search field.
  Widget _buildSearchRow(WidgetRef ref) {
    final searchField = TextField(
      controller: _searchController,
      decoration: InputDecoration(
        labelText: 'Search products',
        hintText: 'Name or barcode',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          tooltip: 'Clear search',
          icon: const Icon(Icons.clear),
          onPressed: () {
            _searchController.clear();
            ref.read(productViewModelProvider.notifier).clearSearch();
          },
        ),
      ),
      onChanged: (value) {
        ref.read(productViewModelProvider.notifier).search(value);
      },
    );
    final canAdd = ref.watch(canProvider(Permission.manageProducts));
    if (!canAdd) return SearchBox.fullWidth(searchField);

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 640;
        final addButton = FilledButton.icon(
          key: const Key('addProductButton'),
          onPressed: () => _showAddProductDialog(context),
          icon: const Icon(Icons.add),
          label: Text(narrow ? 'Add' : 'Add product'),
        );
        if (_largeText(context)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SearchBox.fullWidth(searchField),
              const SizedBox(height: 4),
              Align(alignment: Alignment.centerLeft, child: addButton),
            ],
          );
        }
        return Row(
          children: [
            SearchBox.expandedInRow(searchField),
            const SizedBox(width: 8),
            addButton,
          ],
        );
      },
    );
  }

  Widget _buildProductBody(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<ProductState> productsAsync,
  ) {
    return productsAsync.when(
      loading: () {
        return const Center(child: CircularProgressIndicator());
      },
      error: (error, stackTrace) {
        return _ErrorView(
          message: 'Unable to load products:\n$error',
          onRetry: () {
            ref.read(productViewModelProvider.notifier).loadProducts();
          },
        );
      },
      data: (productState) {
        final products = _showInactive
            ? productState.inactiveProducts
            : productState.products;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: products.isEmpty
                  ? Center(
                      child: Text(
                        _showInactive
                            ? 'No inactive products found'
                            : 'No active products found',
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () {
                        return ref
                            .read(productViewModelProvider.notifier)
                            .loadProducts();
                      },
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 8),
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: products.length,
                        itemBuilder: (context, index) {
                          final product = products[index];

                          if (_showInactive) {
                            return InactiveProductListItem(product: product);
                          }

                          return ProductListItem(
                            product: product,
                            showAddToCart: false,
                            showManagementActions: ref.watch(
                              canProvider(Permission.manageProducts),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showAddProductDialog(BuildContext context) async {
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return const ProductFormDialog();
      },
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
          Icon(
            Icons.error_outline,
            size: 64,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// Android font size well above normal: one-row toolbars would squeeze the
/// search box to nothing.
bool _largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.3;

/// Spreadsheet rows for [products]: one row each, then the count.
List<List<Object?>> productsCsvRows(List<Product> products) => [
  [
    'Code',
    'Barcode',
    'Name',
    'Category',
    'Price',
    'Cost price',
    'Tax %',
    'Stock',
    'Active',
  ],
  for (final p in products)
    [
      p.shortCode,
      p.barcode,
      p.name,
      p.category,
      CsvExport.amount(p.priceCents),
      CsvExport.amount(p.costPriceCents),
      p.taxRate,
      p.stockQuantity,
      p.isActive ? 'Yes' : 'No',
    ],
  const <Object?>[],
  ['Products', products.length],
];
