import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../../app/widgets/responsive.dart';
import '../../../../core/currency/currency_formatter.dart';
import '../../../../core/currency/currency_provider.dart';
import '../../../../core/tax/tax_rate_provider.dart';
import '../../../products/presentation/widgets/product_category_pane.dart';
import '../../../products/presentation/widgets/product_search_field.dart';
import '../../../products/presentation/view_models/product_view_model.dart';
import '../../domain/cart_item.dart';
import '../view_models/cart_view_model.dart';
import '../widgets/cart_item_tile.dart';
import '../widgets/cart_summary.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState createState() {
    return _PosScreenState();
  }
}

class _PosScreenState extends ConsumerState<PosScreen> {
  static const _scanGap = Duration(milliseconds: 100);
  static const _minBarcodeLength = 3;

  final StringBuffer _scanBuffer = StringBuffer();
  DateTime? _lastKeyTime;

  @override
  void initState() {
    super.initState();

    HardwareKeyboard.instance.addHandler(_onHardwareKey);

    Future.microtask(() {
      ref
          .read(productViewModelProvider.notifier)
          .loadProducts(resetFilters: true);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    super.dispose();
  }

  // Keyboard-wedge scanners type the code quickly and finish with Enter.
  // When a text field has focus it handles the input itself.
  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        (focusContext.widget is EditableText ||
            focusContext.findAncestorWidgetOfExactType<EditableText>() !=
                null)) {
      _scanBuffer.clear();
      return false;
    }

    final now = DateTime.now();
    if (_lastKeyTime != null && now.difference(_lastKeyTime!) > _scanGap) {
      _scanBuffer.clear();
    }
    _lastKeyTime = now;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final code = _scanBuffer.toString();
      _scanBuffer.clear();
      if (code.length >= _minBarcodeLength) {
        _addScannedBarcode(code);
        return true;
      }
      return false;
    }

    final char = event.character;
    if (char != null && char.length == 1 && char.codeUnitAt(0) > 32) {
      _scanBuffer.write(char);
    }
    return false;
  }

  Future<void> _addScannedBarcode(String barcode) async {
    final product = await ref
        .read(productViewModelProvider.notifier)
        .findProductByBarcode(barcode);

    if (!mounted) {
      return;
    }

    final messenger = ScaffoldMessenger.of(context);

    if (product == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Product not found. Please add the product first, then scan the barcode again.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    ref.read(cartProvider.notifier).addProduct(product);
    messenger.showSnackBar(
      SnackBar(
        content: Text('${product.name} added to cart.'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> _openBarcodeScanner() async {
    var handling = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(
            children: [
              AppBar(
                title: const Text('Scan Barcode'),
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ),
              Expanded(
                child: MobileScanner(
                  onDetect: (capture) async {
                    if (handling) {
                      return;
                    }
                    handling = true;
                    final added = await _onBarcodeDetected(capture);
                    if (added && sheetContext.mounted) {
                      Navigator.of(sheetContext).pop();
                    } else {
                      handling = false;
                    }
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<bool> _onBarcodeDetected(BarcodeCapture capture) async {
    final barcode = capture.barcodes.firstOrNull?.rawValue?.trim();

    if (barcode == null || barcode.isEmpty) {
      return false;
    }

    final product = await ref
        .read(productViewModelProvider.notifier)
        .findProductByBarcode(barcode);

    if (!mounted) {
      return false;
    }

    final messenger = ScaffoldMessenger.of(context);

    if (product == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Product not found. Please add the product first, then scan the barcode again.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return false;
    }

    ref.read(cartProvider.notifier).addProduct(product);

    messenger.showSnackBar(
      SnackBar(
        content: Text('${product.name} added to cart.'),
        backgroundColor: Colors.green,
      ),
    );

    return true;
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Point of Sale'),
        actions: [
          IconButton(
            tooltip: 'Scan barcode',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: _openBarcodeScanner,
          ),
          IconButton(
            tooltip: 'Sales history',
            icon: const Icon(Icons.receipt_long),
            onPressed: () => context.go('/sales'),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () => context.go('/settings'),
          ),
        ],
      ),
      // Phones: products full width, the cart opens from a bar at the bottom.
      body: _useCartBar(context)
          ? const _ProductsPanel()
          : Row(
              children: [
                const VerticalDivider(width: 1, thickness: 1),
                Expanded(
                  child: Row(
                    children: [
                      const Expanded(flex: 7, child: _ProductsPanel()),
                      const VerticalDivider(width: 1, thickness: 1),
                      Expanded(flex: 3, child: _CartPanel(cart: cart)),
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: _useCartBar(context) ? const _CartBar() : null,
    );
  }
}

/// Phones (upright or sideways), or large text on any screen: no room for a
/// cart column.
bool _useCartBar(BuildContext context) =>
    Breakpoints.isCompactOrLargeText(context) || _isSidewaysPhone(context);

/// A phone held sideways: the cart sheet shows items and totals side by side.
bool _isSidewaysPhone(BuildContext context) =>
    Breakpoints.iconsOnlyNavigation(context);

/// Phone layout: item count and total; tap to open the cart.
class _CartBar extends ConsumerWidget {
  const _CartBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(cartProvider);
    ref.watch(defaultTaxRateProvider);
    final cart = ref.read(cartProvider.notifier);
    final total = CurrencyFormatter.formatCents(
      cart.totalCents,
      currency: ref.watch(currencyProvider),
    );
    final sideways = _isSidewaysPhone(context);

    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: sideways
              ? const EdgeInsets.fromLTRB(12, 4, 12, 4)
              : const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: FilledButton.icon(
            key: const Key('openCart'),
            style: FilledButton.styleFrom(
              // Sideways the height is short: keep the bar slim.
              minimumSize: Size.fromHeight(sideways ? 44 : 52),
            ),
            onPressed: () => _showCart(context),
            icon: Badge.count(
              count: cart.itemCount,
              isLabelVisible: cart.itemCount > 0,
              child: const Icon(Icons.shopping_cart),
            ),
            label: Text('View cart · $total'),
          ),
        ),
      ),
    );
  }

  void _showCart(BuildContext context) {
    final sideways = _isSidewaysPhone(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // Sideways: no drag handle, and the full width instead of 640 px.
      showDragHandle: !sideways,
      constraints: sideways ? const BoxConstraints() : null,
      builder: (_) => FractionallySizedBox(
        heightFactor: sideways ? 0.95 : 0.9,
        child: Consumer(
          builder: (context, ref, _) =>
              _CartPanel(cart: ref.watch(cartProvider), inSheet: true),
        ),
      ),
    );
  }
}

class _ProductsPanel extends ConsumerWidget {
  const _ProductsPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final productState = ref.watch(productViewModelProvider).asData?.value;

    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: SidePaneLayout(
        pane: productState == null
            ? null
            : ProductCategoryPane(productState: productState),
        child: ScrollWhenShort(
          minHeight: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [const Expanded(child: ProductSearchField())],
          ),
        ),
      ),
    );
  }
}

class _CartPanel extends StatelessWidget {
  const _CartPanel({required this.cart, this.inSheet = false});

  final List<CartItem> cart;
  final bool inSheet;

  @override
  Widget build(BuildContext context) {
    if (inSheet && _isSidewaysPhone(context)) {
      return _buildSideBySide(context);
    }
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      // Large text makes the totals card tall: scroll rather than overflow.
      child: ScrollWhenShort(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'Current Cart',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            Expanded(
              child: cart.isEmpty
                  ? const Center(child: Text('The cart is empty'))
                  : ListView.builder(
                      padding: const EdgeInsets.all(8),
                      itemCount: cart.length,
                      itemBuilder: (context, index) {
                        return CartItemTile(item: cart[index]);
                      },
                    ),
            ),
            CartSummary(inSheet: inSheet),
          ],
        ),
      ),
    );
  }

  /// Phone held sideways: items on the left, totals and payment on the
  /// right, each scrolling on its own.
  Widget _buildSideBySide(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    'Current Cart',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Expanded(
                  child: cart.isEmpty
                      ? const Center(child: Text('The cart is empty'))
                      : ListView.builder(
                          padding: const EdgeInsets.all(8),
                          itemCount: cart.length,
                          itemBuilder: (context, index) {
                            return CartItemTile(item: cart[index]);
                          },
                        ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1, thickness: 1),
          SizedBox(
            width: 360,
            child: SingleChildScrollView(child: CartSummary(inSheet: inSheet)),
          ),
        ],
      ),
    );
  }
}
