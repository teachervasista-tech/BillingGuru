import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/cart/presentation/view_models/pos_product_view_provider.dart';
import 'package:billing_guru/features/cart/presentation/widgets/cart_item_tile.dart';
import 'package:billing_guru/features/products/data/models/product.dart';
import 'package:billing_guru/features/products/presentation/widgets/product_image_tile.dart';
import 'package:billing_guru/features/products/presentation/widgets/product_list_item.dart';
import 'package:billing_guru/features/products/presentation/widgets/product_search_field.dart';
import 'package:billing_guru/features/products/presentation/view_models/product_view_model.dart';
import 'package:billing_guru/features/sales/data/models/sale_summary.dart';
import 'package:billing_guru/features/sales/presentation/screens/sales_history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

const _tea = Product(
  id: 'tea',
  shortCode: 'TEA',
  barcode: '',
  name: 'Tea',
  category: '',
  priceCents: 200,
  taxRate: 0,
  stockQuantity: 2000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({});
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = createTestDatabase();
    final container = (await tester.runAsync(
      () => createTestContainer(database: database, user: testAdmin),
    ))!;
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('a voided sale row shows the amount as negative, not 0', (
    tester,
  ) async {
    final sale = SaleSummary(
      id: 's1',
      invoiceNumber: 'A1',
      subtotalCents: 1000,
      discountCents: 0,
      taxCents: 0,
      totalCents: 1000,
      paymentMethod: 'cash',
      createdAt: DateTime(2026, 12, 2, 9, 30),
      syncStatus: 'synced',
      status: SaleStatus.voided,
      refundedCents: 1000,
    );
    final container = await pump(tester, SaleListTile(sale: sale));
    final currency = container.read(currencyProvider);
    expect(
      find.text(CurrencyFormatter.formatCents(-1000, currency: currency)),
      findsOneWidget,
    );
    expect(
      find.text(CurrencyFormatter.formatCents(0, currency: currency)),
      findsNothing,
    );
  });

  testWidgets('cart row: quantity column keeps its width up to 3 digits', (
    tester,
  ) async {
    final container = await pump(
      tester,
      Consumer(
        builder: (context, ref, _) {
          final cart = ref.watch(cartProvider);
          return SizedBox(
            width: 300,
            child: Column(
              children: [for (final item in cart) CartItemTile(item: item)],
            ),
          );
        },
      ),
    );
    container.read(cartProvider.notifier).addProduct(_tea);
    await tester.pumpAndSettle();
    // At 1 the minus button removes the item.
    expect(find.byTooltip('Remove item'), findsOneWidget);
    final plus = tester.getCenter(find.byTooltip('Increase quantity'));

    for (var i = 0; i < 122; i++) {
      container.read(cartProvider.notifier).increaseQuantity('tea');
    }
    await tester.pumpAndSettle();
    expect(find.text('123'), findsOneWidget);
    expect(find.byTooltip('Decrease quantity'), findsOneWidget);
    // The + button has not moved: the column has a fixed width.
    expect(tester.getCenter(find.byTooltip('Increase quantity')), plus);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PoS products switch between list and picture tiles', (
    tester,
  ) async {
    final container = await pump(tester, const ProductSearchField());
    await tester.runAsync(
      () => container
          .read(productViewModelProvider.notifier)
          .loadProducts(resetFilters: true),
    );
    await tester.pumpAndSettle();
    // Tiles by default.
    expect(container.read(posProductViewProvider), PosProductView.tiles);
    expect(find.byKey(const Key('posProductTiles')), findsOneWidget);
    expect(find.byType(ProductListItem), findsNothing);
    final hasProducts = find.byType(ProductImageTile).evaluate().isNotEmpty;

    await tester.tap(find.byTooltip('Show as list'));
    await tester.pumpAndSettle();
    expect(container.read(posProductViewProvider), PosProductView.list);
    expect(find.byType(ProductImageTile), findsNothing);
    if (hasProducts) {
      expect(find.byType(ProductListItem), findsWidgets);
    }

    await tester.tap(find.byTooltip('Show as tiles'));
    await tester.pumpAndSettle();
    expect(container.read(posProductViewProvider), PosProductView.tiles);
    expect(find.byKey(const Key('posProductTiles')), findsOneWidget);

    // List is not remembered: leaving the PoS and coming back shows tiles.
    await tester.tap(find.byTooltip('Show as list'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: Text('Elsewhere'))),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ProductSearchField())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('posProductTiles')), findsOneWidget);
    final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    expect(prefs.getString('pos_product_view'), isNull);
  });

  testWidgets('adding a searched product clears the search field', (
    tester,
  ) async {
    final container = await pump(tester, const ProductSearchField());
    await tester.runAsync(
      () => container
          .read(productViewModelProvider.notifier)
          .loadProducts(resetFilters: true),
    );
    await tester.pumpAndSettle();
    final tiles = find.byType(ProductImageTile);
    if (tiles.evaluate().isEmpty) {
      markTestSkipped('no seed products');
      return;
    }
    final product = tester.widget<ProductImageTile>(tiles.first).product;

    for (final view in ['tiles', 'list']) {
      await tester.enterText(find.byType(TextField), product.name);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      if (view == 'tiles') {
        await tester.tap(find.byType(ProductImageTile).first);
      } else {
        await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
        reason: view,
      );
      expect(
        container.read(productViewModelProvider).value!.searchText,
        isEmpty,
        reason: view,
      );
      if (view == 'tiles') {
        await tester.tap(find.byTooltip('Show as list'));
        await tester.pumpAndSettle();
      }
    }
    expect(container.read(cartProvider).single.quantity, 2);
  });

  testWidgets('tapping a picture tile adds the product to the cart', (
    tester,
  ) async {
    final container = await pump(
      tester,
      const SizedBox(
        width: 120,
        height: 120,
        child: ProductImageTile(product: _tea),
      ),
    );
    // No picture: the name stands in.
    expect(find.text('Tea'), findsOneWidget);
    await tester.tap(find.byType(ProductImageTile));
    await tester.tap(find.byType(ProductImageTile));
    await tester.pumpAndSettle();
    expect(container.read(cartProvider).single.quantity, 2);
    expect(find.text('2'), findsOneWidget);
  });
}
